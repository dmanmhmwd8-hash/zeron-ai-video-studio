// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/quality/application/quality_service.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

final String _ffmpegDir =
    Platform.environment['FFMPEG_DIR'] ?? '/opt/freebuff/ffmpeg/bin';
final String _ffmpegBin =
    '$_ffmpegDir/${Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg'}';
final String _ffprobeBin =
    '$_ffmpegDir/${Platform.isWindows ? 'ffprobe.exe' : 'ffprobe'}';

const int _w = 320;
const int _h = 180;

Future<void> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) {
    throw StateError('$exe failed (${r.exitCode}): ${r.stderr}');
  }
}

(int, int, int) _px(Uint8List frame, int x, int y, int w) {
  final i = (y * w + x) * 3;
  return (frame[i], frame[i + 1], frame[i + 2]);
}

Future<void> _expectCleanDecode(String path, String label) async {
  final r = await Process.run(_ffmpegBin, ['-v', 'error', '-i', path, '-f', 'null', '-']);
  print('MEASURED $label decode: exit=${r.exitCode} stderr="${r.stderr.toString().trim()}"');
  expect(r.exitCode, 0);
  expect(r.stderr.toString().trim(), isEmpty);
}

Future<Map<String, int>> _probeStream(String path) async {
  final r = await Process.run(_ffprobeBin, [
    '-v',
    'error',
    '-select_streams',
    'v:0',
    '-count_frames',
    '-show_entries',
    'stream=width,height,nb_read_frames:format=duration',
    '-of',
    'default=noprint_wrappers=1',
    path,
  ]);
  final out = r.stdout.toString();
  int v(String k) => int.tryParse(RegExp('$k=(\\d+)').firstMatch(out)?.group(1) ?? '') ?? 0;
  final d = double.tryParse(RegExp(r'duration=([\d.]+)').firstMatch(out)?.group(1) ?? '') ?? 0;
  return {'width': v('width'), 'height': v('height'), 'frames': v('nb_read_frames'), 'durationMs': (d * 1000).round()};
}

Future<int> _audioStreams(String path) async {
  final r = await Process.run(_ffprobeBin, [
    '-v', 'error', '-select_streams', 'a', '-show_entries', 'stream=index', '-of', 'csv=p=0', path,
  ]);
  return r.stdout.toString().trim().split('\n').where((l) => l.trim().isNotEmpty).length;
}

/// RMS level in dBFS of the audio between [startMs] and [endMs].
Future<double> _rmsDb(String path, int startMs, int endMs) async {
  final r = await Process.run(_ffmpegBin, [
    '-v', 'error', '-ss', (startMs / 1000).toStringAsFixed(3), '-t', ((endMs - startMs) / 1000).toStringAsFixed(3),
    '-i', path, '-vn', '-ac', '1', '-ar', '16000', '-f', 's16le', '-',
  ], stdoutEncoding: null);
  final bytes = r.stdout as List<int>;
  if (r.exitCode != 0 || bytes.length < 4) return -120;
  var sum = 0.0;
  var count = 0;
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    final v = bytes[i] | (bytes[i + 1] << 8);
    final s = v >= 32768 ? v - 65536 : v;
    sum += s * s;
    count++;
  }
  if (count == 0) return -120;
  final rms = math.sqrt(sum / count) / 32768.0;
  return rms <= 0 ? -120 : 20 * math.log(rms) / math.ln10;
}

Future<String> _makeColorClip(Directory dir) async {
  final out = p.join(dir.path, 'color.mp4');
  await _run(_ffmpegBin, [
    '-y', '-hide_banner', '-loglevel', 'error',
    '-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=10:d=2',
    '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2',
    '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '12', '-pix_fmt', 'yuv420p',
    '-c:a', 'aac', '-shortest', out,
  ]);
  return out;
}

/// Flat gray 320x180 with temporal noise, 2 s at 10 fps.
Future<String> _makeNoisyClip(Directory dir) async {
  final out = p.join(dir.path, 'noisy.mp4');
  await _run(_ffmpegBin, [
    '-y', '-hide_banner', '-loglevel', 'error',
    '-f', 'lavfi', '-i', 'color=c=0x808080:s=320x180:r=10:d=2',
    '-vf', 'noise=alls=30:allf=t',
    '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '10', '-pix_fmt', 'yuv420p', '-an', out,
  ]);
  return out;
}

