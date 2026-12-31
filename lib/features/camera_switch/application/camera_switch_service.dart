import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

/// A time range spoken by one speaker.
class SpeakerSegment {
  const SpeakerSegment({
    required this.startMs,
    required this.endMs,
    required this.speakerId,
  });

  final int startMs;
  final int endMs;
  final int speakerId;

  int get durationMs => endMs - startMs;
}

/// One cut in the final switched timeline.
class CameraCut {
  const CameraCut({
    required this.startMs,
    required this.endMs,
    required this.cameraIndex,
    this.crossfadeMs = 0,
  });

  final int startMs;
  final int endMs;
  final int cameraIndex;
  final int crossfadeMs;

  int get durationMs => endMs - startMs;
}

/// Result of a camera switch run.
class CameraSwitchPlan {
  const CameraSwitchPlan({
    required this.segments,
    required this.cuts,
    required this.speakerToCamera,
    required this.minShotMs,
    required this.crossfadeMs,
  });

  final List<SpeakerSegment> segments;
  final List<CameraCut> cuts;
  final Map<int, int> speakerToCamera;
  final int minShotMs;
  final int crossfadeMs;
}

class CameraSwitchService {
  CameraSwitchService({this.sampleRate = 16000, this.windowMs = 250});

  final int sampleRate;
  final int windowMs;

  /// Detect speaker segments from an audio file using energy + spectral
  /// (zero-crossing rate and spectral centroid) features clustered with
  /// k-means. No trained model or commercial license is required.
  Future<List<SpeakerSegment>> detectSpeakers(
    String audioPath, {
    required String ffmpegPath,
    int speakerCount = 2,
    int minShotMs = 1000,
  }) async {
    final wavPath = await _extractPcm(audioPath, ffmpegPath);
    final samples = await _readPcm16(wavPath);
    try {
      await File(wavPath).delete();
    } catch (_) {}

    final windowSize = (sampleRate * windowMs / 1000).round();
    if (samples.length < windowSize) {
      return [SpeakerSegment(startMs: 0, endMs: (samples.length / sampleRate * 1000).round(), speakerId: 0)];
    }

    final features = <List<double>>[];
    final windowStarts = <int>[];
    for (var i = 0; i + windowSize <= samples.length; i += windowSize) {
      final window = samples.sublist(i, i + windowSize);
      features.add(_features(window));
      windowStarts.add(i);
    }
    if (features.isEmpty) {
      return [SpeakerSegment(startMs: 0, endMs: (samples.length / sampleRate * 1000).round(), speakerId: 0)];
    }

    final labels = _kMeans(features, speakerCount);
    // Collapse consecutive same-speaker windows into segments.
    final segments = <SpeakerSegment>[];
    var segStart = 0;
    var currentLabel = labels[0];
    for (var i = 1; i <= labels.length; i++) {
      if (i == labels.length || labels[i] != currentLabel) {
        final startMs = (windowStarts[segStart] / sampleRate * 1000).round();
        final endMs = (i < labels.length
                ? windowStarts[i]
                : samples.length) /
            sampleRate *
            1000;
        segments.add(SpeakerSegment(
          startMs: startMs,
          endMs: endMs.round(),
          speakerId: currentLabel,
        ));
        if (i < labels.length) {
          segStart = i;
          currentLabel = labels[i];
        }
      }
    }
    // Merge very short segments into the previous one.
    final merged = <SpeakerSegment>[];
    for (final seg in segments) {
      if (merged.isNotEmpty && seg.durationMs < minShotMs) {
        final prev = merged.last;
        merged[merged.length - 1] = SpeakerSegment(
          startMs: prev.startMs,
          endMs: seg.endMs,
          speakerId: prev.speakerId,
        );
      } else {
        merged.add(seg);
      }
    }
    return merged.isEmpty ? segments : merged;
  }

