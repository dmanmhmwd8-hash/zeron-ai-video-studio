import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/waveform_peaks.dart';
import 'package:zeron_ai_video_studio/engines/impl/ffmpeg_audio_engine.dart';
import 'package:zeron_ai_video_studio/engines/impl/ffmpeg_media_processing_engine.dart';
import 'package:zeron_ai_video_studio/engines/impl/ffmpeg_video_processing_engine.dart';
import 'package:zeron_ai_video_studio/engines/impl/proxy_service.dart';
import 'package:zeron_ai_video_studio/engines/impl/transcode_job.dart';
import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';
import 'package:zeron_ai_video_studio/engines/preview/proxy_policy.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart' as ops;

import 'support/timeline_fixtures.dart';

/// These tests run the real FFmpeg 7.0.2 in `/opt/freebuff/ffmpeg/bin`
/// through [ProcessFfmpegRunner] — the same runner desktop builds use. They
/// are skipped when the binaries are missing.
final String _ffmpegDir = Platform.environment['FFMPEG_DIR'] ?? String.fromEnvironment('FFMPEG_DIR', defaultValue: '/opt/freebuff/ffmpeg/bin');
final String _ffmpegBin = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
final String _ffprobeBin = Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';
final bool _ffmpegAvailable = File('$_ffmpegDir/$_ffmpegBin').existsSync() && File('$_ffmpegDir/$_ffprobeBin').existsSync();
final Object _skipReason = _ffmpegAvailable ? false : 'ffmpeg binaries not found in $_ffmpegDir';

const String _video = 'test/fixtures/sample_video.mp4';
const String _audio = 'test/fixtures/sample_audio.m4a';
const String _image = 'test/fixtures/sample_image.jpg';

