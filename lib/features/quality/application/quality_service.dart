import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

part 'quality_filters.dart';

/// Phase 12 image-quality and audio-quality operations. Everything runs
/// offline:
///  * Colour grade: per-pixel Dart grading in the render path (exposure,
///    contrast, saturation, temperature, tint, highlights, shadows, white
///    balance gains, gamma, S-curve, optional .cube 3D LUT).
///  * Colour match: mean/std or histogram matching to a reference still/frame.
///  * Upscale: FFmpeg lanczos + unsharp (always available) or Real-ESRGAN
///    (BSD-3, ncnn-vulkan binary and model downloaded on request) with CPU
///    fallback to the FFmpeg path.
///  * Slow motion: FFmpeg minterpolate (motion interpolation) or frame
///    duplication.
///  * Stabilisation: FFmpeg vidstabdetect + vidstabtransform with a fixed
///    crop.
///  * Denoise: FFmpeg hqdn3d / nlmeans for video, afftdn for audio.
///  * Voice isolation: band-limited voice path plus spectral gating (afftdn).
///    Balance: voice/music gains plus loudnorm to a target LUFS.
enum QualityTool {
  colorGrade,
  colorMatch,
  upscale,
  slowMotion,
  stabilize,
  denoise,
  voiceBalance,
}

class QualityProbe {
  const QualityProbe({
    required this.width,
    required this.height,
    required this.fps,
    required this.durationMs,
    required this.hasAudio,
  });

  final int width;
  final int height;
  final double fps;
  final int durationMs;
  final bool hasAudio;
}

Future<QualityProbe> probeQualityMedia(
  String inputPath,
  String ffmpegPath,
) async {
  final ffprobe = p.join(p.dirname(ffmpegPath), p.basenameWithoutExtension(ffmpegPath) == 'ffmpeg'
      ? (Platform.isWindows ? 'ffprobe.exe' : 'ffprobe')
      : (Platform.isWindows ? 'ffprobe.exe' : 'ffprobe'));
  final result = await Process.run(ffprobe, [
    '-v',
    'error',
    '-show_entries',
    'stream=codec_type,width,height,r_frame_rate:format=duration',
    '-of',
    'json',
    inputPath,
  ]);
  if (result.exitCode != 0) {
    throw StateError('ffprobe failed: ${result.stderr}');
  }
  final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
  final streams = (json['streams'] as List? ?? const []).cast<Map>();
  var width = 0;
  var height = 0;
  var fps = 0.0;
  var hasAudio = false;
  for (final s in streams) {
    if (s['codec_type'] == 'audio') hasAudio = true;
    if (s['codec_type'] == 'video' && width == 0) {
      width = (s['width'] as num?)?.toInt() ?? 0;
      height = (s['height'] as num?)?.toInt() ?? 0;
      final rate = '${s['r_frame_rate'] ?? '0/1'}';
      final parts = rate.split('/');
      if (parts.length == 2) {
        final n = double.tryParse(parts[0]) ?? 0;
        final d = double.tryParse(parts[1]) ?? 1;
        fps = d == 0 ? 0 : n / d;
      }
    }
  }
  final duration = double.tryParse('${(json['format'] as Map?)?['duration'] ?? ''}') ?? 0;
  return QualityProbe(
    width: width,
    height: height,
    fps: fps <= 0 ? 25 : fps,
    durationMs: (duration * 1000).round(),
    hasAudio: hasAudio,
  );
}

Future<Uint8List> decodeQualityFrame(
  String inputPath,
  String ffmpegPath,
  int timeMs,
  int width,
  int height,
) async {
  final result = await Process.run(ffmpegPath, [
    '-v',
    'error',
    '-ss',
    (timeMs / 1000).toStringAsFixed(3),
    '-i',
    inputPath,
    '-frames:v',
    '1',
    '-f',
    'rawvideo',
    '-pix_fmt',
    'rgb24',
    '-',
  ], stdoutEncoding: null);
  final bytes = result.stdout as List<int>;
  if (result.exitCode != 0 || bytes.length < width * height * 3) {
    throw StateError('could not decode a frame at $timeMs ms: ${result.stderr}');
  }
  return Uint8List.fromList(bytes.sublist(0, width * height * 3));
}

int _byte(num v) => v < 0 ? 0 : (v > 255 ? 255 : v.round());

double _clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

/// A parsed 3D LUT (.cube, LUT_3D_SIZE up to 65).
class Lut3D {
  Lut3D(this.size, this.table);