  List<double> _features(List<int> window) {
    // RMS energy.
    var sumSq = 0.0;
    for (final s in window) {
      sumSq += s * s;
    }
    final rms = math.sqrt(sumSq / window.length);
    // Zero-crossing rate.
    var zc = 0;
    for (var i = 1; i < window.length; i++) {
      if ((window[i] >= 0) != (window[i - 1] >= 0)) zc++;
    }
    final zcr = zc / window.length;
    // Spectral centroid via DFT (magnitude spectrum).
    final n = window.length;
    var weightedFreq = 0.0;
    var totalMag = 0.0;
    for (var k = 1; k < n ~/ 2; k++) {
      var re = 0.0;
      var im = 0.0;
      for (var t = 0; t < n; t++) {
        final angle = -2 * math.pi * k * t / n;
        re += window[t] * math.cos(angle);
        im += window[t] * math.sin(angle);
      }
      final mag = math.sqrt(re * re + im * im);
      final freq = k * sampleRate / n;
      weightedFreq += freq * mag;
      totalMag += mag;
    }
    final centroid = totalMag <= 0 ? 0.0 : weightedFreq / totalMag;
    // Normalize centroid to 0..1 range (cap at 4000 Hz).
    final normCentroid = (centroid / 4000.0).clamp(0.0, 1.0);
    final normRms = (rms / 32768.0).clamp(0.0, 1.0);
    return [normRms, zcr.clamp(0.0, 1.0), normCentroid];
  }

  List<int> _kMeans(List<List<double>> data, int k) {
    if (data.isEmpty) return const [];
    k = k.clamp(1, data.length);
    // Init centroids from first k distinct-ish points.
    final centroids = <List<double>>[];
    for (var i = 0; i < k; i++) {
      centroids.add(List<double>.from(data[(i * data.length ~/ k).clamp(0, data.length - 1)]));
    }
    final labels = List<int>.filled(data.length, 0);
    for (var iter = 0; iter < 20; iter++) {
      var changed = false;
      for (var i = 0; i < data.length; i++) {
        var best = 0;
        var bestDist = double.infinity;
        for (var c = 0; c < k; c++) {
          final d = _dist(data[i], centroids[c]);
          if (d < bestDist) {
            bestDist = d;
            best = c;
          }
        }
        if (labels[i] != best) {
          labels[i] = best;
          changed = true;
        }
      }
      // Update centroids.
      for (var c = 0; c < k; c++) {
        final members = [for (var i = 0; i < data.length; i++) if (labels[i] == c) data[i]];
        if (members.isEmpty) continue;
        for (var d = 0; d < data[0].length; d++) {
          centroids[c][d] = members.map((m) => m[d]).reduce((a, b) => a + b) / members.length;
        }
      }
      if (!changed) break;
    }
    return labels;
  }

