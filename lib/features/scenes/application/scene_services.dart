import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// A detected scene change point.
class SceneCut {
  const SceneCut({required this.timeMs, required this.score});

  final int timeMs;
  final double score;
}

/// A scene range with its best shot.
class SceneRange {
  const SceneRange({
    required this.index,
    required this.startMs,
    required this.endMs,
    required this.score,
    required this.bestShotMs,
  });

  final int index;
  final int startMs;
  final int endMs;
  final double score;
  final int bestShotMs;

  int get durationMs => endMs - startMs;
}

/// Measured signals for one candidate shot.
class ShotMetrics {
  const ShotMetrics({
    required this.timeMs,
    required this.sharpness,
    required this.exposure,
    required this.motion,
    required this.audioLevel,
    this.facePresence = 0.0,
  });

  final int timeMs;
  final double sharpness;
  final double exposure;
  final double motion;
  final double audioLevel;
  final double facePresence;

  /// Higher is better. All inputs are expected in 0..1.
  double get score =>
      0.35 * sharpness +
      0.15 * exposure +
      0.20 * motion +
      0.15 * audioLevel +
      0.15 * facePresence;
}

/// A ranked shot candidate.
class RankedShot {
  const RankedShot({required this.metrics, required this.rank});

  final ShotMetrics metrics;
  final int rank;
}

/// A generated vertical short.
class ShortReel {
  const ShortReel({
    required this.path,
    required this.startMs,
    required this.durationMs,
    required this.score,
    required this.reason,
    required this.subjectX,
  });

  final String path;
  final int startMs;
  final int durationMs;
  final double score;
  final String reason;
  final double subjectX;
}

Future<int> _probeDurationMs(String filePath, String ffmpegBin) async {
  final result = await Process.run(ffmpegBin, [
    '-hide_banner',
    '-i',
    filePath,
  ]);
  final text = '${result.stderr}\n${result.stdout}';
  final match = RegExp(r'Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)').firstMatch(text);
  if (match == null) return 0;
  final h = int.parse(match.group(1)!);
  final m = int.parse(match.group(2)!);
  final s = double.parse(match.group(3)!);
  return ((h * 3600 + m * 60 + s) * 1000).round();
}

Future<(int, int)> _probeDimensions(String filePath, String ffmpegPath) async {
  final result = await Process.run(ffmpegPath, [
    '-hide_banner',
    '-i',
    filePath,
  ]);
  final text = '${result.stderr}\n${result.stdout}';
  final match = RegExp(r'(\d{2,5})x(\d{2,5})').firstMatch(text);
  if (match == null) return (1920, 1080);
  return (int.parse(match.group(1)!), int.parse(match.group(2)!));
}

Future<List<SceneCut>> detectSceneCuts(
  String filePath, {
  required String ffmpegPath,
  double threshold = 10.0,
  int minGapMs = 300,
}) async {
  final result = await Process.run(ffmpegPath, [
    '-hide_banner',
    '-i',
    filePath,
    '-vf',
    'scdet=threshold=$threshold',
    '-f',
    'null',
    '-',
  ], stdoutEncoding: utf8, stderrEncoding: utf8);
  final text = '${result.stderr}\n${result.stdout}';
  final regex = RegExp(r'lavfi\.scd\.score:\s*([\d.]+),\s*lavfi\.scd\.time:\s*([\d.]+)');
  final cuts = <SceneCut>[];
  for (final match in regex.allMatches(text)) {
    final score = double.tryParse(match.group(1)!) ?? 0;
    final seconds = double.tryParse(match.group(2)!) ?? 0;
    final timeMs = (seconds * 1000).round();
    if (cuts.isNotEmpty && timeMs - cuts.last.timeMs < minGapMs) {
      continue;
    }
    cuts.add(SceneCut(timeMs: timeMs, score: score));
  }
  return cuts;
}

