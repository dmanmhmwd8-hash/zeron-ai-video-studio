import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffprobe_parser.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

void main() {
  group('parseFfprobeJson with real ffprobe output', () {
    test('video with audio stream', () {
      final info = parseFfprobeJson(fixture('sample_video.ffprobe.json'));
      expect(info.formatName, contains('mp4'));
      expect(info.durationMs, 1200);
      expect(info.sizeBytes, 10828);
      expect(info.bitReported, 72186);
      expect(info.hasVideo, isTrue);
      expect(info.hasAudio, isTrue);
      expect(info.width, 160);
      expect(info.height, 120);
      expect(info.fps, 25.0);
      expect(info.rotationDeg, 0);
      expect(info.videoCodec, 'h264');
      expect(info.videoStreams.single.frameCount, 30);
      expect(info.videoStreams.single.pixelFormat, 'yuv420p');
      expect(info.videoStreams.single.durationMs, 1200);
      expect(info.audioCodec, 'aac');
      expect(info.audioChannels, 1);
      expect(info.audioSampleRate, 44100);
      expect(info.audioStreams, hasLength(1));
      expect(info.bitrateKbps, 72);
    });

    test('audio-only file', () {
      final info = parseFfprobeJson(fixture('sample_audio.ffprobe.json'));
      expect(info.hasVideo, isFalse);
      expect(info.hasAudio, isTrue);
      expect(info.durationMs, 800);
      expect(info.width, isNull);
      expect(info.fps, isNull);
      expect(info.audioCodec, 'aac');
      expect(info.audioChannels, 1);
      expect(info.audioSampleRate, 44100);
      expect(info.primaryAudio!.bitRate, 32749);
    });

    test('still image reported as a video stream', () {
      final info = parseFfprobeJson(fixture('sample_image.ffprobe.json'));
      expect(info.formatName, 'image2');
      expect(info.hasVideo, isTrue);
      expect(info.hasAudio, isFalse);
      expect(info.width, 320);
      expect(info.height, 200);
      expect(info.videoCodec, 'mjpeg');
      expect(info.fps, 25.0);
    });

    test('the parsed facts survive a JSON round trip', () {
      final info = parseFfprobeJson(fixture('sample_video.ffprobe.json'));
      final again = MediaProbeInfo(
        durationMs: info.toJson()['durationMs'] as int,
        formatName: info.toJson()['formatName'] as String,
        sizeBytes: info.toJson()['sizeBytes'] as int?,
        bitRate: info.toJson()['bitRate'] as int?,
      );
      expect(again.durationMs, info.durationMs);
      expect(again.formatName, info.formatName);
      expect((info.toJson()['streams'] as List), hasLength(info.streams.length));
    });
  });

  group('parseFfprobeJson edge cases and rotation', () {
    test('rotation from tags.rotate and from side_data_list is normalized', () {
      const tagged = '''
{"format":{"format_name":"mov,mp4","duration":"3.5"},"streams":[
  {"index":0,"codec_type":"video","codec_name":"h264","width":1920,"height":1080,"avg_frame_rate":"30000/1001","tags":{"rotate":"90"}}
]}''';
      final rotated = parseFfprobeJson(tagged);
      expect(rotated.rotationDeg, 90);
      expect(rotated.width, 1080, reason: 'display size swaps width and height after rotation');
      expect(rotated.height, 1920);
      expect(rotated.fps, closeTo(29.97, 0.01));
      expect(rotated.durationMs, 3500);

      const sideData = '''
{"format":{"format_name":"mov,mp4","duration":"2"},"streams":[
  {"index":0,"codec_type":"video","codec_name":"hevc","width":1080,"height":1920,"side_data_list":[{"rotation":-90}]},
  {"index":1,"codec_type":"video","codec_name":"h264","width":640,"height":480,"side_data_list":[{"rotation":-180}]}
]}''';
      final info = parseFfprobeJson(sideData);
      expect(info.videoStreams.first.rotationDeg, 270);
      expect(info.videoStreams.first.displayWidth, 1920);
      expect(info.videoStreams.first.displayHeight, 1080);
      expect(info.videoStreams[1].rotationDeg, 180);
      expect(info.width, 1920);
    });

    test('attached cover art is not treated as a video track', () {
      const json = '''
{"format":{"format_name":"mp3","duration":"10.0"},"streams":[
  {"index":0,"codec_type":"audio","codec_name":"mp3","channels":2,"sample_rate":"48000","bit_rate":"128000"},
  {"index":1,"codec_type":"video","codec_name":"mjpeg","width":500,"height":500,"disposition":{"attached_pic":1}}
]}''';
      final info = parseFfprobeJson(json);
      expect(info.hasVideo, isFalse);
      expect(info.hasAudio, isTrue);
      expect(info.audioChannels, 2);
      expect(info.audioSampleRate, 48000);
      expect(info.width, isNull);
      expect(info.bitRate, 128000, reason: 'falls back to the sum of stream bitrates');
    });

    test('missing duration falls back to the longest stream; bad rationals are ignored', () {
      const json = '''
{"format":{"format_name":"matroska"},"streams":[
  {"index":0,"codec_type":"video","codec_name":"vp9","width":1280,"height":720,"avg_frame_rate":"0/0","r_frame_rate":"24/1","duration":"4.000"},
  {"index":1,"codec_type":"audio","codec_name":"opus","channels":2,"sample_rate":"48000","duration":"4.400"}
]}''';
      final info = parseFfprobeJson(json);
      expect(info.durationMs, 4400);
      expect(info.fps, 24.0);
      expect(info.bitRate, isNull);
      expect(info.width, 1280);
    });

    test('a missing frame rate is reported as null instead of a guess', () {
      const json = '''
{"format":{"format_name":"mp4","duration":"5"},"streams":[
  {"index":0,"codec_type":"video","codec_name":"h264","width":640,"height":360,"avg_frame_rate":"0/0","r_frame_rate":"0/0","nb_frames":"150"}
]}''';
      final info = parseFfprobeJson(json);
      expect(info.fps, isNull);
      expect(info.primaryVideo!.durationMs, isNull, reason: 'no frame rate and no stream duration: nothing to derive');
      expect(info.durationMs, 5000);
    });

    test('empty stream list and missing format are tolerated', () {
      final info = parseFfprobeJson('{}');
      expect(info.durationMs, 0);
      expect(info.streams, isEmpty);
      expect(info.hasVideo, isFalse);
      expect(info.hasAudio, isFalse);
      expect(info.width, isNull);
    });

    test('invalid text throws probe_parse_failed', () {
      expect(
        () => parseFfprobeJson('not json'),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'probe_parse_failed')),
      );
      expect(
        () => parseFfprobeJson('[1,2,3]'),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'probe_parse_failed')),
      );
    });

    test('several video and audio streams are all reported', () {
      const json = '''
{"format":{"format_name":"mov,mp4","duration":"6.0","bit_rate":"900000"},"streams":[
  {"index":0,"codec_type":"video","codec_name":"h264","width":1920,"height":1080,"avg_frame_rate":"30/1","duration":"6.0"},
  {"index":1,"codec_type":"video","codec_name":"h264","width":640,"height":360,"avg_frame_rate":"30/1"},
  {"index":2,"codec_type":"audio","codec_name":"aac","channels":2,"sample_rate":"48000","bit_rate":"160000","tags":{"language":"eng"}},
  {"index":3,"codec_type":"audio","codec_name":"aac","channels":2,"sample_rate":"44100","bit_rate":"128000","tags":{"language":"ara"}},
  {"index":4,"codec_type":"subtitle","codec_name":"mov_text","tags":{"language":"ara"}}
]}''';
      final info = parseFfprobeJson(json);
      expect(info.videoStreams, hasLength(2));
      expect(info.audioStreams, hasLength(2));
      expect(info.primaryVideo!.width, 1920);
      expect(info.primaryAudio!.sampleRate, 48000);
      expect(info.audioStreams[1].language, 'ara');
      expect(info.streams, hasLength(5));
      expect(info.streams[4].codecType, 'subtitle');
      expect(info.bitrateKbps, 900);
    });
  });
}

extension on MediaProbeInfo {
  int? get bitReported => bitRate;
}