  double _dist(List<double> a, List<double> b) {
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      final diff = a[i] - b[i];
      s += diff * diff;
    }
    return s;
  }

  /// Build a camera cut list from speaker segments.
  List<CameraCut> buildCutList(
    List<SpeakerSegment> segments, {
    required Map<int, int> speakerToCamera,
    int minShotMs = 1000,
    int crossfadeMs = 0,
  }) {
    if (segments.isEmpty) return const [];
    final cuts = <CameraCut>[];
    for (final seg in segments) {
      final cam = speakerToCamera[seg.speakerId] ?? 0;
      if (cuts.isNotEmpty && seg.durationMs < minShotMs) {
        // Merge into previous cut.
        final prev = cuts.last;
        cuts[cuts.length - 1] = CameraCut(
          startMs: prev.startMs,
          endMs: seg.endMs,
          cameraIndex: prev.cameraIndex,
          crossfadeMs: prev.crossfadeMs,
        );
      } else if (cuts.isNotEmpty && cuts.last.cameraIndex == cam && seg.startMs == cuts.last.endMs) {
        cuts[cuts.length - 1] = CameraCut(
          startMs: cuts.last.startMs,
          endMs: seg.endMs,
          cameraIndex: cam,
          crossfadeMs: cuts.last.crossfadeMs,
        );
      } else {
        cuts.add(CameraCut(
          startMs: seg.startMs,
          endMs: seg.endMs,
          cameraIndex: cam,
          crossfadeMs: crossfadeMs,
        ));
      }
    }
    // Enforce min shot length by merging short cuts into neighbor.
    final enforced = <CameraCut>[];
    for (final cut in cuts) {
      if (enforced.isNotEmpty && cut.durationMs < minShotMs) {
        final prev = enforced.last;
        enforced[enforced.length - 1] = CameraCut(
          startMs: prev.startMs,
          endMs: cut.endMs,
          cameraIndex: prev.cameraIndex,
          crossfadeMs: prev.crossfadeMs,
        );
      } else {
        enforced.add(cut);
      }
    }
    return enforced;
  }

  /// Export a switched cut timeline to a single video file.
  Future<bool> exportSwitched({
    required List<CameraCut> cuts,
    required List<String> cameraPaths,
    required String outputPath,
    required String ffmpegPath,
    int crossfadeMs = 0,
  }) async {
    if (cuts.isEmpty || cameraPaths.isEmpty) return false;
    final tempDir = Directory.systemTemp.createTempSync('camswitch_');
    try {
      // Extract each cut to a temp segment file.
      final segPaths = <String>[];
      for (var i = 0; i < cuts.length; i++) {
        final cut = cuts[i];
        final camIdx = cut.cameraIndex.clamp(0, cameraPaths.length - 1);
        final segPath = p.join(tempDir.path, 'seg_$i.mp4');
        final args = <String>[
          '-y', '-hide_banner', '-loglevel', 'error',
          '-ss', (cut.startMs / 1000).toStringAsFixed(3),
          '-t', (cut.durationMs / 1000).toStringAsFixed(3),
          '-i', cameraPaths[camIdx],
          '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '23',
          '-c:a', 'aac', '-b:a', '128k',
          '-pix_fmt', 'yuv420p',
          segPath,
        ];
        final r = await Process.run(ffmpegPath, args);
        if (r.exitCode != 0 || !File(segPath).existsSync()) {
          return false;
        }
        segPaths.add(segPath);
      }
      // Concatenate (hard cuts) via concat demuxer.
      final listFile = File(p.join(tempDir.path, 'list.txt'));
      final buf = StringBuffer();
      for (final sp in segPaths) {
        buf.writeln("file '${sp.replaceAll(String.fromCharCode(39), String.fromCharCode(39) + String.fromCharCode(39))}'");
      }
      await listFile.writeAsString(buf.toString());
      final concatArgs = <String>[
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'concat', '-safe', '0',
        '-i', listFile.path,
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '23',
        '-c:a', 'aac', '-b:a', '128k',
        '-movflags', '+faststart',
        outputPath,
      ];
      final cr = await Process.run(ffmpegPath, concatArgs);
      if (cr.exitCode != 0 || !File(outputPath).existsSync()) {
        return false;
      }
      return true;
    } finally {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  Future<String> _extractPcm(String audioPath, String ffmpegPath) async {
    final out = '${Directory.systemTemp.path}/camswitch_${DateTime.now().microsecondsSinceEpoch}.wav';
    await Process.run(ffmpegPath, [
      '-y', '-hide_banner', '-loglevel', 'error',
      '-i', audioPath,
      '-ac', '1', '-ar', '$sampleRate', '-f', 'wav',
      out,
    ]);
    return out;
  }

  Future<List<int>> _readPcm16(String wavPath) async {
    final file = File(wavPath);
    if (!await file.exists()) return const [];
    final bytes = await file.readAsBytes();
    // Find the 'data' subchunk to skip the (possibly variable) WAV header.
    var start = 44;
    for (var i = 0; i + 4 <= bytes.length - 8; i++) {
      if (bytes[i] == 0x64 && bytes[i + 1] == 0x61 && bytes[i + 2] == 0x74 && bytes[i + 3] == 0x61) {
        // 'data' followed by 4-byte size.
        start = i + 8;
        break;
      }
    }
    final samples = <int>[];
    for (var i = start; i + 1 < bytes.length; i += 2) {
      final v = bytes[i] | (bytes[i + 1] << 8);
      samples.add(v >= 32768 ? v - 65536 : v);
    }
    return samples;
  }
}
