// ignore_for_file: avoid_print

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

/// Expected cut positions of the generated clip, in milliseconds.
const List<int> _expectedCutsMs = [2000, 4000];

/// Allowed distance between a detected cut and the real cut.
const int _cutToleranceMs = 250;

Future<void> _run(String executable, List<String> args) async {
  final result = await Process.run(executable, args);
  if (result.exitCode != 0) {
    throw StateError('$executable failed (${result.exitCode}): ${result.stderr}');
  }
}

Future<String?> _which(String name) async {
  try {
    final result = await Process.run(Platform.isWindows ? 'where' : 'which', [name]);
    if (result.exitCode == 0) {
      final first = result.stdout.toString().trim().split(RegExp(r'\r?\n')).first.trim();
      if (first.isNotEmpty && File(first).existsSync()) return first;
    }
  } catch (_) {}
  return null;
}

/// Generates a 6 s clip with three visually different 2 s shots
/// (red, blue, green) and a spoken espeak-ng sentence in every shot.
/// Throws when espeak-ng is not installed: the test never falls back to a
/// stub or a sine tone.
Future<String> _makeMultiShotSpeechVideo(Directory dir) async {
  final espeak = await _which(Platform.isWindows ? 'espeak-ng.exe' : 'espeak-ng');
  if (espeak == null) {
    throw StateError(
      'espeak-ng is required to generate the speech segment. '
      'Install it (CI does) and rerun the Phase 9 test.',
    );
  }
  const shots = [
    ('red', 'scene one is red and the speaker talks here'),
    ('blue', 'scene two is blue and the speaker keeps talking'),
    ('green', 'scene three is green and the speaker finishes'),
  ];
  final segments = <String>[];
  for (var i = 0; i < shots.length; i++) {
    final (color, text) = shots[i];
    final wav = p.join(dir.path, 'speech_$i.wav');
    await _run(espeak, ['-w', wav, text]);
    if (!File(wav).existsSync() || File(wav).lengthSync() == 0) {
      throw StateError('espeak-ng did not write speech audio: $wav');
    }
    final seg = p.join(dir.path, 'shot_$i.mp4');
    await _run(_ffmpegPath, [
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=$color:s=320x240:r=25:d=2',
      '-i',
      wav,
      '-filter_complex',
      '[1:a]apad=whole_dur=2[a]',
      '-map',
      '0:v',
      '-map',
      '[a]',
      '-t',
      '2',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-ar',
      '48000',
      '-ac',
      '2',
      seg,
    ]);
    segments.add(seg);
  }
  final out = p.join(dir.path, 'multi_shot_speech.mp4');
  await _run(_ffmpegPath, [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-i',
    segments[0],
    '-i',
    segments[1],
    '-i',
    segments[2],
    '-filter_complex',
    '[0:v][0:a][1:v][1:a][2:v][2:a]concat=n=3:v=1:a=1[v][a]',
    '-map',
    '[v]',
    '-map',
    '[a]',
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-pix_fmt',
    'yuv420p',
    '-c:a',
    'aac',
    '-b:a',
    '128k',
    '-movflags',
    '+faststart',
    out,
  ]);
  if (!File(out).existsSync() || File(out).lengthSync() == 0) {
    throw StateError('multi-shot clip was not created: $out');
  }
  return out;
}