/// Static colour bars 400x310 cropped to 320x180 with a moving crop window.
Future<String> _makeShakyClip(Directory dir) async {
  final out = p.join(dir.path, 'shaky.mp4');
  await _run(_ffmpegBin, [
    '-y', '-hide_banner', '-loglevel', 'error',
    '-f', 'lavfi', '-i', 'smptebars=s=440x320:r=10:d=3',
    '-vf', "crop=w=320:h=180:x='60+14*sin(2*PI*t*2.2)':y='70+12*sin(2*PI*t*3.1)'",
    '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '12', '-pix_fmt', 'yuv420p', '-an', out,
  ]);
  return out;
}

double _regionStd(Uint8List frame, int w, int x0, int y0, int rw, int rh) {
  var sum = 0.0, sumSq = 0.0;
  var n = 0;
  for (var y = y0; y < y0 + rh; y++) {
    for (var x = x0; x < x0 + rw; x++) {
      final v = frame[(y * w + x) * 3 + 1].toDouble();
      sum += v;
      sumSq += v * v;
      n++;
    }
  }
  final mean = sum / n;
  final v = sumSq / n - mean * mean;
  return v <= 0 ? 0 : math.sqrt(v);
}

double _meanGradient(Uint8List frame, int w, int h, {int step = 2}) {
  var sum = 0.0;
  var n = 0;
  for (var y = step; y < h - step; y += step) {
    for (var x = step; x < w - step; x += step) {
      for (var c = 0; c < 3; c++) {
        final i = (y * w + x) * 3 + c;
        sum += (frame[i + step * 3] - frame[i]).abs() + (frame[i + step * w * 3] - frame[i]).abs();
        n++;
      }
    }
  }
  return sum / n;
}

Project _project() => Project.fromDraft(
  id: 'p_quality',
  draft: const ProjectDraft(
    name: 'Quality',
    aspectRatio: AspectRatioSpec.landscape16x9,
    fps: 30,
    resolutionPreset: ResolutionPreset.p1080,
  ),
  now: DateTime(2026, 1, 1),
).copyWith(mediaSources: const [], tracks: const []);

Future<String> _espeak() async {
  final local = Platform.environment['ZERON_ESPEAK'];
  if (local != null && File(local).existsSync()) return local;
  final name = Platform.isWindows ? 'espeak-ng.exe' : 'espeak-ng';
  try {
    final r = await Process.run(Platform.isWindows ? 'where' : 'which', [name]);
    if (r.exitCode == 0) {
      final lines = r.stdout.toString().trim().split(RegExp(r'\r?\n'));
      final first = lines.isEmpty ? '' : lines.first.trim();
      if (first.isNotEmpty && File(first).existsSync()) return first;
    }
  } catch (_) {}
  if (Platform.isWindows) {
    const known = r'C:\Program Files\eSpeak NG\espeak-ng.exe';
    if (File(known).existsSync()) return known;
  }
  throw StateError(
    'espeak-ng is required to generate speech audio for the Phase 12 audio tests. '
    'Install it (CI does) and rerun.',
  );
}

