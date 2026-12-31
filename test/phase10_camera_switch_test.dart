import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/camera_switch/application/camera_switch_service.dart';

final String _ffmpegDir =
    Platform.environment['FFMPEG_DIR'] ?? '/opt/freebuff/ffmpeg/bin';
final String _ffmpegBin = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
final String _ffprobeBin = Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';
final String _ffmpegPath = '$_ffmpegDir/$_ffmpegBin';
final String _ffprobePath = '$_ffmpegDir/$_ffprobeBin';

Future<void> _runFfmpeg(List<String> args) async {
  final r = await Process.run(_ffmpegPath, args);
  if (r.exitCode != 0) {
    throw StateError('ffmpeg failed: ${r.stderr}');
  }
}

Future<String> _makeTwoToneAudio(Directory dir) async {
  final a = p.join(dir.path, 'tone_a.wav');
  final b = p.join(dir.path, 'tone_b.wav');
  await _runFfmpeg(['-y', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2', '-c:a', 'pcm_s16le', a]);
  await _runFfmpeg(['-y', '-f', 'lavfi', '-i', 'sine=frequency=880:duration=2', '-c:a', 'pcm_s16le', b]);
  final list = p.join(dir.path, 'tones.txt');
  await File(list).writeAsString("file '$a'\nfile '$b'\n");
  final out = p.join(dir.path, 'audio.wav');
  await _runFfmpeg(['-y', '-f', 'concat', '-safe', '0', '-i', list, '-c:a', 'pcm_s16le', out]);
  return out;
}

Future<String> _makeCamera(Directory dir, String name, String color) async {
  final audio = await _makeTwoToneAudio(dir);
  final out = p.join(dir.path, name);
  await _runFfmpeg([
    '-y',
    '-f', 'lavfi', '-i', 'color=c=$color:s=320x240:r=25:d=4',
    '-i', audio,
    '-shortest',
    '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
    '-c:a', 'aac', '-b:a', '128k',
    out,
  ]);
  return out;
}

void main() {
  late Directory tempDir;
  setUp(() => tempDir = Directory.systemTemp.createTempSync('phase10_'));
  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 10 camera switch', () {
    test('detects speaker change on a two-tone clip', () async {
      final audio = await _makeTwoToneAudio(tempDir);
      final service = CameraSwitchService();
      final segments = await service.detectSpeakers(audio, ffmpegPath: _ffmpegPath, speakerCount: 2, minShotMs: 500);
      print('MEASURED segments: ${segments.map((s) => '${s.speakerId}@${s.startMs}-${s.endMs}').toList()}');
      expect(segments.length, greaterThanOrEqualTo(2));
      final boundary = segments.first.endMs;
      print('MEASURED first boundary: $boundary ms');
      expect((boundary - 2000).abs(), lessThanOrEqualTo(500));
    });

    test('builds a cut list mapping speakers to cameras', () async {
      final audio = await _makeTwoToneAudio(tempDir);
      final service = CameraSwitchService();
      final segments = await service.detectSpeakers(audio, ffmpegPath: _ffmpegPath, speakerCount: 2, minShotMs: 500);
      final speakers = segments.map((s) => s.speakerId).toSet().toList()..sort();
      final mapping = <int, int>{};
      for (var i = 0; i < speakers.length; i++) {
        mapping[speakers[i]] = i % 2;
      }
      final cuts = service.buildCutList(segments, speakerToCamera: mapping, minShotMs: 500, crossfadeMs: 0);
      print('MEASURED cuts: ${cuts.map((c) => 'cam${c.cameraIndex}@${c.startMs}-${c.endMs}').toList()}');
      expect(cuts, isNotEmpty);
      expect(cuts.length, greaterThanOrEqualTo(2));
    });

    test('exports a switched cut and decodes cleanly', () async {
      final cam0 = await _makeCamera(tempDir, 'cam0.mp4', 'red');
      final cam1 = await _makeCamera(tempDir, 'cam1.mp4', 'blue');
      final service = CameraSwitchService();
      final segments = await service.detectSpeakers(cam0, ffmpegPath: _ffmpegPath, speakerCount: 2, minShotMs: 500);
      final speakers = segments.map((s) => s.speakerId).toSet().toList()..sort();
      final mapping = <int, int>{};
      for (var i = 0; i < speakers.length; i++) {
        mapping[speakers[i]] = i % 2;
      }
      final cuts = service.buildCutList(segments, speakerToCamera: mapping, minShotMs: 500, crossfadeMs: 0);
      final outPath = p.join(tempDir.path, 'switched.mp4');
      final ok = await service.exportSwitched(
        cuts: cuts,
        cameraPaths: [cam0, cam1],
        outputPath: outPath,
        ffmpegPath: _ffmpegPath,
      );
      print('MEASURED export ok=$ok');
      expect(ok, isTrue);
      expect(File(outPath).existsSync(), isTrue);
      expect(File(outPath).lengthSync(), greaterThan(0));
      final probe = await Process.run(_ffprobePath, [
        '-v', 'error',
        '-select_streams', 'v:0',
        '-show_entries', 'stream=width,height',
        '-of', 'csv=s=x:p=0',
        outPath,
      ]);
      print('MEASURED switched video: ${probe.stdout.toString().trim()}');
      final dur = await Process.run(_ffprobePath, [
        '-v', 'error',
        '-show_entries', 'format=duration',
        '-of', 'default=noprint_wrappers=1:nokey=1',
        outPath,
      ]);
      final durMs = (double.tryParse(dur.stdout.toString().trim()) ?? 0) * 1000;
      print('MEASURED switched durationMs=$durMs');
      expect(durMs, greaterThan(3000));
      expect(durMs, lessThan(5000));
      final decode = await Process.run(_ffmpegPath, [
        '-v', 'error',
        '-i', outPath,
        '-f', 'null',
        '-',
      ]);
      print('MEASURED decode: exitCode=${decode.exitCode}, stderr="${decode.stderr.toString().trim()}"');
      expect(decode.exitCode, 0);
      expect(decode.stderr.toString().trim(), isEmpty);
    });
  });
}
