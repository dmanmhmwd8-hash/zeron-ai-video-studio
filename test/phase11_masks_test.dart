// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/masks/application/mask_service.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

final String _ffmpegDir =
    Platform.environment['FFMPEG_DIR'] ?? '/opt/freebuff/ffmpeg/bin';
final String _ffmpegBin =
    '$_ffmpegDir/${Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg'}';
final String _ffprobeBin =
    '$_ffmpegDir/${Platform.isWindows ? 'ffprobe.exe' : 'ffprobe'}';

const int _w = 320;
const int _h = 240;

Future<void> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) {
    throw StateError('$exe failed (${r.exitCode}): ${r.stderr}');
  }
}

(int, int, int) _px(Uint8List frame, int x, int y) {
  final i = (y * _w + x) * 3;
  return (frame[i], frame[i + 1], frame[i + 2]);
}

int _dist((int, int, int) a, (int, int, int) b) {
  final dr = a.$1 - b.$1;
  final dg = a.$2 - b.$2;
  final db = a.$3 - b.$3;
  return (dr * dr + dg * dg + db * db);
}

Future<Uint8List> _frame(String path, int ms) =>
    decodeRgbFrame(path, _ffmpegBin, ms, _w, _h);

Future<(int, int, int, int)> _probe(String path) async {
  final r = await Process.run(_ffprobeBin, [
    '-v',
    'error',
    '-select_streams',
    'v:0',
    '-show_entries',
    'stream=width,height:format=duration',
    '-of',
    'default=noprint_wrappers=1',
    path,
  ]);
  final out = r.stdout.toString();
  int v(String k) =>
      int.tryParse(RegExp('$k=(\\d+)').firstMatch(out)?.group(1) ?? '') ?? 0;
  final d =
      double.tryParse(
        RegExp(r'duration=([\d.]+)').firstMatch(out)?.group(1) ?? '',
      ) ??
      0;
  return (v('width'), v('height'), (d * 1000).round(), 0);
}

Future<void> _expectCleanDecode(String path, String label) async {
  final r = await Process.run(_ffmpegBin, [
    '-v',
    'error',
    '-i',
    path,
    '-f',
    'null',
    '-',
  ]);
  print(
    'MEASURED $label decode: exit=${r.exitCode} stderr="${r.stderr.toString().trim()}"',
  );
  expect(r.exitCode, 0);
  expect(r.stderr.toString().trim(), isEmpty);
}

/// 2 s, 10 fps, blue background. A red 60x60 block (x 120..179, y 90..149)
/// is visible only during the first second (t < 1 s).
Future<String> _makeEraseClip(Directory dir) async {
  final out = p.join(dir.path, 'erase.mp4');
  await _run(_ffmpegBin, [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=c=0x0000C8:s=320x240:r=10:d=2',
    '-vf',
    "drawbox=x=120:y=90:w=60:h=60:color=0xDC0000:t=fill:enable='lt(t,1)'",
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-crf',
    '10',
    '-pix_fmt',
    'yuv420p',
    '-an',
    out,
  ]);
  return out;
}

/// 2 s, 10 fps, blue background with a fixed red 60x60 block.
Future<String> _makeBlockClip(Directory dir) async {
  final out = p.join(dir.path, 'block.mp4');
  await _run(_ffmpegBin, [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=c=0x0000C8:s=320x240:r=10:d=2',
    '-vf',
    'drawbox=x=120:y=90:w=60:h=60:color=0xDC0000:t=fill',
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-crf',
    '10',
    '-pix_fmt',
    'yuv420p',
    '-an',
    out,
  ]);
  return out;
}

/// 2 s, 10 fps, blue background. A red 30x30 block moves right:
/// x(t) = 20 + 100 t (pixels), y = 100.
Future<String> _makeMovingBlockClip(Directory dir) async {
  final out = p.join(dir.path, 'moving_block.mp4');
  await _run(_ffmpegBin, [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=c=0x0000C8:s=320x240:r=10:d=2',
    '-f',
    'lavfi',
    '-i',
    'color=c=0xDC0000:s=30x30:r=10:d=2',
    '-filter_complex',
    "[0:v][1:v]overlay=x='20+t*100':y=100:shortest=1",
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-crf',
    '10',
    '-pix_fmt',
    'yuv420p',
    '-an',
    out,
  ]);
  return out;
}

