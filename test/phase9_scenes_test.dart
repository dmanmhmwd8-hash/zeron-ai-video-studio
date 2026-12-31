import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/scenes/application/scene_services.dart';

final String _ffmpegDir =
    Platform.environment['FFMPEG_DIR'] ?? '/opt/freebuff/ffmpeg/bin';
final String _ffmpegBin = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
final String _ffprobeBin = Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';
final String _ffmpegPath = '$_ffmpegDir/$_ffmpegBin';
final String _ffprobePath = '$_ffmpegDir/$_ffprobeBin';

Future<String> _makeMultiShotVideo(Directory dir) async {
  final a = p.join(dir.path, 'a.mp4');
  final b = p.join(dir.path, 'b.mp4');
  final c = p.join(dir.path, 'c.mp4');
  final list = p.join(dir.path, 'list.txt');
  final out = p.join(dir.path, 'multi.mp4');
  for (final entry in [
    (a, 'red'),
    (b, 'blue'),
    (c, 'green'),
  ]) {
    await Process.run(_ffmpegPath, [
      '-y',
      '-f',
      'lavfi',
      '-i',
      'color=c=${entry.$2}:s=320x240:r=25',
      '-t',
      '1',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-an',
      entry.$1,
    ]);
  }
  await File(list).writeAsString('file \'a.mp4\'\nfile \'b.mp4\'\nfile \'c.mp4\'\n');
  await Process.run(_ffmpegPath, [
    '-y',
    '-f',
    'concat',
    '-safe',
    '0',
    '-i',
    list,
    '-c',
    'copy',
    out,
  ]);
  return out;
}

Future<String> _makeMovingBoxVideo(Directory dir) async {
  final out = p.join(dir.path, 'moving.mp4');
  await Process.run(_ffmpegPath, [
    '-y',
    '-f',
    'lavfi',
    '-i',
    'color=c=black:s=320x240:r=25:d=2',
    '-vf',
    "format=gray,geq=lum='if(between(X,T*80,T*80+40)*between(Y,100,140),255,0)'",
    '-c:v',
    'libx264',
    '-pix_fmt',
    'yuv420p',
    '-an',
    out,
  ]);
  return out;
}

Future<String> _makeAudioVideo(Directory dir) async {
  final out = p.join(dir.path, 'audio.mp4');
  final espeak = Platform.isWindows ? 'espeak-ng.exe' : 'espeak-ng';
  final espeakPath = await _which(espeak);
  String audioInput;
  if (espeakPath != null) {
    final wav = p.join(dir.path, 'speech.wav');
    await Process.run(espeakPath, ['-w', wav, 'hello world scene one']);
    audioInput = wav;
    print('MEASURED audio: generated speech with espeak-ng at $wav');
  } else {
    audioInput = 'sine=frequency=440:duration=2';
    print('MEASURED audio: espeak-ng not available, using sine tone fallback');
  }
  final args = <String>[
    '-y', '-f', 'lavfi', '-i', 'color=c=blue:s=320x240:r=25:d=2',
  ];
  if (espeakPath != null) {
    args.addAll(['-i', audioInput]);
  } else {
    args.addAll(['-f', 'lavfi', '-i', audioInput]);
  }
  args.addAll([
    '-shortest',
    '-c:v', 'libx264',
    '-pix_fmt', 'yuv420p',
    '-c:a', 'aac',
    '-b:a', '128k',
    out,
  ]);
  final result = await Process.run(_ffmpegPath, args);
  if (result.exitCode != 0) {
    throw StateError('makeAudioVideo failed: ${result.stderr}');
  }
  return out;
}

Future<String?> _which(String name) async {
  try {
    final r = await Process.run(Platform.isWindows ? 'where' : 'which', [name]);
    if (r.exitCode == 0) {
      final first = r.stdout.toString().trim().split(RegExp(r'\r?\n')).first.trim();
      if (first.isNotEmpty && File(first).existsSync()) return first;
    }
  } catch (_) {}
  return null;
}

Future<(int, int, int)> _probeVideo(String path) async {
  final result = await Process.run(_ffprobePath, [
    '-v',
    'error',
    '-select_streams',
    'v:0',
    '-show_entries',
    'stream=width,height',
    '-of',
    'csv=s=x:p=0',
    path,
  ]);
  final parts = result.stdout.toString().trim().split('x');
  final w = int.parse(parts[0]);
  final h = int.parse(parts[1]);
  final audio = await Process.run(_ffprobePath, [
    '-v',
    'error',
    '-select_streams',
    'a',
    '-show_entries',
    'stream=index',
    '-of',
    'csv=p=0',
    path,
  ]);
  final audioCount = audio.stdout.toString().trim().isEmpty ? 0 : audio.stdout.toString().trim().split('\n').length;
  return (w, h, audioCount);
}