  final int size;

  /// Red changes fastest, then green, then blue.
  final Float32List table;

  static Lut3D? parseCube(String text) {
    var size = 0;
    final values = <double>[];
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.toUpperCase().startsWith('LUT_3D_SIZE')) {
        size = int.tryParse(line.split(RegExp(r'\s+')).last) ?? 0;
        continue;
      }
      if (RegExp(r'^[A-Za-z]').hasMatch(line)) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 3) continue;
      for (var i = 0; i < 3; i++) {
        final v = double.tryParse(parts[i]);
        if (v != null) values.add(v);
      }
    }
    if (size < 2 || size > 65 || values.length != size * size * size * 3) {
      return null;
    }
    return Lut3D(size, Float32List.fromList(values));
  }

  (int, int, int) sample(int r, int g, int b) {
    final n = size - 1;
    final rf = r / 255 * n;
    final gf = g / 255 * n;
    final bf = b / 255 * n;
    final r0 = rf.floor().clamp(0, n - 1);
    final g0 = gf.floor().clamp(0, n - 1);
    final b0 = bf.floor().clamp(0, n - 1);
    final r1 = math.min(r0 + 1, n);
    final g1 = math.min(g0 + 1, n);
    final b1 = math.min(b0 + 1, n);
    final fr = rf - r0;
    final fg = gf - g0;
    final fb = bf - b0;
    double at(int ri, int gi, int bi, int c) =>
        table[((bi * size + gi) * size + ri) * 3 + c];
    double tri(int c) {
      final c00 = at(r0, g0, b0, c) * (1 - fr) + at(r1, g0, b0, c) * fr;
      final c10 = at(r0, g1, b0, c) * (1 - fr) + at(r1, g1, b0, c) * fr;
      final c01 = at(r0, g0, b1, c) * (1 - fr) + at(r1, g0, b1, c) * fr;
      final c11 = at(r0, g1, b1, c) * (1 - fr) + at(r1, g1, b1, c) * fr;
      final c0 = c00 * (1 - fg) + c10 * fg;
      final c1 = c01 * (1 - fg) + c11 * fg;
      return c0 * (1 - fb) + c1 * fb;
    }

    return (_byte(tri(0) * 255), _byte(tri(1) * 255), _byte(tri(2) * 255));
  }
}

/// Colour grade controls. Defaults are neutral (no change).
class ColorGrade {
  const ColorGrade({
    this.exposure = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.temperature = 0,
    this.tint = 0,
    this.highlights = 0,
    this.shadows = 0,
    this.gamma = 1,
    this.sCurve = 0,
    this.wbRed = 1,
    this.wbGreen = 1,
    this.wbBlue = 1,
    this.lut,
  });

  /// Exposure in stops (-2..2).
  final double exposure;

  /// Contrast -1..1.
  final double contrast;

  /// Saturation -1..1.
  final double saturation;

  /// Temperature -1 (cool) .. 1 (warm).
  final double temperature;

  /// Tint -1 (green) .. 1 (magenta).
  final double tint;

  /// Highlights -1..1.
  final double highlights;

  /// Shadows -1..1.
  final double shadows;

  /// Gamma 0.5..2.
  final double gamma;

  /// S-curve strength 0..1.
  final double sCurve;

  /// Explicit white balance gains (1 = no change).
  final double wbRed;
  final double wbGreen;
  final double wbBlue;

  /// Optional 3D LUT applied after the 1D grade.
  final Lut3D? lut;

  ColorGrade copyWith({
    double? exposure,
    double? contrast,
    double? saturation,
    double? temperature,
    double? tint,
    double? highlights,
    double? shadows,
    double? gamma,
    double? sCurve,
    double? wbRed,
    double? wbGreen,
    double? wbBlue,
    Lut3D? lut,
  }) =>
      ColorGrade(
        exposure: exposure ?? this.exposure,
        contrast: contrast ?? this.contrast,
        saturation: saturation ?? this.saturation,
        temperature: temperature ?? this.temperature,
        tint: tint ?? this.tint,
        highlights: highlights ?? this.highlights,
        shadows: shadows ?? this.shadows,
        gamma: gamma ?? this.gamma,
        sCurve: sCurve ?? this.sCurve,
        wbRed: wbRed ?? this.wbRed,
        wbGreen: wbGreen ?? this.wbGreen,
        wbBlue: wbBlue ?? this.wbBlue,
        lut: lut ?? this.lut,
      );