/// 3 s, 10 fps. Skin-coloured ellipse (centre 160,110; radii 40 and 50) on a
/// dark green background for t < 2 s, then only the green background.
Future<String> _makeFaceClip(Directory dir) async {
  final out = p.join(dir.path, 'face.mp4');
  const inFace = 'lt(((X-157)*(X-157))/1600+((Y-107)*(Y-107))/2500,1)*lt(T,2)';
  await _run(_ffmpegBin, [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=c=0x14781E:s=320x240:r=10:d=3',
    '-vf',
    "format=rgb24,geq=r='if($inFace,224,20)':g='if($inFace,172,120)':b='if($inFace,140,30)'",
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-crf',
    '10',
    '-pix_fmt',
    'yuv420p',
    '-an',
    out,
  ]);
  return out;
}

Project _project() => Project.fromDraft(
  id: 'p_masks',
  draft: const ProjectDraft(
    name: 'Masks',
    aspectRatio: AspectRatioSpec.landscape16x9,
    fps: 30,
    resolutionPreset: ResolutionPreset.p1080,
  ),
  now: DateTime(2026, 1, 1),
).copyWith(mediaSources: const [], tracks: const []);

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('phase11_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Mask keyframes, undo and apply', () {
    test('keyframe edits are undoable one step at a time and interpolate', () {
      final editor = MaskKeyframeEditor();
      editor.setKeyframe(0, const MaskRect(0.1, 0.1, 0.2, 0.2));
      editor.setKeyframe(1000, const MaskRect(0.5, 0.1, 0.2, 0.2));
      expect(editor.track.keyframes.length, 2);
      expect(editor.canUndo, isTrue);
      final mid = editor.track.rectAt(500)!;
      expect(mid.x, closeTo(0.3, 1e-9));
      editor.removeKeyframe(1000);
      expect(editor.track.keyframes.length, 1);
      expect(editor.undo(), isTrue);
      expect(editor.track.keyframes.length, 2);
      expect(editor.undo(), isTrue);
      expect(editor.track.keyframes.length, 1);
      expect(editor.undo(), isTrue);
      expect(editor.track.keyframes, isEmpty);
      expect(editor.canUndo, isFalse);
      expect(editor.redo(), isTrue);
      expect(editor.redo(), isTrue);
      expect(editor.track.keyframes.length, 2);
      expect(editor.track.rectAt(500)!.x, closeTo(0.3, 1e-9));
    });

    test('apply command is undoable on the timeline and round-trips', () {
      final history = TimelineHistory(_project());
      final track = MaskTrack(const [
        MaskKeyframe(timeMs: 0, rect: MaskRect(0.25, 0.25, 0.5, 0.5)),
        MaskKeyframe(timeMs: 1000, rect: MaskRect(0.3, 0.3, 0.4, 0.4)),
      ]);
      history.execute(ApplyMaskCommand(mode: MaskMode.magicMask, track: track));
      final applied = history.project;
      expect(applied.tracks.single.id, 'track_masks');
      expect(applied.tracks.single.clips.length, 2);
      final back = readMaskTrack(applied);
      expect(back.keyframes.length, 2);
      expect(back.keyframes[1].timeMs, 1000);
      expect(back.keyframes[1].rect.w, closeTo(0.4, 1e-9));
      history.undo();
      expect(history.project.tracks, isEmpty);
      history.redo();
      expect(history.project.tracks.single.clips.length, 2);
    });
  });

  group('Phase 11 masks on real FFmpeg media', () {
    test('object erase fills the region from the reference frame and leaves the rest unchanged', () async {
      final input = await _makeEraseClip(tempDir);
      final out = p.join(tempDir.path, 'erased.mp4');
      final reference = await _frame(input, 1500);
      final track = MaskTrack(const [
        MaskKeyframe(
          timeMs: 0,
          rect: MaskRect(115 / _w, 85 / _h, 70 / _w, 70 / _h),
        ),
        MaskKeyframe(
          timeMs: 1000,
          rect: MaskRect(115 / _w, 85 / _h, 70 / _w, 70 / _h),
        ),
      ]);
      final ok = await exportMasked(
        inputPath: input,
        outputPath: out,
        ffmpegPath: _ffmpegBin,
        options: MaskExportOptions(
          mode: MaskMode.erase,
          track: track,
          startMs: 0,
          endMs: 1000,
          referenceMs: 1500,
        ),
      );
      expect(ok, isTrue);
      final (w, h, dur, _) = await _probe(out);
      expect(w, _w);
      expect(h, _h);
      expect(dur, greaterThan(1800));
      await _expectCleanDecode(out, 'erase');

      final before = await _frame(input, 500);
      final after = await _frame(out, 500);
      final insideBefore = _px(before, 150, 120);
      final insideAfter = _px(after, 150, 120);
      final refPx = _px(reference, 150, 120);
      final outsideBefore = _px(before, 20, 20);
      final outsideAfter = _px(after, 20, 20);
      final lateAfter = _px(await _frame(out, 1500), 150, 120);
      print(
        'MEASURED erase t=500ms: inside before=$insideBefore after=$insideAfter '
        'reference=$refPx | outside before=$outsideBefore after=$outsideAfter | '
        't=1500ms inside=$lateAfter',
      );
      expect(
        _dist(insideAfter, refPx),
        lessThan(30 * 30 * 3),
        reason: 'erased pixel should match the reference frame background',
      );
      expect(
        _dist(insideAfter, insideBefore),
        greaterThan(80 * 80 * 3),
        reason: 'red block should be gone',
      );
      expect(
        _dist(outsideAfter, outsideBefore),
        lessThan(20 * 20 * 3),
        reason: 'pixels outside the mask must not change',
      );
      expect(
        _dist(lateAfter, _px(reference, 150, 120)),
        lessThan(20 * 20 * 3),
        reason: 'frames after the erase window must not change',
      );
    });

    test('background removal keys the border colour and keeps the subject', () async {
      final input = await _makeBlockClip(tempDir);
      final out = p.join(tempDir.path, 'bg_removed.mp4');
      final ok = await exportMasked(
        inputPath: input,
        outputPath: out,
        ffmpegPath: _ffmpegBin,
        options: const MaskExportOptions(mode: MaskMode.backgroundRemoval),
      );
      expect(ok, isTrue);
      await _expectCleanDecode(out, 'background removal');
      final before = await _frame(input, 500);
      final after = await _frame(out, 500);
      final bgBefore = _px(before, 20, 20);
      final bgAfter = _px(after, 20, 20);
      final blockBefore = _px(before, 150, 120);
      final blockAfter = _px(after, 150, 120);
      var expected = 0, removed = 0, both = 0;
      for (var y = 0; y < _h; y++) {
        for (var x = 0; x < _w; x++) {
          final b = _px(before, x, y);
          final a = _px(after, x, y);
          final isBg = b.$3 > 150 && b.$1 < 70 && b.$2 < 70;
          final isKeyed = a.$2 > 170 && a.$1 < 90 && a.$3 < 90;
          if (isBg) expected++;
          if (isKeyed) removed++;
          if (isBg && isKeyed) both++;
        }
      }
      final iou = both / (expected + removed - both);
      print(
        'MEASURED background removal: bg before=$bgBefore after=$bgAfter | '
        'block before=$blockBefore after=$blockAfter | '
        'bgPixels=$expected keyedPixels=$removed IoU=${iou.toStringAsFixed(4)}',
      );
      expect(
        bgAfter.$2,
        greaterThan(170),
        reason: 'background should become chroma green',
      );
      expect(bgAfter.$1, lessThan(90));
      expect(
        _dist(blockAfter, blockBefore),
        lessThan(25 * 25 * 3),
        reason: 'the subject block must keep its colour',
      );
      expect(iou, greaterThan(0.95));
    });

    test('magic mask colour tracker follows a moving block and the blur changes only the tracked area', () async {
      final input = await _makeMovingBlockClip(tempDir);
      const seed = MaskRect(20 / _w, 100 / _h, 30 / _w, 30 / _h);
      final kfs = await trackMask(
        videoPath: input,
        ffmpegPath: _ffmpegBin,
        seed: seed,
        seedTimeMs: 0,
        sampleFps: 10,
        tolerance: 60,
      );
      expect(kfs.length, greaterThanOrEqualTo(15));
      var maxErr = 0.0;
      var sumErr = 0.0;
      for (final k in kfs) {
        final tSec = k.timeMs / 1000;
        final trueCx = 20 + 100 * tSec + 15;
        final err = (k.rect.centerX * _w - trueCx).abs();
        if (err > maxErr) maxErr = err;
        sumErr += err;
      }
      final meanErr = sumErr / kfs.length;
      print(
        'MEASURED tracker: frames=${kfs.length} meanCentreErrorPx=${meanErr.toStringAsFixed(2)} '
        'maxCentreErrorPx=${maxErr.toStringAsFixed(2)} first=${kfs.first.rect} last=${kfs.last.rect}',
      );
      expect(
        maxErr,
        lessThan(15),
        reason: 'tracked centre should stay on the moving block',
      );
      expect(meanErr, lessThan(8));

      final out = p.join(tempDir.path, 'masked.mp4');
      final ok = await exportMasked(
        inputPath: input,
        outputPath: out,
        ffmpegPath: _ffmpegBin,
        options: MaskExportOptions(
          mode: MaskMode.magicMask,
          track: MaskTrack(kfs),
          startMs: 0,
          endMs: 2000,
          blurRadius: 8,
        ),
      );
      expect(ok, isTrue);
      await _expectCleanDecode(out, 'magic mask');
      final before = await _frame(input, 1000);
      final after = await _frame(out, 1000);
      // At t=1.0 s the block is at x 120..149, y 100..129. The box blur mixes
      // the block edge with the background; the block centre stays red.
      final blockBefore = _px(before, 122, 115);
      final blockAfter = _px(after, 122, 115);
      final centreBefore = _px(before, 135, 115);
      final centreAfter = _px(after, 135, 115);
      final bgBefore = _px(before, 20, 20);
      final bgAfter = _px(after, 20, 20);
      final farBefore = _px(before, 260, 40);
      final farAfter = _px(after, 260, 40);
      print(
        'MEASURED magic mask t=1000ms: blockEdge before=$blockBefore after=$blockAfter | '
        'centre before=$centreBefore after=$centreAfter | '
        'bg before=$bgBefore after=$bgAfter | far before=$farBefore after=$farAfter',
      );
      expect(
        _dist(blockAfter, blockBefore),
        greaterThan(30 * 30 * 3),
        reason:
            'blur inside the tracked mask must change the block edge pixels',
      );
      expect(_dist(bgAfter, bgBefore), lessThan(20 * 20 * 3));
      expect(_dist(farAfter, farBefore), lessThan(20 * 20 * 3));
    });

    test('face blur detects the synthetic face, blurs it, and leaves other pixels alone', () async {
      final input = await _makeFaceClip(tempDir);
      const gt = MaskRect(117 / _w, 57 / _h, 80 / _w, 100 / _h);
      var detectedOnFace = 0;
      var faceFrames = 0;
      var sumIou = 0.0;
      var detectedOnEmpty = 0;
      var emptyFrames = 0;
      for (var ms = 100; ms < 2000; ms += 200) {
        final f = await _frame(input, ms);
        final boxes = detectFaces(f, _w, _h);
        faceFrames++;
        if (boxes.isNotEmpty) {
          detectedOnFace++;
          final b = boxes.first;
          final ix =
              ((b.right < gt.right ? b.right : gt.right) -
                      (b.x > gt.x ? b.x : gt.x))
                  .clamp(0.0, 1.0);
          final iy =
              ((b.bottom < gt.bottom ? b.bottom : gt.bottom) -
                      (b.y > gt.y ? b.y : gt.y))
                  .clamp(0.0, 1.0);
          final inter = ix * iy;
          final union = b.w * b.h + gt.w * gt.h - inter;
          sumIou += union <= 0 ? 0 : inter / union;
        }
      }
      for (var ms = 2100; ms < 3000; ms += 200) {
        final f = await _frame(input, ms);
        emptyFrames++;
        if (detectFaces(f, _w, _h).isNotEmpty) detectedOnEmpty++;
      }
      final meanIou = detectedOnFace == 0 ? 0.0 : sumIou / detectedOnFace;
      print(
        'MEASURED face detector: faceFrames=$faceFrames detected=$detectedOnFace '
        'meanIoU=${meanIou.toStringAsFixed(3)} | emptyFrames=$emptyFrames '
        'falsePositives=$detectedOnEmpty',
      );
      expect(detectedOnFace, faceFrames);
      expect(meanIou, greaterThan(0.6));
      expect(detectedOnEmpty, 0);

      final out = p.join(tempDir.path, 'face_blurred.mp4');
      final ok = await exportMasked(
        inputPath: input,
        outputPath: out,
        ffmpegPath: _ffmpegBin,
        options: const MaskExportOptions(mode: MaskMode.faceBlur),
      );
      expect(ok, isTrue);
      await _expectCleanDecode(out, 'face blur');
      final before = await _frame(input, 500);
      final after = await _frame(out, 500);
      // Detection box is the GT box expanded by 10 %: x 109..205, y 47..167.
      const boxL = 109, boxT = 47, boxR = 205, boxB = 167;
      var changedInside = 0;
      var insideTotal = 0;
      var changedOutside = 0;
      var outsideTotal = 0;
      for (var y = 0; y < _h; y++) {
        for (var x = 0; x < _w; x++) {
          final d = _dist(_px(before, x, y), _px(after, x, y));
          final inside = x >= boxL && x < boxR && y >= boxT && y < boxB;
          if (inside) {
            insideTotal++;
            if (d > 20 * 20 * 3) changedInside++;
          } else {
            outsideTotal++;
            if (d > 45 * 45 * 3) changedOutside++;
          }
        }
      }
      final emptyBefore = await _frame(input, 2500);
      final emptyAfter = await _frame(out, 2500);
      var emptyChanged = 0;
      for (var y = 0; y < _h; y += 4) {
        for (var x = 0; x < _w; x += 4) {
          if (_dist(_px(emptyBefore, x, y), _px(emptyAfter, x, y)) >
              30 * 30 * 3) {
            emptyChanged++;
          }
        }
      }
      print(
        'MEASURED face blur t=500ms: changedInsideBox=$changedInside/$insideTotal '
        '(${(100 * changedInside / insideTotal).toStringAsFixed(1)}%) '
        'changedOutsideBox=$changedOutside/$outsideTotal | '
        'no-face frame t=2500ms changedSamples=$emptyChanged',
      );
      expect(
        changedInside,
        greaterThan(insideTotal * 0.05),
        reason: 'face box pixels must be blurred',
      );
      expect(
        changedOutside,
        0,
        reason: 'pixels outside the face box must not change',
      );
      expect(emptyChanged, 0, reason: 'frames without a face must not change');
    });

    test('cancelling an export removes the partial file and returns false', () async {
      final input = await _makeBlockClip(tempDir);
      final out = p.join(tempDir.path, 'cancelled.mp4');
      var calls = 0;
      final ok = await exportMasked(
        inputPath: input,
        outputPath: out,
        ffmpegPath: _ffmpegBin,
        options: const MaskExportOptions(mode: MaskMode.backgroundRemoval),
        onProgress: (_) => calls++,
        isCancelled: () => calls >= 2,
      );
      print(
        'MEASURED cancel: ok=$ok progressCalls=$calls exists=${File(out).existsSync()}',
      );
      expect(ok, isFalse);
      expect(File(out).existsSync(), isFalse);
    });
  });
}
