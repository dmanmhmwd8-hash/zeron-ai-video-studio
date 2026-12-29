import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Result of computing waveform peaks from a raw PCM file.
class WaveformPeakResult {
  const WaveformPeakResult({
    required this.peaks,
    required this.totalSamples,
    required this.sampleRate,
  });

  /// Peak amplitude per bucket, each value between 0 and 1.
  final List<double> peaks;

  /// Number of mono samples found in the PCM file.
  final int totalSamples;
  final int sampleRate;

  /// Duration derived from the PCM byte count, not from a container header.
  int get durationMs => sampleRate <= 0 ? 0 : (totalSamples * 1000 / sampleRate).round();
}

/// Streams a mono signed 16-bit little-endian PCM file in small chunks and
/// reduces it to [buckets] peak values between 0 and 1.
///
/// Only one chunk (64 KiB) is held in memory at a time, never the whole PCM
/// buffer. Runs in a background isolate through [computeWaveformPeaksInIsolate].
WaveformPeakResult computeWaveformPeaksFromPcmFile(
  String pcmPath, {
  required int buckets,
  required int sampleRate,
}) {
  if (buckets < 1) {
    throw ArgumentError.value(buckets, 'buckets', 'Must be at least 1');
  }
  final file = File(pcmPath);
  final length = file.lengthSync();
  final totalSamples = length ~/ 2;
  final peaks = Float32List(buckets);
  if (totalSamples == 0) {
    return WaveformPeakResult(peaks: peaks, totalSamples: 0, sampleRate: sampleRate);
  }

  const chunkBytes = 64 * 1024;
  final raf = file.openSync();
  try {
    var sampleIndex = 0;
    var currentBucket = 0;
    var currentPeak = 0;
    int? carryByte;

    while (true) {
      final chunk = raf.readSync(chunkBytes);
      if (chunk.isEmpty) break;
      var offset = 0;
      if (carryByte != null) {
        final sample = (carryByte | (chunk[0] << 8)).toSigned(16);
        carryByte = null;
        offset = 1;
        final abs = sample.abs();
        if (abs > currentPeak) currentPeak = abs;
        sampleIndex++;
        final nextBucket = (sampleIndex * buckets) ~/ totalSamples;
        if (nextBucket != currentBucket) {
          peaks[currentBucket] = currentPeak / 32768.0;
          currentBucket = nextBucket;
          currentPeak = 0;
        }
      }
      final usableEnd = chunk.length - ((chunk.length - offset) % 2);
      final view = ByteData.sublistView(chunk, offset, usableEnd);
      final sampleCount = view.lengthInBytes ~/ 2;
      for (var i = 0; i < sampleCount; i++) {
        final sample = view.getInt16(i * 2, Endian.little);
        final abs = sample.abs();
        if (abs > currentPeak) currentPeak = abs;
        sampleIndex++;
        final nextBucket = (sampleIndex * buckets) ~/ totalSamples;
        if (nextBucket != currentBucket && currentBucket < buckets - 1) {
          peaks[currentBucket] = currentPeak / 32768.0;
          currentBucket = nextBucket.clamp(0, buckets - 1);
          currentPeak = 0;
        }
      }
      if (usableEnd < chunk.length) {
        carryByte = chunk[chunk.length - 1];
      }
      if (sampleIndex >= totalSamples) break;
    }
    if (currentBucket < buckets && currentPeak > 0) {
      final value = currentPeak / 32768.0;
      if (value > peaks[currentBucket]) peaks[currentBucket] = value;
    }
  } finally {
    raf.closeSync();
  }

  // Clamp guard: the accumulator above yields values in 0..1 (32768/32768=1).
  for (var i = 0; i < peaks.length; i++) {
    if (peaks[i] > 1.0) peaks[i] = 1.0;
  }
  return WaveformPeakResult(peaks: peaks, totalSamples: totalSamples, sampleRate: sampleRate);
}

/// Runs [computeWaveformPeaksFromPcmFile] in a separate isolate so the UI
/// isolate never touches the PCM data.
Future<WaveformPeakResult> computeWaveformPeaksInIsolate(
  String pcmPath, {
  required int buckets,
  required int sampleRate,
}) {
  return Isolate.run(
    () => computeWaveformPeaksFromPcmFile(pcmPath, buckets: buckets, sampleRate: sampleRate),
  );
}
