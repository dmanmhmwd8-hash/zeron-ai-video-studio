import 'dart:typed_data';

import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';

/// Sample rate used for beat analysis (mono 16-bit PCM).
const int kBeatSampleRate = 11025;

/// FFmpeg arguments that decode the first audio stream to mono 16-bit PCM for
/// onset detection.
List<String> beatPcmArgs({required String inputPath, required String outputPath, int sampleRate = kBeatSampleRate}) => [
  '-y',
  '-hide_banner',
  '-nostdin',
  '-loglevel',
  'error',
  '-i',
  inputPath,
  '-vn',
  '-ac',
  '1',
  '-ar',
  '$sampleRate',
  '-f',
  's16le',
  '-c:a',
  'pcm_s16le',
  outputPath,
];

/// Finds beats / onsets in mono signed 16-bit PCM.
///
/// Energy is measured per 20 ms frame. The onset function is the positive
/// energy jump between frames. Frames above `mean + thresholdFactor * std`
/// that are local maxima, at least [minIntervalMs] apart, become markers.
List<BeatMarker> detectBeatsFromPcm16(
  Uint8List bytes, {
  int sampleRate = kBeatSampleRate,
  int frameMs = 20,
  int minIntervalMs = 250,
  double thresholdFactor = 1.2,
  int maxMarkers = 64,
}) {
  if (bytes.length < 4) return const [];
  final view = ByteData.sublistView(bytes);
  final sampleCount = bytes.length ~/ 2;
  final frameSamples = sampleRate * frameMs ~/ 1000;
  if (frameSamples <= 0) return const [];
  final frames = sampleCount ~/ frameSamples;
  if (frames < 3) return const [];

  final energy = List<double>.filled(frames, 0);
  for (var f = 0; f < frames; f++) {
    var sum = 0.0;
    final start = f * frameSamples;
    for (var i = 0; i < frameSamples; i++) {
      final s = view.getInt16((start + i) * 2, Endian.little) / 32768.0;
      sum += s * s;
    }
    energy[f] = (sum / frameSamples) <= 0 ? 0 : _sqrt(sum / frameSamples);
  }
  // Onset strength: positive energy change from the previous frame.
  final onset = List<double>.filled(frames, 0);
  for (var f = 1; f < frames; f++) {
    final d = energy[f] - energy[f - 1];
    onset[f] = d > 0 ? d : 0;
  }
  var mean = 0.0;
  for (final o in onset) {
    mean += o;
  }
  mean /= frames;
  var variance = 0.0;
  for (final o in onset) {
    final d = o - mean;
    variance += d * d;
  }
  variance /= frames;
  final std = _sqrt(variance);
  final threshold = mean + thresholdFactor * std;
  if (threshold <= 0) return const [];

  final markers = <BeatMarker>[];
  var lastMs = -minIntervalMs;
  final frameMsActual = frameMs;
  for (var f = 2; f < frames - 2; f++) {
    final value = onset[f];
    if (value < threshold) continue;
    if (value < onset[f - 1] || value < onset[f + 1] || value < onset[f - 2] || value < onset[f + 2]) continue;
    final timeMs = (f * frameSamples * 1000 / sampleRate).round();
    if (timeMs - lastMs < minIntervalMs) continue;
    markers.add(BeatMarker(timeMs: timeMs, strength: mean > 0 ? value / mean : 1));
    lastMs = timeMs;
    if (markers.length >= maxMarkers) break;
  }
  // Keep the used variable referenced (frameMs is the nominal frame length).
  assert(frameMsActual > 0);
  return markers;
}

double _sqrt(double value) {
  if (value <= 0) return 0;
  // Newton iteration; avoids importing dart:math only for sqrt in tests.
  var x = value;
  var guess = value > 1 ? value : 1.0;
  for (var i = 0; i < 24; i++) {
    guess = 0.5 * (guess + x / guess);
  }
  return guess;
}

/// Variance of the Laplacian of a 64x36 gray frame: a sharpness score.
double laplacianVariance(Uint8List gray, int width, int height) {
  if (width < 3 || height < 3 || gray.length < width * height) return 0;
  final values = <double>[];
  var sum = 0.0;
  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      final c = gray[y * width + x].toDouble();
      final lap = 4 * c - gray[(y - 1) * width + x] - gray[(y + 1) * width + x] - gray[y * width + x - 1] - gray[y * width + x + 1];
      values.add(lap);
      sum += lap;
    }
  }
  if (values.isEmpty) return 0;
  final mean = sum / values.length;
  var variance = 0.0;
  for (final v in values) {
    final d = v - mean;
    variance += d * d;
  }
  return variance / values.length;
}

/// Mean brightness of a gray frame (0..255).
double meanBrightness(Uint8List gray) {
  if (gray.isEmpty) return 0;
  var sum = 0;
  for (final v in gray) {
    sum += v;
  }
  return sum / gray.length;
}