void main() {
  late Directory tmp;
  late FfmpegMediaProcessingEngine engine;
  late ProcessFfmpegRunner runner;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('zeron_engine_test');
    runner = ProcessFfmpegRunner(ffmpegExecutable: '$_ffmpegDir/$_ffmpegBin', ffprobeExecutable: '$_ffmpegDir/$_ffprobeBin');
    engine = FfmpegMediaProcessingEngine(runner: runner, scratchDirectory: Directory(p.join(tmp.path, 'scratch')));
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('probe', () {
    test('reads the real sample video facts', () async {
      final info = await engine.probe(_video);
      expect(info.durationMs, closeTo(1200, 40));
      expect(info.width, 160);
      expect(info.height, 120);
      expect(info.fps, closeTo(25, 0.1));
      expect(info.rotationDeg, 0);
      expect(info.videoCodec, 'h264');
      expect(info.hasVideo, isTrue);
      expect(info.hasAudio, isTrue);
      expect(info.audioStreams, hasLength(1));
      expect(info.audioChannels, 1);
      expect(info.audioSampleRate, 44100);
      expect(info.audioCodec, 'aac');
      expect(info.bitrateKbps, greaterThan(10));
    }, skip: _skipReason);

    test('reads audio and image files', () async {
      final audio = await engine.probe(_audio);
      expect(audio.durationMs, closeTo(800, 60));
      expect(audio.hasVideo, isFalse);
      expect(audio.audioChannels, 1);
      expect(audio.audioSampleRate, 44100);
      final image = await engine.probe(_image);
      expect(image.formatName, 'image2');
      expect(image.width, 320);
      expect(image.height, 200);
      expect(image.videoCodec, 'mjpeg');
    }, skip: _skipReason);

    test('missing file and unreadable file raise EngineException', () async {
      await expectLater(
        engine.probe(p.join(tmp.path, 'nope.mp4')),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'media_not_found')),
      );
      final junk = File(p.join(tmp.path, 'junk.mp4'))..writeAsStringSync('this is not a video');
      await expectLater(
        engine.probe(junk.path),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'probe_failed')),
      );
    }, skip: _skipReason);
  });

  group('frame extraction', () {
    test('extracts a JPEG frame at the requested time, fitted to the box', () async {
      final frame = await engine.extractFrame(filePath: _video, timeMs: 500, width: 80, height: 40);
      expect(frame.bytes.sublist(0, 2), [0xFF, 0xD8], reason: 'JPEG start of image');
      expect(frame.isPng, isFalse);
      expect(frame.bytes.length, greaterThan(200));
      final frameFile = File(p.join(tmp.path, 'frame.jpg'))..writeAsBytesSync(frame.bytes);
      final info = await engine.probe(frameFile.path);
      expect(info.width, lessThanOrEqualTo(80));
      expect(info.height, lessThanOrEqualTo(40));
      expect(info.width! / info.height!, closeTo(160 / 120, 0.08));
      final scratch = Directory(p.join(tmp.path, 'scratch'));
      expect(scratch.listSync(), isEmpty, reason: 'temporary frame files are removed');
    }, skip: _skipReason);

    test('works on still images and clamps to the first frame', () async {
      final frame = await engine.extractFrame(filePath: _image, timeMs: 0, width: 100, height: 100);
      expect(frame.bytes.sublist(0, 2), [0xFF, 0xD8]);
      final file = File(p.join(tmp.path, 'imgframe.jpg'))..writeAsBytesSync(frame.bytes);
      final info = await engine.probe(file.path);
      expect(info.width, lessThanOrEqualTo(100));
      expect(info.height, lessThanOrEqualTo(100));
    }, skip: _skipReason);

    test('a time past the end of the video fails honestly', () async {
      await expectLater(
        engine.extractFrame(filePath: _video, timeMs: 9000, width: 80, height: 60),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'frame_extraction_failed')),
      );
    }, skip: _skipReason);

    test('thumbnail strip returns the requested count of distinct frames', () async {
      final strip = await engine.extractThumbnailStrip(filePath: _video, startMs: 0, endMs: 1200, count: 4, width: 48, height: 48);
      expect(strip, hasLength(4));
      for (final frame in strip) {
        expect(frame.bytes.sublist(0, 2), [0xFF, 0xD8]);
        expect(frame.bytes.length, greaterThan(100));
      }
      final uniqueLengths = strip.map((f) => f.bytes.length).toSet();
      expect(uniqueLengths.length, greaterThan(1), reason: 'different moments give different frames');
      expect(await engine.extractThumbnailStrip(filePath: _video, startMs: 0, endMs: 1200, count: 0, width: 48, height: 48), isEmpty);
    }, skip: _skipReason);

    test('chip output is text and time', () async {
      expect(const EngineJobProgress(state: EngineJobState.running, fraction: 0.5).fraction, 0.5);
    });
  });

  group('waveform', () {
    test('extracts downsampled peaks from a real audio file', () async {
      final waveform = await engine.extractWaveform(filePath: _audio, buckets: 40);
      expect(waveform.buckets, 40);
      expect(waveform.peaks, hasLength(40));
      expect(waveform.durationMs, closeTo(800, 80));
      expect(waveform.sampleRate, 4000);
      expect(waveform.peaks.every((v) => v >= 0 && v <= 1), isTrue);
      expect(waveform.peaks.reduce((a, b) => a > b ? a : b), greaterThan(0.02));
      final scratch = Directory(p.join(tmp.path, 'scratch'));
      expect(scratch.listSync(), isEmpty, reason: 'the PCM dump is deleted after peaks are computed');
    }, skip: _skipReason);

    test('works on the audio track of a video file', () async {
      final waveform = await engine.extractWaveform(filePath: _video, buckets: 25);
      expect(waveform.peaks, hasLength(25));
      expect(waveform.durationMs, closeTo(1200, 80));
      expect(waveform.peaks.reduce((a, b) => a > b ? a : b), greaterThan(0.02));
    }, skip: _skipReason);

    test('a file without audio fails with waveform_failed', () async {
      await expectLater(
        engine.extractWaveform(filePath: _image, buckets: 10),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'waveform_failed')),
      );
    }, skip: _skipReason);
  });

  group('trim and transcode job', () {
    test('trims a range to a valid MP4 with real progress and final 1.0', () async {
      final output = p.join(tmp.path, 'out', 'trim.mp4');
      final job = engine.startTranscode(
        TranscodeRequest(inputPath: _video, outputPath: output, startMs: 300, durationMs: 500),
      );
      final seen = <double>[];
      job.addListener(() => seen.add(job.progress));
      final result = await job.done;

      expect(result.isSuccess, isTrue, reason: result.errorMessage ?? '');
      expect(result.state, EngineJobState.completed);
      expect(job.state, EngineJobState.completed);
      expect(job.progress, 1.0);
      expect(job.errorMessage, isNull);
      // Progress values only grow and stay inside 0..1.
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i] >= seen[i - 1], isTrue);
      }
      expect(seen.every((v) => v >= 0 && v <= 1), isTrue);

      final file = File(output);
      expect(await file.exists(), isTrue);
      expect(await File('$output.part').exists(), isFalse);
      final info = await engine.probe(output);
      expect(info.hasVideo, isTrue);
      expect(info.hasAudio, isTrue);
      expect(info.videoCodec, 'h264');
      expect(info.audioCodec, 'aac');
      expect(info.width, 160);
      expect(info.height, 120);
      expect(info.durationMs, closeTo(500, 120));
    }, skip: _skipReason);

    test('audio-only output has no video stream', () async {
      final output = p.join(tmp.path, 'audio_only.mp4');
      final job = engine.startTranscode(
        TranscodeRequest(inputPath: _video, outputPath: output, startMs: 0, durationMs: 600, includeVideo: false),
      );
      final result = await job.done;
      expect(result.isSuccess, isTrue, reason: result.errorMessage ?? '');
      final info = await engine.probe(output);
      expect(info.hasVideo, isFalse);
      expect(info.hasAudio, isTrue);
      expect(info.durationMs, closeTo(600, 120));
    }, skip: _skipReason);

    test('cancelling removes partial files and never reports success', () async {
      final output = p.join(tmp.path, 'cancelled.mp4');
      final job = engine.startTranscode(
        TranscodeRequest(inputPath: _video, outputPath: output, startMs: 0, durationMs: 1100),
      );
      job.cancel();
      final result = await job.done;
      expect(result.state, EngineJobState.cancelled);
      expect(result.isSuccess, isFalse);
      expect(job.state, EngineJobState.cancelled);
      expect(await File(output).exists(), isFalse);
      expect(await File('$output.part').exists(), isFalse);
      // Cancelling again after completion is a harmless no-op.
      job.cancel();
      expect(job.state, EngineJobState.cancelled);
    }, skip: _skipReason);

    test('a missing input fails the job with a clear error', () async {
      final output = p.join(tmp.path, 'missing.mp4');
      final job = engine.startTranscode(
        TranscodeRequest(inputPath: p.join(tmp.path, 'nope.mp4'), outputPath: output),
      );
      final result = await job.done;
      expect(result.state, EngineJobState.failed);
      expect(result.errorCode, 'media_not_found');
      expect(await File(output).exists(), isFalse);
    }, skip: _skipReason);
  });

  group('proxy generation', () {
    test('makes a low-resolution proxy once, then reuses it', () async {
      // The sample video is small; give it large metadata so the policy asks
      // for a proxy. maxEdge 96 forces a real downscale (160x120 -> 96x72).
      final source = videoMedia('m_proxy', durationMs: 1200)
          .copyWith(width: 1920, height: 1080, sizeBytes: 50 * 1000 * 1000, relativePath: _video);
      final service = ProxyService(
        processing: engine,
        policy: const ProxyPolicy(proxyMaxEdge: 96),
        proxyPathFor: (projectId, mediaId) => p.join(tmp.path, 'projects', projectId, 'proxies', '$mediaId.mp4'),
      );
      final originalPath = _video;

      expect(service.needsProxy(source), isTrue);
      final first = await service.resolve(projectId: 'p1', source: source, originalPath: originalPath);
      expect(first.isProxy, isTrue);
      expect(first.path, p.join(tmp.path, 'projects', 'p1', 'proxies', 'm_proxy.mp4'));
      final proxyFile = File(first.path);
      expect(proxyFile.existsSync(), isTrue);
      final proxyInfo = await engine.probe(first.path);
      expect(proxyInfo.width, lessThanOrEqualTo(96));
      expect(proxyInfo.height, lessThanOrEqualTo(96));
      expect(proxyInfo.width! / proxyInfo.height!, closeTo(160 / 120, 0.1));
      expect(proxyInfo.durationMs, closeTo(1200, 80));
      expect(File('${first.path}.part').existsSync(), isFalse);

      final modified = proxyFile.lastModifiedSync();
      final second = await service.resolve(projectId: 'p1', source: source, originalPath: originalPath);
      expect(second.isProxy, isTrue);
      expect(second.path, first.path);
      expect(proxyFile.lastModifiedSync(), modified, reason: 'second call reuses the cached proxy');

      await service.invalidate('p1', 'm_proxy');
      expect(proxyFile.existsSync(), isFalse);
    }, skip: _skipReason);

    test('small sources play from the original file', () async {
      final source = videoMedia('m_small', durationMs: 1200).copyWith(width: 160, height: 120, sizeBytes: 1024);
      final service = ProxyService(
        processing: engine,
        proxyPathFor: (projectId, mediaId) => p.join(tmp.path, 'projects', projectId, 'proxies', '$mediaId.mp4'),
      );
      expect(service.needsProxy(source), isFalse);
      final res = await service.resolve(projectId: 'p1', source: source, originalPath: _video);
      expect(res.isProxy, isFalse);
      expect(res.path, _video);
      expect(Directory(p.join(tmp.path, 'projects')).existsSync(), isFalse);
    }, skip: _skipReason);
  });

  group('video and audio engine implementations', () {
    test('renderFrame decodes the base video clip at its speed-aware source time', () async {
      final source = videoMedia('m_vid', durationMs: 1200).copyWith(relativePath: _video);
      var project = buildProject(media: [source], tracks: [buildTrack('v1', TrackType.video)]);
      project = ops.addClip(project, 'v1', buildClip('c', sourceRef: 'm_vid', durationMs: 1100, speed: 2));
      final videoEngine = FfmpegVideoProcessingEngine(processing: engine, resolveMediaPath: (s) => _video);
      await videoEngine.prepare(project);

      // Timeline 200 ms at speed 2 maps to source 400 ms.
      final frame = await videoEngine.renderFrame(project: project, timelineMs: 200, maxWidth: 64, maxHeight: 64);
      expect(frame, isNotNull);
      expect(frame!.timelineMs, 200);
      expect(frame.bytes.sublist(0, 2), [0xFF, 0xD8]);
      expect(frame.isPng, isFalse);

      final thumbs = await videoEngine.renderThumbnails(project: project, startMs: 0, endMs: 500, count: 3, width: 48, height: 48);
      expect(thumbs, hasLength(3));
      expect(thumbs.every((f) => f.bytes.isNotEmpty), isTrue);

      // Nothing visible -> null.
      expect(await videoEngine.renderFrame(project: project, timelineMs: 9000, maxWidth: 64, maxHeight: 64), isNull);

      // Text-only timeline has no video frame.
      var textOnly = buildProject(media: const [], tracks: [buildTrack('t1', TrackType.text)]);
      textOnly = ops.addClip(textOnly, 't1', textClip('t', text: 'Hi'));
      expect(await videoEngine.renderFrame(project: textOnly, timelineMs: 1000, maxWidth: 64, maxHeight: 64), isNull);
      await videoEngine.release();
    }, skip: _skipReason);

    test('audio engine loads real waveforms and refuses unimplemented mixing', () async {
      final audioEngine = FfmpegAudioEngine(processing: engine);
      final waveform = await audioEngine.loadWaveform(mediaId: 'm_aud', filePath: _audio, buckets: 32);
      expect(waveform.mediaId, 'm_aud');
      expect(waveform.peaks, hasLength(32));
      expect(waveform.sampleRate, 4000);
      expect(waveform.durationMs, closeTo(800, 80));
      expect(waveform.peaks.every((v) => v >= 0 && v <= 1), isTrue);

      final project = buildProject();
      await expectLater(
        audioEngine.mixdown(project, startMs: 0, endMs: 100),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'not_implemented')),
      );
      await expectLater(
        audioEngine.levelsAt(project, 0),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'not_implemented')),
      );
    }, skip: _skipReason);

    test('transcode job notifies listeners and supports listening before start', () async {
      final output = p.join(tmp.path, 'notify.mp4');
      final TranscodeJob job = engine.startTranscode(
        TranscodeRequest(inputPath: _video, outputPath: output, startMs: 0, durationMs: 400),
      );
      var notifications = 0;
      job.addListener(() => notifications++);
      final result = await job.done;
      expect(result.isSuccess, isTrue);
      expect(notifications, greaterThanOrEqualTo(1));
    }, skip: _skipReason);
  });

  group('FfmpegResult contract', () {
    test('success requires a real exit code and no cancellation', () {
      const ok = FfmpegResult(exitCode: 0, output: 'x');
      expect(ok.success, isTrue);
      expect(const FfmpegResult(exitCode: 1).success, isFalse);
      expect(const FfmpegResult(exitCode: 0, cancelled: true).success, isFalse);
      expect(const FfmpegResult(exitCode: null).success, isFalse);
      final long = FfmpegResult(exitCode: 1, logs: List<String>.filled(2000, 'x').join());
      expect(long.logTail.length, 600);
      expect(const FfmpegResult(exitCode: 1, logs: '  error here\n').logTail, 'error here');
    });

    test('waveform peak helper handles an empty file and an odd byte count', () {
      final empty = File(p.join(tmp.path, 'empty.pcm'))..writeAsBytesSync([]);
      final emptyResult = computeWaveformPeaksFromPcmFile(empty.path, buckets: 5, sampleRate: 4000);
      expect(emptyResult.peaks, hasLength(5));
      expect(emptyResult.totalSamples, 0);
      expect(emptyResult.durationMs, 0);
      expect(emptyResult.peaks.every((v) => v == 0), isTrue);
      final odd = File(p.join(tmp.path, 'odd.pcm'))..writeAsBytesSync([0x00, 0x00, 0x7F]);
      final oddResult = computeWaveformPeaksFromPcmFile(odd.path, buckets: 1, sampleRate: 1000);
      expect(oddResult.totalSamples, 1);
      expect(oddResult.peaks.single, 0);
    });
  });
}