Future<List<SceneRange>> detectScenes(
  String filePath, {
  required String ffmpegPath,
  double threshold = 10.0,
  int minGapMs = 300,
}) async {
  final durationMs = await _probeDurationMs(filePath, ffmpegPath);
  final cuts = await detectSceneCuts(
    filePath,
    ffmpegPath: ffmpegPath,
    threshold: threshold,
    minGapMs: minGapMs,
  );
  final boundaries = <int>[0];
  for (final cut in cuts) {
    if (cut.timeMs > 0 && cut.timeMs < durationMs) {
      boundaries.add(cut.timeMs);
    }
  }
  boundaries.sort();
  final unique = <int>[];
  for (final b in boundaries) {
    if (unique.isEmpty || b - unique.last >= minGapMs) {
      unique.add(b);
    }
  }
  if (unique.isEmpty || unique.first != 0) {
    unique.insert(0, 0);
  }
  final scenes = <SceneRange>[];
  for (var i = 0; i < unique.length; i++) {
    final start = unique[i];
    final end = i + 1 < unique.length ? unique[i + 1] : durationMs;
    if (end - start < 100) continue;
    final cut = cuts.firstWhere(
      (c) => c.timeMs == start,
      orElse: () => SceneCut(timeMs: start, score: 0.0),
    );
    scenes.add(SceneRange(
      index: i,
      startMs: start,
      endMs: end > start ? end : start + 100,
      score: cut.score,
      bestShotMs: start + ((end - start) ~/ 2),
    ));
  }
  if (scenes.isEmpty && durationMs > 0) {
    scenes.add(SceneRange(index: 0, startMs: 0, endMs: durationMs, score: 0, bestShotMs: durationMs ~/ 2));
  }
  return scenes;
}

List<RankedShot> rankShots(List<ShotMetrics> shots) {
  final sorted = [...shots]..sort((a, b) {
      final scoreCompare = b.score.compareTo(a.score);
      if (scoreCompare != 0) return scoreCompare;
      return a.timeMs.compareTo(b.timeMs);
    });
  return [
    for (var i = 0; i < sorted.length; i++) RankedShot(metrics: sorted[i], rank: i + 1),
  ];
}

/// Measure sharpness and exposure for one JPEG frame.
ShotMetrics analyzeFrame({
  required int timeMs,
  required Uint8List jpegBytes,
  double motion = 0.0,
  double audioLevel = 0.0,
  double facePresence = 0.0,
}) {
  final decoded = img.decodeImage(jpegBytes);
  if (decoded == null) {
    return ShotMetrics(
      timeMs: timeMs,
      sharpness: 0,
      exposure: 0,
      motion: motion,
      audioLevel: audioLevel,
      facePresence: facePresence,
    );
  }
  var sum = 0.0;
  var count = 0;
  final width = decoded.width;
  final height = decoded.height;
  final luminance = List<double>.filled(width * height, 0);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final pixel = decoded.getPixel(x, y);
      final l = 0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b;
      luminance[y * width + x] = l;
      sum += l;
      count++;
    }
  }
  final mean = count == 0 ? 0.0 : sum / count;
  var lapSum = 0.0;
  var lapCount = 0;
  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      final center = luminance[y * width + x];
      final lap = luminance[(y - 1) * width + x] +
          luminance[(y + 1) * width + x] +
          luminance[y * width + (x - 1)] +
          luminance[y * width + (x + 1)] -
          4 * center;
      lapSum += lap * lap;
      lapCount++;
    }
  }
  final lapVariance = lapCount == 0 ? 0.0 : lapSum / lapCount;
  final sharpness = (lapVariance / 10000.0).clamp(0.0, 1.0);
  final exposure = 1.0 - ((mean - 127.5).abs() / 127.5).clamp(0.0, 1.0);
  return ShotMetrics(
    timeMs: timeMs,
    sharpness: sharpness,
    exposure: exposure,
    motion: motion.clamp(0.0, 1.0),
    audioLevel: audioLevel.clamp(0.0, 1.0),
    facePresence: facePresence.clamp(0.0, 1.0),
  );
}