  Map<String, dynamic> toJson() => {
        'exposure': exposure,
        'contrast': contrast,
        'saturation': saturation,
        'temperature': temperature,
        'tint': tint,
        'highlights': highlights,
        'shadows': shadows,
        'gamma': gamma,
        'sCurve': sCurve,
        'wbRed': wbRed,
        'wbGreen': wbGreen,
        'wbBlue': wbBlue,
      };

  bool get isNeutral =>
      exposure == 0 &&
      contrast == 0 &&
      saturation == 0 &&
      temperature == 0 &&
      tint == 0 &&
      highlights == 0 &&
      shadows == 0 &&
      gamma == 1 &&
      sCurve == 0 &&
      wbRed == 1 &&
      wbGreen == 1 &&
      wbBlue == 1 &&
      lut == null;
}

/// Builds the 1D lookup tables (red, green, blue; 256 entries each) for the
/// per-channel part of a grade. Saturation and 3D LUT are applied per pixel.
Uint8List colorGradeTable(ColorGrade g) {
  final table = Uint8List(768);
  final mul = math.pow(2, g.exposure).toDouble();
  final gains = <double>[
    (1 + 0.25 * g.temperature) * g.wbRed,
    (1 - 0.25 * g.tint) * g.wbGreen,
    (1 - 0.25 * g.temperature) * g.wbBlue,
  ];
  for (var c = 0; c < 3; c++) {
    for (var v = 0; v < 256; v++) {
      var x = v / 255 * mul * gains[c];
      if (g.shadows != 0) {
        final xc = _clamp01(x);
        x += g.shadows * 0.35 * (1 - xc) * (1 - xc);
      }
      if (g.highlights != 0) {
        final xc = _clamp01(x);
        x += g.highlights * 0.35 * xc * xc;
      }
      if (g.contrast != 0) {
        x = (x - 0.5) * (1 + g.contrast) + 0.5;
      }
      if (g.gamma != 1) {
        x = math.pow(_clamp01(x), 1 / g.gamma).toDouble();
      }
      if (g.sCurve != 0) {
        final s = x * x * (3 - 2 * x);
        x = x + (s - x) * g.sCurve;
      }
      table[c * 256 + v] = _byte(_clamp01(x) * 255);
    }
  }
  return table;
}

/// Applies [grade] to one RGB24 frame in place.
void applyColorGrade(
  Uint8List frame,
  int width,
  int height,
  ColorGrade grade, {
  Uint8List? table,
}) {
  final t = table ?? colorGradeTable(grade);
  final lut = grade.lut;
  final sat = grade.saturation;
  final n = width * height * 3;
  for (var i = 0; i < n; i += 3) {
    var r = t[frame[i]];
    var g = t[256 + frame[i + 1]];
    var b = t[512 + frame[i + 2]];
    if (lut != null) {
      final out = lut.sample(r, g, b);
      r = out.$1;
      g = out.$2;
      b = out.$3;
    }
    if (sat != 0) {
      final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      final k = 1 + sat;
      r = _byte(luma + (r - luma) * k);
      g = _byte(luma + (g - luma) * k);
      b = _byte(luma + (b - luma) * k);
    }
    frame[i] = r;
    frame[i + 1] = g;
    frame[i + 2] = b;
  }
}

/// Per-channel statistics of one RGB24 frame.
class ColorStats {
  ColorStats({
    required this.meanR,
    required this.meanG,
    required this.meanB,
    required this.stdR,
    required this.stdG,
    required this.stdB,
    required this.histR,
    required this.histG,
    required this.histB,
  });

  final double meanR;
  final double meanG;
  final double meanB;
  final double stdR;
  final double stdG;
  final double stdB;
  final List<int> histR;
  final List<int> histG;
  final List<int> histB;

  double get lumaMean => 0.2126 * meanR + 0.7152 * meanG + 0.0722 * meanB;
}