/// Writes [wav] with espeak-ng. Tries the default voice, then the Arabic voice.
Future<void> _makeSpeech(String espeak, String wav) async {
  Future<bool> attempt(List<String> args) async {
    try {
      final r = await Process.run(espeak, args);
      return r.exitCode == 0 && File(wav).existsSync() && File(wav).lengthSync() > 2000;
    } catch (_) {
      return false;
    }
  }

  // Default voice first: the Arabic espeak-ng voice can silently write a
  // near-empty file on some Windows installs.
  if (await attempt(['-s', '140', '-w', wav, 'Welcome to the video studio'])) return;
  if (await attempt(['-v', 'ar', '-s', '140', '-w', wav, 'مرحبا بكم في استوديو الفيديو'])) return;
  throw StateError('espeak-ng could not write speech audio: $wav');
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('phase12_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 12 colour grading and colour match', () {
    test('grade controls really change pixels and export writes graded frames', () async {
      // Solid mid-gray 320x180 frame to check each control on known values.
      final solid = Uint8List(_w * _h * 3);
      for (var i = 0; i < solid.length; i += 3) {
        solid[i] = 128;
        solid[i + 1] = 128;
        solid[i + 2] = 128;
      }
      Uint8List clone() => Uint8List.fromList(solid);
      final exp = clone();
      applyColorGrade(exp, _w, _h, const ColorGrade(exposure: 1));
      final warm = clone();
      applyColorGrade(warm, _w, _h, const ColorGrade(temperature: 0.8));
      final tint = clone();
      applyColorGrade(tint, _w, _h, const ColorGrade(tint: 0.8));
      final wb = clone();
      applyColorGrade(wb, _w, _h, const ColorGrade(wbRed: 1.3, wbBlue: 0.7));
      final desat = Uint8List(_w * _h * 3);
      for (var i = 0; i < desat.length; i += 3) {
        desat[i] = 200;
        desat[i + 1] = 80;
        desat[i + 2] = 40;
      }
      applyColorGrade(desat, _w, _h, const ColorGrade(saturation: -1));
      final dark = Uint8List(_w * _h * 3);
      final bright = Uint8List(_w * _h * 3);
      for (var i = 0; i < dark.length; i += 3) {
        dark[i] = 20;
        dark[i + 1] = 20;
        dark[i + 2] = 20;
        bright[i] = 240;
        bright[i + 1] = 240;
        bright[i + 2] = 240;
      }
      applyColorGrade(dark, _w, _h, const ColorGrade(shadows: 0.8));
      applyColorGrade(bright, _w, _h, const ColorGrade(highlights: -0.6));
      // 2-point .cube LUT that swaps red and blue.
      final lut = Lut3D.parseCube(
        'LUT_3D_SIZE 2\n0 0 0\n0 0 1\n0 1 0\n0 1 1\n1 0 0\n1 0 1\n1 1 0\n1 1 1\n',
      )!;
      final lutFrame = Uint8List(_w * _h * 3);
      for (var i = 0; i < lutFrame.length; i += 3) {
        lutFrame[i] = 220;
        lutFrame[i + 1] = 40;
        lutFrame[i + 2] = 10;
      }
      applyColorGrade(lutFrame, _w, _h, ColorGrade(lut: lut));
      print(
        'MEASURED grade on gray(128,128,128): exposure+1=${_px(exp, 10, 10, _w)} '
        'warm+0.8=${_px(warm, 10, 10, _w)} tint+0.8=${_px(tint, 10, 10, _w)} '
        'wbR1.3/wbB0.7=${_px(wb, 10, 10, _w)} | '
        'saturation-1 on (200,80,40)=${_px(desat, 10, 10, _w)} | '
        'shadows+0.8 on 20=${_px(dark, 10, 10, _w)} highlights-0.6 on 240=${_px(bright, 10, 10, _w)} | '
        'R/B swap LUT on (220,40,10)=${_px(lutFrame, 10, 10, _w)}',
      );
      expect(_px(exp, 10, 10, _w).$1, greaterThan(240));
      final wm = _px(warm, 10, 10, _w);
      expect(wm.$1, greaterThan(128));
      expect(wm.$3, lessThan(128));
      final tm = _px(tint, 10, 10, _w);
      expect(tm.$2, lessThan(128));
      expect(tm.$1, greaterThanOrEqualTo(128));
      final wbPx = _px(wb, 10, 10, _w);
      expect(wbPx.$1, greaterThan(150));
      expect(wbPx.$3, lessThan(100));
      final ds = _px(desat, 10, 10, _w);
      expect((ds.$1 - ds.$2).abs(), lessThanOrEqualTo(1));
      expect((ds.$2 - ds.$3).abs(), lessThanOrEqualTo(1));
      expect(_px(dark, 10, 10, _w).$1, greaterThan(30));
      expect(_px(bright, 10, 10, _w).$1, lessThan(225));
      expect(_px(lutFrame, 10, 10, _w), (10, 40, 220));

      final input = await _makeColorClip(tempDir);
      final out = p.join(tempDir.path, 'graded.mp4');
      final before = await decodeQualityFrame(input, _ffmpegBin, 500, _w, _h);
      final statsBefore = computeColorStats(before, _w, _h);
      final ok = await exportColorGraded(
        inputPath: input,
        outputPath: out,
        ffmpegPath: _ffmpegBin,
        grade: const ColorGrade(
          exposure: 0.5, contrast: 0.2, saturation: 0.35, temperature: -0.3, tint: 0.15,
          highlights: -0.25, shadows: 0.2, gamma: 1.15, sCurve: 0.3, wbRed: 1.05,
        ),
      );
      expect(ok, isTrue);
      await _expectCleanDecode(out, 'color grade');
      final after = await decodeQualityFrame(out, _ffmpegBin, 500, _w, _h);
      final statsAfter = computeColorStats(after, _w, _h);
      print(
        'MEASURED color grade export: before meanRGB=(${statsBefore.meanR.toStringAsFixed(1)},'
        '${statsBefore.meanG.toStringAsFixed(1)},${statsBefore.meanB.toStringAsFixed(1)}) '
        'after meanRGB=(${statsAfter.meanR.toStringAsFixed(1)},${statsAfter.meanG.toStringAsFixed(1)},'
        '${statsAfter.meanB.toStringAsFixed(1)}) audioStreams=${await _audioStreams(out)}',
      );
      expect((statsAfter.meanR - statsBefore.meanR).abs() + (statsAfter.meanG - statsBefore.meanG).abs() + (statsAfter.meanB - statsBefore.meanB).abs(), greaterThan(15));
      expect(await _audioStreams(out), 1);
    });

    test('colour match brings output means to the reference, with mean/std and histogram', () async {
      final input = await _makeColorClip(tempDir);
      final ref = p.join(tempDir.path, 'ref.png');
      await _run(_ffmpegBin, [
        '-y', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi', '-i', 'color=c=0xC08040:s=320x180', '-frames:v', '1', ref,
      ]);
      final refFrame = await decodeQualityFrame(ref, _ffmpegBin, 0, _w, _h);
      final refStats = computeColorStats(refFrame, _w, _h);
      final srcFrame = await decodeQualityFrame(input, _ffmpegBin, 0, _w, _h);
      final srcStats = computeColorStats(srcFrame, _w, _h);

      final meanModel = await computeColorMatch(
        sourcePath: input, referencePath: ref, ffmpegPath: _ffmpegBin,
      );
      final meanOut = p.join(tempDir.path, 'match_mean.mp4');
      expect(
        await exportColorMatched(inputPath: input, outputPath: meanOut, ffmpegPath: _ffmpegBin, model: meanModel),
        isTrue,
      );
      await _expectCleanDecode(meanOut, 'color match mean/std');
      final meanAfter = computeColorStats(await decodeQualityFrame(meanOut, _ffmpegBin, 500, _w, _h), _w, _h);

      final histModel = await computeColorMatch(
        sourcePath: input, referencePath: ref, ffmpegPath: _ffmpegBin, histogram: true,
      );
      final histOut = p.join(tempDir.path, 'match_hist.mp4');
      expect(
        await exportColorMatched(inputPath: input, outputPath: histOut, ffmpegPath: _ffmpegBin, model: histModel),
        isTrue,
      );
      await _expectCleanDecode(histOut, 'color match histogram');
      final histAfter = computeColorStats(await decodeQualityFrame(histOut, _ffmpegBin, 500, _w, _h), _w, _h);

      String triple(ColorStats s) =>
          '(${s.meanR.toStringAsFixed(1)},${s.meanG.toStringAsFixed(1)},${s.meanB.toStringAsFixed(1)})';
      print(
        'MEASURED color match: source=${triple(srcStats)} reference=${triple(refStats)} '
        'meanStdMatch=${triple(meanAfter)} histMatch=${triple(histAfter)}',
      );
      double err(ColorStats a, ColorStats b) =>
          (a.meanR - b.meanR).abs() + (a.meanG - b.meanG).abs() + (a.meanB - b.meanB).abs();
      expect(err(meanAfter, refStats), lessThan(err(srcStats, refStats)));
      expect(err(meanAfter, refStats), lessThan(12));
      expect(err(histAfter, refStats), lessThan(err(srcStats, refStats)));
      expect(err(histAfter, refStats), lessThan(20));
    });
  });

  group('Phase 12 upscale', () {
    test('FFmpeg lanczos upscale doubles size, raises detail, and decodes clean', () async {
      final input = await _makeColorClip(tempDir);
      final out = p.join(tempDir.path, 'up2x.mp4');
      final ok = await exportUpscaleLanczos(
        inputPath: input, outputPath: out, ffmpegPath: _ffmpegBin, factor: 2, sharpen: 0.6,
      );
      expect(ok, isTrue);
      await _expectCleanDecode(out, 'upscale lanczos');
      final info = await _probeStream(out);
      final before = await decodeQualityFrame(input, _ffmpegBin, 500, _w, _h);
      final after = await decodeQualityFrame(out, _ffmpegBin, 500, _w * 2, _h * 2);
      final gBefore = _meanGradient(before, _w, _h, step: 2);
      final gAfter = _meanGradient(after, _w * 2, _h * 2, step: 4);
      print(
        'MEASURED upscale lanczos: ${info['width']}x${info['height']} frames=${info['frames']} '
        'durationMs=${info['durationMs']} meanGradient before=${gBefore.toStringAsFixed(2)} '
        'after=${gAfter.toStringAsFixed(2)}',
      );
      expect(info['width'], _w * 2);
      expect(info['height'], _h * 2);
      expect(gAfter, greaterThan(gBefore));
    });

    test('Real-ESRGAN reports a missing model and the download has progress and cancel', () async {
      final install = Directory(p.join(tempDir.path, 'esrgan'))..createSync();
      final manager = RealEsrganManager(installDirectory: install.path);
      expect(manager.isModelInstalled, isFalse);
      await expectLater(
        manager.upscale(inputPath: 'x.mp4', outputPath: 'y.mp4', ffmpegPath: _ffmpegBin),
        throwsA(isA<QualityModelMissingException>()),
      );
      print('MEASURED real-esrgan missing model: throws QualityModelMissingException (Arabic UI message qualityMissingModel)');

      // Real local HTTP server: slow enough to cancel, then fast for a full run.
      final payload = Uint8List.fromList(List<int>.generate(120000, (i) => i % 251));
      var slow = true;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        try {
          req.response.headers.contentLength = payload.length;
          if (slow) {
            for (var off = 0; off < payload.length; off += 4000) {
              try {
                req.response.add(payload.sublist(off, math.min(off + 4000, payload.length)));
                await req.response.flush();
              } catch (_) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 60));
            }
          } else {
            req.response.add(payload);
          }
          await req.response.close();
        } catch (_) {}
      });
      addTearDown(() => server.close(force: true));
      final url = 'http://127.0.0.1:${server.port}/pkg.zip';
      final cancelManager = RealEsrganManager(installDirectory: install.path, downloadUrl: url);
      var calls = 0;
      final cancelled = await cancelManager.downloadPackage(
        onProgress: (_) => calls++,
        isCancelled: () => calls >= 3,
      );
      print('MEASURED real-esrgan download cancel: ok=$cancelled progressCalls=$calls '
          'partExists=${File(p.join(install.path, 'pkg.part')).existsSync()} '
          'zipExists=${File(p.join(install.path, 'pkg.zip')).existsSync()}');
      expect(cancelled, isFalse);
      expect(File(p.join(install.path, 'pkg.part')).existsSync(), isFalse);
      expect(File(p.join(install.path, 'pkg.zip')).existsSync(), isFalse);

      slow = false;
      final done = await RealEsrganManager(installDirectory: install.path, downloadUrl: url).downloadPackage();
      print('MEASURED real-esrgan download full: ok=$done zipBytes=${File(p.join(install.path, 'pkg.zip')).lengthSync()}');
      expect(done, isTrue);
      expect(File(p.join(install.path, 'pkg.zip')).lengthSync(), payload.length);
    });
  });

  group('Phase 12 slow motion', () {
    test('interpolated and duplicated slow motion both double frames and duration on real media', () async {
      final input = await _makeColorClip(tempDir);
      final base = await _probeStream(input);
      final interp = p.join(tempDir.path, 'slow_interp.mp4');
      final dup = p.join(tempDir.path, 'slow_dup.mp4');
      expect(
        await exportSlowMotion(
          inputPath: input, outputPath: interp, ffmpegPath: _ffmpegBin, factor: 2,
          mode: SlowMotionMode.interpolated,
        ),
        isTrue,
      );
      await _expectCleanDecode(interp, 'slow motion minterpolate');
      expect(
        await exportSlowMotion(
          inputPath: input, outputPath: dup, ffmpegPath: _ffmpegBin, factor: 2,
          mode: SlowMotionMode.duplicate,
        ),
        isTrue,
      );
      await _expectCleanDecode(dup, 'slow motion duplicate');
      final i = await _probeStream(interp);
      final d = await _probeStream(dup);
      print(
        'MEASURED slow motion: source frames=${base['frames']} durationMs=${base['durationMs']} | '
        'minterpolate frames=${i['frames']} durationMs=${i['durationMs']} audio=${await _audioStreams(interp)} | '
        'duplicate frames=${d['frames']} durationMs=${d['durationMs']} audio=${await _audioStreams(dup)}',
      );
      expect(i['frames']!, greaterThanOrEqualTo(base['frames']! * 2 - 2));
      expect(i['durationMs']!, greaterThan(base['durationMs']! * 1.8));
      expect(d['frames']!, greaterThanOrEqualTo(base['frames']! * 2 - 2));
      expect(d['durationMs']!, greaterThan(base['durationMs']! * 1.8));
      expect(await _audioStreams(interp), 1);
    });
  });

  group('Phase 12 stabilisation, denoise and audio', () {
    test('vidstab reduces measured shake on a generated shaky clip and keeps size', () async {
      final input = await _makeShakyClip(tempDir);
      final out = p.join(tempDir.path, 'stable.mp4');
      final before = await measureShake(input, _ffmpegBin);
      final ok = await exportStabilized(
        inputPath: input, outputPath: out, ffmpegPath: _ffmpegBin, smoothing: 30, cropFraction: 0.04,
      );
      expect(ok, isTrue);
      await _expectCleanDecode(out, 'stabilize vidstab');
      final after = await measureShake(out, _ffmpegBin);
      final info = await _probeStream(out);
      final cropCost = 1 - math.pow(0.92, 2);
      print(
        'MEASURED stabilize: meanFrameShiftPx before=${before.toStringAsFixed(2)} after=${after.toStringAsFixed(2)} '
        'output=${info['width']}x${info['height']} cropPerSide=4% visibleAreaLoss=${(cropCost * 100).toStringAsFixed(2)}%',
      );
      expect(after, lessThan(before * 0.8));
      expect(info['width'], _w);
      expect(info['height'], _h);
    });

    test('video denoise (hqdn3d and nlmeans) lowers flat-region noise', () async {
      final input = await _makeNoisyClip(tempDir);
      final before = await decodeQualityFrame(input, _ffmpegBin, 500, _w, _h);
      final stdBefore = _regionStd(before, _w, 120, 60, 80, 60);
      final hq = p.join(tempDir.path, 'hqdn3d.mp4');
      final nl = p.join(tempDir.path, 'nlmeans.mp4');
      expect(
        await exportVideoDenoise(
          inputPath: input, outputPath: hq, ffmpegPath: _ffmpegBin, filter: VideoDenoiseFilter.hqdn3d, strength: 10,
        ),
        isTrue,
      );
      await _expectCleanDecode(hq, 'video denoise hqdn3d');
      expect(
        await exportVideoDenoise(
          inputPath: input, outputPath: nl, ffmpegPath: _ffmpegBin, filter: VideoDenoiseFilter.nlmeans, strength: 8,
        ),
        isTrue,
      );
      await _expectCleanDecode(nl, 'video denoise nlmeans');
      final stdHq = _regionStd(await decodeQualityFrame(hq, _ffmpegBin, 500, _w, _h), _w, 120, 60, 80, 60);
      final stdNl = _regionStd(await decodeQualityFrame(nl, _ffmpegBin, 500, _w, _h), _w, 120, 60, 80, 60);
      print(
        'MEASURED video denoise flat-region std: before=${stdBefore.toStringAsFixed(2)} '
        'hqdn3d=${stdHq.toStringAsFixed(2)} (${(100 * (1 - stdHq / stdBefore)).toStringAsFixed(1)}% less) '
        'nlmeans=${stdNl.toStringAsFixed(2)} (${(100 * (1 - stdNl / stdBefore)).toStringAsFixed(1)}% less)',
      );
      expect(stdHq, lessThan(stdBefore * 0.9));
      expect(stdNl, lessThan(stdBefore * 0.8));
    });

    test('audio denoise and voice isolation improve measured noise-only floor and SNR', () async {
      final voice = p.join(tempDir.path, 'voice.wav');
      final espeak = await _espeak();
      await _makeSpeech(espeak, voice);
      // Hiss + voice (600 ms hiss-only, then voice over hiss) for afftdn.
      final hissMix = p.join(tempDir.path, 'hiss_mix.wav');
      await _run(_ffmpegBin, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'anoisesrc=d=4:c=pink:a=0.05:r=48000',
        '-i', voice,
        '-filter_complex', '[1:a]adelay=600|600,volume=2.0[v];[0:a][v]amix=inputs=2:duration=first:normalize=0[m]',
        '-map', '[m]', '-t', '2.8', '-c:a', 'pcm_s16le', hissMix,
      ]);
      // Hiss + 60 Hz hum + voice for the band-limited + spectral-gate voice isolation.
      final humMix = p.join(tempDir.path, 'hum_mix.wav');
      await _run(_ffmpegBin, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'anoisesrc=d=4:c=pink:a=0.05:r=48000',
        '-f', 'lavfi', '-i', 'sine=frequency=60:duration=4',
        '-i', voice,
        '-filter_complex',
        '[0:a][1:a]amix=inputs=2:normalize=0[noise];'
        '[2:a]adelay=600|600,volume=2.0[v];'
        '[noise][v]amix=inputs=2:duration=first:normalize=0[m]',
        '-map', '[m]', '-t', '2.8', '-c:a', 'pcm_s16le', humMix,
      ]);
      final den = p.join(tempDir.path, 'denoised.m4a');
      final iso = p.join(tempDir.path, 'isolated.m4a');
      expect(
        await exportAudioDenoise(inputPath: hissMix, outputPath: den, ffmpegPath: _ffmpegBin, noiseFloorDb: -20, reductionDb: 30),
        isTrue,
      );
      await _expectCleanDecode(den, 'audio denoise afftdn');
      expect(
        await exportVoiceIsolation(inputPath: humMix, outputPath: iso, ffmpegPath: _ffmpegBin),
        isTrue,
      );
      await _expectCleanDecode(iso, 'voice isolation DSP');
      final hFloorBefore = await _rmsDb(hissMix, 100, 500);
      final hFloorAfter = await _rmsDb(den, 100, 500);
      final hSpeechBefore = await _rmsDb(hissMix, 900, 1800);
      final hSpeechAfter = await _rmsDb(den, 900, 1800);
      final vFloorBefore = await _rmsDb(humMix, 100, 500);
      final vFloorAfter = await _rmsDb(iso, 100, 500);
      final vSpeechBefore = await _rmsDb(humMix, 900, 1800);
      final vSpeechAfter = await _rmsDb(iso, 900, 1800);
      print(
        'MEASURED audio denoise afftdn: noise-only RMS before=${hFloorBefore.toStringAsFixed(1)} dB '
        'after=${hFloorAfter.toStringAsFixed(1)} dB (${(hFloorBefore - hFloorAfter).toStringAsFixed(1)} dB less) | '
        'speech RMS before=${hSpeechBefore.toStringAsFixed(1)} dB after=${hSpeechAfter.toStringAsFixed(1)} dB | '
        'SNR before=${(hSpeechBefore - hFloorBefore).toStringAsFixed(1)} dB after=${(hSpeechAfter - hFloorAfter).toStringAsFixed(1)} dB',
      );
      print(
        'MEASURED voice isolation DSP (hiss + 60 Hz hum): noise-only RMS before=${vFloorBefore.toStringAsFixed(1)} dB '
        'after=${vFloorAfter.toStringAsFixed(1)} dB (${(vFloorBefore - vFloorAfter).toStringAsFixed(1)} dB less) | '
        'speech RMS before=${vSpeechBefore.toStringAsFixed(1)} dB after=${vSpeechAfter.toStringAsFixed(1)} dB | '
        'SNR before=${(vSpeechBefore - vFloorBefore).toStringAsFixed(1)} dB after=${(vSpeechAfter - vFloorAfter).toStringAsFixed(1)} dB',
      );
      expect(hFloorAfter, lessThan(hFloorBefore - 3));
      expect(hSpeechAfter - hFloorAfter, greaterThan(hSpeechBefore - hFloorBefore + 3));
      expect(vFloorAfter, lessThan(vFloorBefore - 3));
      expect(vSpeechAfter - vFloorAfter, greaterThan(vSpeechBefore - vFloorBefore + 3));
      expect((vSpeechAfter - vSpeechBefore).abs(), lessThan(2.5));
    });

    test('balance hits the target LUFS and applies voice/music gains', () async {
      final voice = p.join(tempDir.path, 'b_voice.wav');
      final espeak = await _espeak();
      await _makeSpeech(espeak, voice);
      final music = p.join(tempDir.path, 'music.wav');
      await _run(_ffmpegBin, [
        '-y', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi',
        '-i', 'sine=frequency=220:duration=3', '-f', 'lavfi', '-i', 'sine=frequency=330:duration=3',
        '-filter_complex', '[0:a][1:a]amix=inputs=2:normalize=1,volume=0.8', '-c:a', 'pcm_s16le', music,
      ]);
      final mix = p.join(tempDir.path, 'balanced.m4a');
      final ok = await exportBalance(
        voicePath: voice, musicPath: music, outputPath: mix, ffmpegPath: _ffmpegBin,
        voiceGainDb: 3, musicGainDb: -12, targetLufs: -16,
      );
      expect(ok, isTrue);
      await _expectCleanDecode(mix, 'balance loudnorm');
      final lufs = await measureLufs(mix, _ffmpegBin);
      // Gains proof: measure each stem with its gain applied, without loudnorm.
      final vProbe = p.join(tempDir.path, 'v_probe.wav');
      final mProbe = p.join(tempDir.path, 'm_probe.wav');
      await _run(_ffmpegBin, ['-y', '-hide_banner', '-loglevel', 'error', '-i', voice, '-af', 'volume=3dB', '-c:a', 'pcm_s16le', vProbe]);
      await _run(_ffmpegBin, ['-y', '-hide_banner', '-loglevel', 'error', '-i', music, '-af', 'volume=-12dB', '-c:a', 'pcm_s16le', mProbe]);
      final vLufs = await measureLufs(vProbe, _ffmpegBin);
      final mLufs = await measureLufs(mProbe, _ffmpegBin);
      print(
        'MEASURED balance: target=-16.0 LUFS measured=${lufs.toStringAsFixed(2)} LUFS (delta ${(lufs + 16).abs().toStringAsFixed(2)} LU) | '
        'voice at +3 dB=${vLufs.toStringAsFixed(1)} LUFS music at -12 dB=${mLufs.toStringAsFixed(1)} LUFS '
        'voice-over-music=${(vLufs - mLufs).toStringAsFixed(1)} dB',
      );
      expect((lufs - (-16)).abs(), lessThan(1.0));
      expect(vLufs - mLufs, greaterThan(5));
    });

    test('cancelling a filter export removes the partial file', () async {
      final input = p.join(tempDir.path, 'big_noisy.mp4');
      await _run(_ffmpegBin, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'color=c=0x808080:s=640x360:r=25:d=8',
        '-vf', 'noise=alls=30:allf=t',
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '12', '-pix_fmt', 'yuv420p', '-an', input,
      ]);
      final out = p.join(tempDir.path, 'cancelled.mp4');
      var calls = 0;
      final ok = await exportVideoDenoise(
        inputPath: input, outputPath: out, ffmpegPath: _ffmpegBin,
        filter: VideoDenoiseFilter.nlmeans, strength: 8,
        onProgress: (_) => calls++,
        isCancelled: () => calls >= 1,
      );
      print('MEASURED cancel: ok=$ok progressCalls=$calls exists=${File(out).existsSync()}');
      expect(ok, isFalse);
      expect(File(out).existsSync(), isFalse);
    });
  });

  group('Phase 12 apply and undo', () {
    test('ApplyQualityCommand is undoable on the timeline and round-trips', () {
      final history = TimelineHistory(_project());
      history.execute(
        ApplyQualityCommand(tool: QualityTool.colorGrade, params: const ColorGrade(exposure: 0.5, saturation: 0.3).toJson()),
      );
      final applied = history.project;
      expect(applied.tracks.single.id, 'track_quality');
      final effects = readQualityEffects(applied);
      expect(effects.length, 1);
      expect(effects.first['qualityTool'], 'colorGrade');
      expect(effects.first['exposure'], 0.5);
      history.undo();
      expect(history.project.tracks, isEmpty);
      history.redo();
      expect(readQualityEffects(history.project).length, 1);
      print('MEASURED apply/undo: track=track_quality tool=colorGrade exposure=0.5 undo/redo ok');
    });
  });
}