Future<Uint8List> _extractJpegFrame(
  String filePath,
  String ffmpegPath,
  int timeMs,
  int width,
  int height,
) async {
  final temp = await File('${Directory.systemTemp.path}/zeron_frame_${DateTime.now().microsecondsSinceEpoch}.jpg').create();
  final args = [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-ss',
    (timeMs / 1000).toStringAsFixed(3),
    '-i',
    filePath,
    '-vframes',
    '1',
    '-q:v',
    '2',
    '-vf',
    'scale=$width:$height:force_original_aspect_ratio=decrease',
    temp.path,
  ];
  final result = await Process.run(ffmpegPath, args);
  if (result.exitCode != 0 || !await temp.exists()) {
    try {
      await temp.delete();
    } catch (_) {}
    throw StateError('frame extraction failed: ${result.stderr}');
  }
  final bytes = await temp.readAsBytes();
  try {
    await temp.delete();
  } catch (_) {}
  return bytes;
}

Future<double> _audioLevel(
  String filePath,
  String ffmpegPath,
  int startMs,
  int durationMs,
) async {
  final result = await Process.run(ffmpegPath, [
    '-hide_banner',
    '-ss',
    (startMs / 1000).toStringAsFixed(3),
    '-t',
    (durationMs / 1000).toStringAsFixed(3),
    '-i',
    filePath,
    '-af',
    'astats=metadata=1:reset=1',
    '-f',
    'null',
    '-',
  ], stdoutEncoding: utf8, stderrEncoding: utf8);
  final text = '${result.stderr}\n${result.stdout}';
  final match = RegExp(r'RMS level dB:\s*(-?[\d.]+)').firstMatch(text);
  if (match == null) return 0.0;
  final db = double.tryParse(match.group(1)!) ?? -60.0;
  return ((db + 60.0) / 60.0).clamp(0.0, 1.0);
}

Future<List<double>> trackSubjectX(
  String filePath, {
  required String ffmpegPath,
  int sampleFps = 4,
  int width = 160,
  int height = 120,
}) async {
  final tempRaw = File('${Directory.systemTemp.path}/zeron_track_${DateTime.now().microsecondsSinceEpoch}.raw');
  final result = await Process.run(ffmpegPath, [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-i',
    filePath,
    '-vf',
    'fps=$sampleFps,scale=$width:$height,format=gray',
    '-f',
    'rawvideo',
    '-pix_fmt',
    'gray',
    tempRaw.path,
  ]);
  if (result.exitCode != 0 || !await tempRaw.exists()) {
    try {
      await tempRaw.delete();
    } catch (_) {}
    return const [];
  }
  final bytes = await tempRaw.readAsBytes();
  try {
    await tempRaw.delete();
  } catch (_) {}
  final frameSize = width * height;
  final frameCount = bytes.length ~/ frameSize;
  if (frameCount == 0) return const [];
  final positions = <double>[];
  Uint8List? previous;
  for (var i = 0; i < frameCount; i++) {
    final frame = bytes.sublist(i * frameSize, (i + 1) * frameSize);
    if (previous == null) {
      positions.add(0.5);
    } else {
      var weightedX = 0.0;
      var total = 0.0;
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final idx = y * width + x;
          final diff = (frame[idx] - previous[idx]).abs().toDouble();
          weightedX += diff * x;
          total += diff;
        }
      }
      final x = total <= 0 ? 0.5 : (weightedX / total) / width;
      final smoothed = positions.isEmpty ? x : (positions.last * 0.6 + x * 0.4);
      positions.add(smoothed.clamp(0.0, 1.0));
    }
    previous = Uint8List.fromList(frame);
  }
  return positions;
}

String _videoEncoder(String ffmpegPath) {
  final result = Process.runSync(ffmpegPath, ['-hide_banner', '-encoders']);
  final text = '${result.stdout}\n${result.stderr}';
  if (text.contains('h264_nvenc')) return 'h264_nvenc';
  return 'libx264';
}