Future<int> _probeDurationMs(String path) async {
  final result = await Process.run(_ffprobePath, [
    '-v',
    'error',
    '-show_entries',
    'format=duration',
    '-of',
    'default=noprint_wrappers=1:nokey=1',
    path,
  ]);
  final seconds = double.tryParse(result.stdout.toString().trim()) ?? 0;
  return (seconds * 1000).round();
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('phase9_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 9 scenes', () {
    test('detects multiple scenes on a generated multi-shot clip', () async {
      final video = await _makeMultiShotVideo(tempDir);
      final cuts = await detectSceneCuts(video, ffmpegPath: _ffmpegPath);
      final scenes = await detectScenes(video, ffmpegPath: _ffmpegPath);
      print('MEASURED scene cuts: ${cuts.map((c) => c.timeMs).toList()} (scores ${cuts.map((c) => c.score.toStringAsFixed(2)).toList()})');
      print('MEASURED scenes: ${scenes.map((s) => '${s.startMs}-${s.endMs}').toList()} count=${scenes.length}');
      expect(scenes.length, greaterThanOrEqualTo(2));
      expect(scenes.length, lessThanOrEqualTo(4));
      expect(scenes.first.startMs, 0);
      expect(scenes.any((s) => (s.startMs - 1000).abs() <= 200), isTrue,
          reason: 'expected a cut near 1000ms, got ${scenes.map((s) => s.startMs).toList()}');
      expect(scenes.any((s) => (s.startMs - 2000).abs() <= 200), isTrue,
          reason: 'expected a cut near 2000ms, got ${scenes.map((s) => s.startMs).toList()}');
    });

    test('best-shot ranking is deterministic', () {
      final shots = [
        const ShotMetrics(timeMs: 100, sharpness: 0.2, exposure: 0.5, motion: 0.1, audioLevel: 0.4),
        const ShotMetrics(timeMs: 200, sharpness: 0.9, exposure: 0.8, motion: 0.3, audioLevel: 0.6),
        const ShotMetrics(timeMs: 300, sharpness: 0.5, exposure: 0.5, motion: 0.9, audioLevel: 0.5),
      ];
      final first = rankShots(shots);
      final second = rankShots(shots);
      expect(first.map((s) => s.metrics.timeMs).toList(), second.map((s) => s.metrics.timeMs).toList());
      expect(first.first.metrics.timeMs, 200);
    });

    test('frame analysis produces finite shot metrics', () async {
      final framePath = p.join(tempDir.path, 'frame.jpg');
      await Process.run(_ffmpegPath, [
        '-y',
        '-f',
        'lavfi',
        '-i',
        'color=c=gray:s=64x64:r=1',
        '-vframes',
        '1',
        framePath,
      ]);
      final bytes = await File(framePath).readAsBytes();
      final metrics = analyzeFrame(timeMs: 100, jpegBytes: bytes);
      expect(metrics.sharpness, greaterThanOrEqualTo(0));
      expect(metrics.exposure, greaterThanOrEqualTo(0));
      expect(metrics.score.isFinite, isTrue);
    });

    test('subject tracking produces measurable movement', () async {
      final video = await _makeMovingBoxVideo(tempDir);
      final positions = await trackSubjectX(video, ffmpegPath: _ffmpegPath);
      expect(positions.length, greaterThan(3));
      final minPos = positions.reduce((a, b) => a < b ? a : b);
      final maxPos = positions.reduce((a, b) => a > b ? a : b);
      expect(maxPos - minPos, greaterThan(0.1));
    });

    test('exports real vertical shorts', () async {
      const input = 'test/fixtures/sample_video.mp4';
      final outDir = p.join(tempDir.path, 'shorts');
      final reels = await exportShorts(
        inputPath: input,
        outputDir: outDir,
        ffmpegPath: _ffmpegPath,
        count: 1,
        shortDurationMs: 500,
      );
      expect(reels, hasLength(1));
      final reel = reels.first;
      expect(File(reel.path).existsSync(), isTrue);
      final size = File(reel.path).lengthSync();
      expect(size, greaterThan(0));
      final (w, h, audioCount) = await _probeVideo(reel.path);
      print('MEASURED short: size=$size bytes, ${w}x$h, audioStreams=$audioCount, durationMs=${await _probeDurationMs(reel.path)}, path=${reel.path}');
      expect(w, 1080);
      expect(h, 1920);
      expect(audioCount, greaterThan(0));
      final duration = await _probeDurationMs(reel.path);
      expect(duration, greaterThan(200));
      expect(duration, lessThan(1200));
      final decode = await Process.run(_ffmpegPath, [
        '-v', 'error',
        '-i', reel.path,
        '-f', 'null',
        '-',
      ]);
      print('MEASURED decode: exitCode=${decode.exitCode}, stderr="${decode.stderr.toString().trim()}"');
      expect(decode.exitCode, 0);
      expect(decode.stderr.toString().trim(), isEmpty);
      expect(reel.reason, contains('scene'));
    });

    test('exports shorts on a clip with an audio stream and decodes cleanly', () async {
      final video = await _makeAudioVideo(tempDir);
      final outDir = p.join(tempDir.path, 'shorts_audio');
      final reels = await exportShorts(
        inputPath: video,
        outputDir: outDir,
        ffmpegPath: _ffmpegPath,
        count: 1,
        shortDurationMs: 500,
      );
      expect(reels, hasLength(1));
      final reel = reels.first;
      expect(File(reel.path).existsSync(), isTrue);
      final size = File(reel.path).lengthSync();
      expect(size, greaterThan(0));
      final (w, h, audioCount) = await _probeVideo(reel.path);
      print('MEASURED audio-short: size=$size bytes, ${w}x$h, audioStreams=$audioCount, durationMs=${await _probeDurationMs(reel.path)}');
      expect(w, 1080);
      expect(h, 1920);
      expect(audioCount, greaterThan(0));
      final duration = await _probeDurationMs(reel.path);
      expect(duration, greaterThan(200));
      final decode = await Process.run(_ffmpegPath, [
        '-v', 'error',
        '-i', reel.path,
        '-f', 'null',
        '-',
      ]);
      print('MEASURED audio-short decode: exitCode=${decode.exitCode}, stderr="${decode.stderr.toString().trim()}"');
      expect(decode.exitCode, 0);
      expect(decode.stderr.toString().trim(), isEmpty);
    });
  });
}