ColorStats computeColorStats(Uint8List frame, int width, int height) {
  final count = width * height;
  final hr = List<int>.filled(256, 0);
  final hg = List<int>.filled(256, 0);
  final hb = List<int>.filled(256, 0);
  var sr = 0.0, sg = 0.0, sb = 0.0;
  var qr = 0.0, qg = 0.0, qb = 0.0;
  for (var i = 0; i < count * 3; i += 3) {
    final r = frame[i];
    final g = frame[i + 1];
    final b = frame[i + 2];
    hr[r]++;
    hg[g]++;
    hb[b]++;
    sr += r;
    sg += g;
    sb += b;
    qr += r * r;
    qg += g * g;
    qb += b * b;
  }
  double stdOf(double sum, double sumSq) {
    final mean = sum / count;
    final v = sumSq / count - mean * mean;
    return v <= 0 ? 0 : math.sqrt(v);
  }

  return ColorStats(
    meanR: sr / count,
    meanG: sg / count,
    meanB: sb / count,
    stdR: stdOf(sr, qr),
    stdG: stdOf(sg, qg),
    stdB: stdOf(sb, qb),
    histR: hr,
    histG: hg,
    histB: hb,
  );
}

/// A colour-match model built from source and reference statistics.
class ColorMatchModel {
  ColorMatchModel({
    required this.histogram,
    required this.source,
    required this.reference,
    required this.tables,
  });

  final bool histogram;
  final ColorStats source;
  final ColorStats reference;

  /// Three 256-entry maps when [histogram] is true; empty otherwise (then
  /// per-channel gain/offset from mean and standard deviation is used).
  final List<Uint8List> tables;

  factory ColorMatchModel.fromStats(
    ColorStats source,
    ColorStats reference, {
    bool histogram = false,
  }) {
    if (!histogram) {
      return ColorMatchModel(
        histogram: false,
        source: source,
        reference: reference,
        tables: const [],
      );
    }
    List<int> cdf(List<int> hist) {
      final out = List<int>.filled(256, 0);
      var acc = 0;
      for (var i = 0; i < 256; i++) {
        acc += hist[i];
        out[i] = acc;
      }
      return out;
    }

    Uint8List mapOf(List<int> srcHist, List<int> refHist) {
      final sc = cdf(srcHist);
      final rc = cdf(refHist);
      final totalS = sc[255];
      final totalR = rc[255];
      final map = Uint8List(256);
      var j = 0;
      for (var i = 0; i < 256; i++) {
        final target = totalS == 0 ? 0.0 : sc[i] / totalS;
        while (j < 255 && totalR != 0 && rc[j] / totalR < target) {
          j++;
        }
        map[i] = j;
      }
      return map;
    }

    return ColorMatchModel(
      histogram: true,
      source: source,
      reference: reference,
      tables: [
        mapOf(source.histR, reference.histR),
        mapOf(source.histG, reference.histG),
        mapOf(source.histB, reference.histB),
      ],
    );
  }

  void apply(Uint8List frame, int width, int height) {
    final n = width * height * 3;
    if (histogram) {
      final tr = tables[0];
      final tg = tables[1];
      final tb = tables[2];
      for (var i = 0; i < n; i += 3) {
        frame[i] = tr[frame[i]];
        frame[i + 1] = tg[frame[i + 1]];
        frame[i + 2] = tb[frame[i + 2]];
      }
      return;
    }
    double gain(double srcMean, double srcStd, double refMean, double refStd) =>
        srcStd <= 1e-6 ? 1 : refStd / srcStd;
    final gr = gain(source.meanR, source.stdR, reference.meanR, reference.stdR);
    final gg = gain(source.meanG, source.stdG, reference.meanG, reference.stdG);
    final gb = gain(source.meanB, source.stdB, reference.meanB, reference.stdB);
    for (var i = 0; i < n; i += 3) {
      frame[i] = _byte((frame[i] - source.meanR) * gr + reference.meanR);
      frame[i + 1] = _byte((frame[i + 1] - source.meanG) * gg + reference.meanG);
      frame[i + 2] = _byte((frame[i + 2] - source.meanB) * gb + reference.meanB);
    }
  }
}

/// Builds a colour-match model from the source video frame at [sourceMs] and
/// the reference still/video frame at [referenceMs].
Future<ColorMatchModel> computeColorMatch({
  required String sourcePath,
  required String referencePath,
  required String ffmpegPath,
  int sourceMs = 0,
  int referenceMs = 0,
  bool histogram = false,
}) async {
  final sp = await probeQualityMedia(sourcePath, ffmpegPath);
  final rp = await probeQualityMedia(referencePath, ffmpegPath);
  final sf = await decodeQualityFrame(sourcePath, ffmpegPath, sourceMs, sp.width, sp.height);
  final rf = await decodeQualityFrame(referencePath, ffmpegPath, referenceMs, rp.width, rp.height);
  return ColorMatchModel.fromStats(
    computeColorStats(sf, sp.width, sp.height),
    computeColorStats(rf, rp.width, rp.height),
    histogram: histogram,
  );
}

