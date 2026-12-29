import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_commands.dart';

void main() {
  group('probeArgs', () {
    test('asks ffprobe for JSON format and streams', () {
      expect(probeArgs('/tmp/a.mp4'), ['-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', '/tmp/a.mp4']);
    });
  });

  group('frameExtractionArgs', () {
    test('seeks before the input, keeps one frame and fits the requested box', () {
      final args = frameExtractionArgs(
        inputPath: '/v/in.mp4',
        timeMs: 1500,
        outputPath: '/out/frame.jpg',
        width: 161,
        height: 91,
      );
      expect(args.sublist(args.indexOf('-ss'), args.indexOf('-ss') + 5), ['-ss', '1.500', '-i', '/v/in.mp4', '-frames:v']);
      expect(args.sublist(args.indexOf('-frames:v'), args.indexOf('-frames:v') + 2), ['-frames:v', '1']);
      expect(args, containsAll(['-an', '-sn']));
      final filter = args[args.indexOf('-vf') + 1];
      expect(filter, 'scale=w=160:h=90:force_original_aspect_ratio=decrease:force_divisible_by=2');
      expect(args.sublist(args.length - 5, args.length - 1), ['-f', 'image2', '-update', '1']);
      expect(args.last, '/out/frame.jpg');
      expect(args.first, '-y');
    });

    test('clamps negative times and enforces even minimum dimensions', () {
      final args = frameExtractionArgs(inputPath: 'a.mp4', timeMs: -20, outputPath: 'f.jpg', width: 1, height: 0);
      expect(args, isNot(contains('-ss')), reason: 'frame 0 needs no seek');
      expect(args[args.indexOf('-vf') + 1], 'scale=w=2:h=2:force_original_aspect_ratio=decrease:force_divisible_by=2');
    });
  });

  group('waveformPcmArgs', () {
    test('decodes mono s16le PCM at 4000 Hz by default', () {
      final args = waveformPcmArgs(inputPath: '/v/c.mp4', outputPath: '/tmp/c.pcm');
      expect(args, [
        '-y',
        '-hide_banner',
        '-nostdin',
        '-loglevel',
        'error',
        '-i',
        '/v/c.mp4',
        '-vn',
        '-sn',
        '-dn',
        '-ac',
        '1',
        '-ar',
        '4000',
        '-f',
        's16le',
        '-acodec',
        'pcm_s16le',
        '/tmp/c.pcm',
      ]);
    });

    test('honours a custom sample rate', () {
      final args = waveformPcmArgs(inputPath: 'a.m4a', outputPath: 'o.pcm', sampleRate: 8000);
      expect(args[args.indexOf('-ar') + 1], '8000');
    });
  });

  group('trimTranscodeArgs', () {
    test('full transcode with video and audio', () {
      final args = trimTranscodeArgs(inputPath: '/v/in.mp4', outputPath: '/out/o.mp4.part', startMs: 0, durationMs: 2000);
      expect(args.sublist(0, 4), ['-y', '-hide_banner', '-nostdin', '-loglevel']);
      expect(args, isNot(contains('-ss')));
      expect(args.sublist(args.indexOf('-t'), args.indexOf('-t') + 2), ['-t', '2.000']);
      expect(args[args.indexOf('-i') + 1], '/v/in.mp4');
      expect(args.sublist(args.indexOf('-map'), args.indexOf('-map') + 2), ['-map', '0:v:0']);
      expect(args, containsAllInOrder(['-c:v', 'libx264', '-preset', 'veryfast', '-crf', '23', '-pix_fmt', 'yuv420p']));
      expect(args, containsAllInOrder(['-map', '0:a:0?', '-c:a', 'aac', '-b:a', '128k', '-ac', '2']));
      expect(args.sublist(args.length - 5, args.length - 1), ['-movflags', '+faststart', '-f', 'mp4']);
      expect(args.last, '/out/o.mp4.part');
    });

    test('trim range with start and duration', () {
      final args = trimTranscodeArgs(inputPath: 'in.mp4', outputPath: 'o.mp4', startMs: 2500, durationMs: 750);
      final ss = args.indexOf('-ss');
      final t = args.indexOf('-t');
      expect(args[ss + 1], '2.500');
      expect(args[t + 1], '0.750');
      expect(ss < args.indexOf('-i'), isTrue, reason: 'input seeking keeps trims fast');
      expect(t < args.indexOf('-i'), isTrue);
    });

    test('open-ended range has no -t', () {
      final args = trimTranscodeArgs(inputPath: 'in.mp4', outputPath: 'o.mp4', startMs: 1000);
      expect(args, isNot(contains('-t')));
      expect(args[args.indexOf('-ss') + 1], '1.000');
    });

    test('audio-only output drops the video stream', () {
      final args = trimTranscodeArgs(inputPath: 'in.mp4', outputPath: 'o.mp4', startMs: 0, includeVideo: false);
      expect(args, contains('-vn'));
      expect(args, isNot(contains('libx264')));
      expect(args, containsAllInOrder(['-c:a', 'aac']));
    });

    test('sources without audio produce no audio stream', () {
      final silent = trimTranscodeArgs(inputPath: 'in.mp4', outputPath: 'o.mp4', startMs: 0, hasAudio: false);
      expect(silent, contains('-an'));
      expect(silent, isNot(contains('aac')));
      final excluded = trimTranscodeArgs(inputPath: 'in.mp4', outputPath: 'o.mp4', startMs: 0, includeAudio: false);
      expect(excluded, contains('-an'));
    });

    test('proxy settings: max edge, bitrate cap and CRF', () {
      final args = trimTranscodeArgs(
        inputPath: 'in.mp4',
        outputPath: 'proxy.mp4.part',
        startMs: 0,
        maxEdge: 960,
        videoBitrateKbps: 1600,
        crf: 28,
        audioBitrateKbps: 96,
      );
      expect(args[args.indexOf('-vf') + 1], 'scale=w=960:h=960:force_original_aspect_ratio=decrease:force_divisible_by=2');
      expect(args, containsAllInOrder(['-crf', '28', '-pix_fmt', 'yuv420p', '-maxrate', '1600k', '-bufsize', '3200k']));
      expect(args, containsAllInOrder(['-b:a', '96k']));
    });

    test('a tiny duration is raised to one millisecond', () {
      final args = trimTranscodeArgs(inputPath: 'in.mp4', outputPath: 'o.mp4', startMs: 0, durationMs: 0);
      expect(args[args.indexOf('-t') + 1], '0.001');
    });
  });
}