Future<List<ShortReel>> exportShorts({
  required String inputPath,
  required String outputDir,
  required String ffmpegPath,
  List<SceneRange>? scenes,
  int count = 3,
  int verticalWidth = 1080,
  int verticalHeight = 1920,
  int shortDurationMs = 15000,
  String? subtitlePath,
}) async {
  await Directory(outputDir).create(recursive: true);
  final allScenes = scenes ?? await detectScenes(inputPath, ffmpegPath: ffmpegPath);
  final rankedScenes = [...allScenes]..sort((a, b) {
      final score = b.score.compareTo(a.score);
      if (score != 0) return score;
      return a.startMs.compareTo(b.startMs);
    });
  final selected = rankedScenes.take(count).toList();
  if (selected.isEmpty) {
    final duration = await _probeDurationMs(inputPath, ffmpegPath);
    selected.add(SceneRange(index: 0, startMs: 0, endMs: duration, score: 0, bestShotMs: duration ~/ 2));
  }
  final encoder = _videoEncoder(ffmpegPath);
  final tracking = await trackSubjectX(inputPath, ffmpegPath: ffmpegPath);
  final durationMs = await _probeDurationMs(inputPath, ffmpegPath);
  final sampleCount = tracking.isEmpty ? 1 : tracking.length;
  final msPerSample = durationMs <= 0 ? 1 : durationMs / sampleCount;

  final reels = <ShortReel>[];
  for (var i = 0; i < selected.length; i++) {
    final scene = selected[i];
    final length = math.min(shortDurationMs, scene.durationMs).clamp(500, shortDurationMs);
    final start = scene.startMs;
    final end = start + length;
    final positions = tracking.isEmpty
        ? const <double>[0.5]
        : [
            for (var t = start; t < end; t += 250)
              tracking[(t / msPerSample).floor().clamp(0, tracking.length - 1)],
          ];
    final avgX = positions.isEmpty
        ? 0.5
        : positions.reduce((a, b) => a + b) / positions.length;
    final (srcW, srcH) = await _probeDimensions(inputPath, ffmpegPath);
    final srcAspect = srcW / srcH;
    final targetAspect = verticalWidth / verticalHeight;
    int scaledWidth;
    int cropX;
    if (srcAspect >= targetAspect) {
      scaledWidth = (verticalHeight * srcAspect).round();
      cropX = ((avgX * scaledWidth) - verticalWidth / 2).round().clamp(0, scaledWidth - verticalWidth);
    } else {
      scaledWidth = verticalWidth;
      cropX = 0;
    }

    final outputPath = p.join(outputDir, 'short_${i + 1}.mp4');
    final filters = <String>[
      if (srcAspect >= targetAspect) 'scale=-2:$verticalHeight' else 'scale=$verticalWidth:-2',
      'crop=$verticalWidth:$verticalHeight:$cropX:0',
    ];
    if (subtitlePath != null && subtitlePath.isNotEmpty) {
      final escaped = subtitlePath.replaceAll('\\', '/').replaceAll(':', '\\:');
      filters.add("subtitles='$escaped'");
    }
    final args = <String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-ss',
      (start / 1000).toStringAsFixed(3),
      '-t',
      (length / 1000).toStringAsFixed(3),
      '-i',
      inputPath,
      '-vf',
      filters.join(','),
      '-r',
      '30',
      '-c:v',
      encoder,
      '-preset',
      encoder == 'h264_nvenc' ? 'p4' : 'veryfast',
      if (encoder == 'libx264') '-crf',
      if (encoder == 'libx264') '23',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-movflags',
      '+faststart',
      outputPath,
    ];
    final result = await Process.run(ffmpegPath, args, stdoutEncoding: utf8, stderrEncoding: utf8);
    if (result.exitCode != 0 || !File(outputPath).existsSync()) {
      throw StateError('short export failed: ${result.stderr}');
    }
    reels.add(ShortReel(
      path: outputPath,
      startMs: start,
      durationMs: length,
      score: scene.score,
      reason: 'scene ${scene.index + 1}, score ${scene.score.toStringAsFixed(2)}, best shot ${scene.bestShotMs} ms',
      subjectX: avgX,
    ));
  }
  return reels;
}