/// Runs [process] on every RGB24 frame and writes a new H.264 file with the
/// source audio. Cancel kills both children and deletes the partial output.
Future<bool> _processFrames({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  required void Function(Uint8List frame, int width, int height, int timeMs) process,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final probe = await probeQualityMedia(inputPath, ffmpegPath);
  final w = probe.width;
  final h = probe.height;
  final frameSize = w * h * 3;
  final outFile = File(outputPath);
  if (await outFile.exists()) await outFile.delete();
  await outFile.parent.create(recursive: true);
  final decoder = await Process.start(ffmpegPath, [
    '-v',
    'error',
    '-i',
    inputPath,
    '-f',
    'rawvideo',
    '-pix_fmt',
    'rgb24',
    '-',
  ]);
  final encoder = await Process.start(ffmpegPath, [
    '-y',
    '-v',
    'error',
    '-f',
    'rawvideo',
    '-pix_fmt',
    'rgb24',
    '-s',
    '${w}x$h',
    '-r',
    probe.fps.toStringAsFixed(3),
    '-i',
    '-',
    '-i',
    inputPath,
    '-map',
    '0:v:0',
    '-map',
    '1:a?',
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-crf',
    '12',
    '-pix_fmt',
    'yuv420p',
    '-c:a',
    'aac',
    '-b:a',
    '96k',
    '-shortest',
    outputPath,
  ]);
  final encErr = StringBuffer();
  final decErr = StringBuffer();
  unawaited(encoder.stderr.transform(utf8.decoder).listen(encErr.write).asFuture<void>());
  unawaited(decoder.stderr.transform(utf8.decoder).listen(decErr.write).asFuture<void>());
  final totalFrames = math.max(1, (probe.durationMs * probe.fps / 1000).round());
  final buffer = BytesBuilder(copy: false);
  var frames = 0;
  var cancelled = false;
  try {
    await for (final chunk in decoder.stdout) {
      buffer.add(chunk);
      if (buffer.length < frameSize) continue;
      final bytes = buffer.takeBytes();
      var off = 0;
      while (bytes.length - off >= frameSize) {
        final frame = Uint8List.fromList(bytes.sublist(off, off + frameSize));
        off += frameSize;
        final timeMs = (frames * 1000 / probe.fps).round();
        process(frame, w, h, timeMs);
        encoder.stdin.add(frame);
        await encoder.stdin.flush();
        frames++;
        onProgress?.call((frames / totalFrames).clamp(0.0, 1.0));
        if (isCancelled?.call() ?? false) {
          cancelled = true;
          break;
        }
      }
      if (off < bytes.length) buffer.add(bytes.sublist(off));
      if (cancelled) break;
    }
  } finally {
    try {
      await encoder.stdin.close();
    } catch (_) {}
    if (cancelled) {
      decoder.kill();
      encoder.kill();
      await decoder.exitCode;
      await encoder.exitCode;
      try {
        if (await outFile.exists()) await outFile.delete();
      } catch (_) {}
    } else {
      final decCode = await decoder.exitCode;
      final encCode = await encoder.exitCode;
      if (decCode != 0) throw StateError('decode failed: ${decErr.toString().trim()}');
      if (encCode != 0) throw StateError('encode failed: ${encErr.toString().trim()}');
    }
  }
  if (cancelled) return false;
  if (!await outFile.exists() || await outFile.length() == 0) {
    throw StateError('export produced no usable file: $outputPath');
  }
  onProgress?.call(1.0);
  return true;
}

/// Exports the video with [grade] applied to every frame in Dart.
Future<bool> exportColorGraded({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  required ColorGrade grade,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) {
  final table = colorGradeTable(grade);
  return _processFrames(
    inputPath: inputPath,
    outputPath: outputPath,
    ffmpegPath: ffmpegPath,
    onProgress: onProgress,
    isCancelled: isCancelled,
    process: (frame, w, h, _) => applyColorGrade(frame, w, h, grade, table: table),
  );
}

/// Exports the video with [model] (colour match) applied to every frame.
Future<bool> exportColorMatched({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  required ColorMatchModel model,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) {
  return _processFrames(
    inputPath: inputPath,
    outputPath: outputPath,
    ffmpegPath: ffmpegPath,
    onProgress: onProgress,
    isCancelled: isCancelled,
    process: (frame, w, h, _) => model.apply(frame, w, h),
  );
}