Future<String> _makeMovingBoxVideo(Directory dir) async {
  final out = p.join(dir.path, 'moving.mp4');
  await _run(_ffmpegPath, [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=c=black:s=320x240:r=25:d=2',
    '-vf',
    "format=gray,geq=lum='if(between(X,T*80,T*80+40)*between(Y,100,140),255,0)'",
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-pix_fmt',
    'yuv420p',
    '-an',
    out,
  ]);
  return out;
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
  if (parts.length != 2) {
    throw StateError('ffprobe video failed: ${result.stderr}');
  }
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
  final audioLines = audio.stdout
      .toString()
      .trim()
      .split(RegExp(r'\r?\n'))
      .where((line) => line.trim().isNotEmpty)
      .length;
  return (w, h, audioLines);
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

Future<void> _expectCleanDecode(String path, String label) async {
  final decode = await Process.run(_ffmpegPath, [
    '-v',
    'error',
    '-i',
    path,
    '-f',
    'null',
    '-',
  ]);
  print(
    'MEASURED $label decode: exitCode=${decode.exitCode}, '
    'stderr="${decode.stderr.toString().trim()}"',
  );
  expect(decode.exitCode, 0);
  expect(decode.stderr.toString().trim(), isEmpty);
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
    test('real FFmpeg scene detection finds the cuts of a multi-shot speech clip', () async {
      final video = await _makeMultiShotSpeechVideo(tempDir);
      final cuts = await detectSceneCuts(video, ffmpegPath: _ffmpegPath);
      final scenes = await detectScenes(video, ffmpegPath: _ffmpegPath);
      print(
        'MEASURED scene cuts: ${cuts.map((c) => c.timeMs).toList()} '
        '(scores ${cuts.map((c) => c.score.toStringAsFixed(2)).toList()})',
      );
      print(
        'MEASURED scenes: ${scenes.map((s) => '${s.startMs}-${s.endMs}').toList()} '
        'count=${scenes.length}',
      );
      expect(
        cuts.length,
        _expectedCutsMs.length,
        reason: 'expected ${_expectedCutsMs.length} cuts at $_expectedCutsMs ms, '
            'got ${cuts.map((c) => c.timeMs).toList()}',
      );
      for (var i = 0; i < _expectedCutsMs.length; i++) {
        final delta = (cuts[i].timeMs - _expectedCutsMs[i]).abs();
        print(
          'MEASURED cut ${i + 1}: detected=${cuts[i].timeMs} ms, '
          'expected=${_expectedCutsMs[i]} ms, delta=$delta ms, '
          'tolerance=$_cutToleranceMs ms',
        );
        expect(
          delta,
          lessThanOrEqualTo(_cutToleranceMs),
          reason: 'cut ${i + 1} at ${cuts[i].timeMs} ms is more than '
              '$_cutToleranceMs ms away from ${_expectedCutsMs[i]} ms',
        );
      }
      expect(scenes.length, _expectedCutsMs.length + 1);
      expect(scenes.first.startMs, 0);
      for (var i = 0; i < _expectedCutsMs.length; i++) {
        expect(
          (scenes[i + 1].startMs - _expectedCutsMs[i]).abs(),
          lessThanOrEqualTo(_cutToleranceMs),
        );
      }
    });

    test('real 9:16 shorts export verifies with ffprobe and a clean decode', () async {
      final video = await _makeMultiShotSpeechVideo(tempDir);
      final outDir = p.join(tempDir.path, 'shorts');
      final reels = await exportShorts(
        inputPath: video,
        outputDir: outDir,
        ffmpegPath: _ffmpegPath,
        count: 1,
        shortDurationMs: 1500,
      );
      expect(reels, hasLength(1));
      final reel = reels.first;
      expect(File(reel.path).existsSync(), isTrue);
      final size = File(reel.path).lengthSync();
      expect(size, greaterThan(0));
      final (w, h, audioCount) = await _probeVideo(reel.path);
      final duration = await _probeDurationMs(reel.path);
      print(
        'MEASURED short: size=$size bytes, ${w}x$h, audioStreams=$audioCount, '
        'durationMs=$duration, reason=${reel.reason}',
      );
      expect(w, 1080);
      expect(h, 1920);
      expect(audioCount, greaterThan(0));
      expect(duration, greaterThan(1200));
      expect(duration, lessThan(1900));
      expect(reel.reason, contains('scene'));
      await _expectCleanDecode(reel.path, 'short');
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
      await _run(_ffmpegPath, [
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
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
  });
}
