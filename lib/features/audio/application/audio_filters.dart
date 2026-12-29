import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/audio/domain/audio_models.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_extensions.dart';

/// FFmpeg audio filter builders for Phase 6. Pure functions so the exact
/// filter graph can be unit tested and the same strings run in real FFmpeg.

String formatNumber(double value, {int digits = 4}) {
  if (!value.isFinite) return '0';
  final fixed = value.toStringAsFixed(digits);
  return fixed.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

/// Linear amplitude for a level in dB.
double linearFromDb(double db) => math.pow(10, db.clamp(-120.0, 24.0) / 20).toDouble();

/// Noise reduction chain: high-pass, spectral denoise, noise gate.
///
/// * `highpass=f=<hz>` removes rumble below the cutoff.
/// * `afftdn=nr=<dB>:nf=-50:tn=1` is the FFT denoiser with noise tracking.
/// * `agate` is the downward expander / gate; FFmpeg wants a linear threshold.
String noiseReductionChain(NoiseReductionSettings settings) {
  if (!settings.isActive) return '';
  final filters = <String>[];
  if (settings.highpassHz > 0) {
    filters.add('highpass=f=${formatNumber(settings.highpassHz, digits: 1)}');
  }
  if (settings.denoiseDb > 0) {
    filters.add('afftdn=nr=${formatNumber(settings.denoiseDb, digits: 1)}:nf=-50:tn=1');
  }
  if (settings.gateDb < 0) {
    final threshold = linearFromDb(settings.gateDb).clamp(0.000125, 1.0);
    filters.add(
      'agate=threshold=${formatNumber(threshold, digits: 6)}:ratio=${formatNumber(settings.gateRatio, digits: 2)}'
      ':attack=${formatNumber(settings.gateAttackMs, digits: 1)}:release=${formatNumber(settings.gateReleaseMs, digits: 1)}'
      ':knee=2.5:detection=rms',
    );
  }
  return filters.join(',');
}

/// Parametric EQ chain. Low and high shelves use `bass` / `treble`; peaks use
/// `equalizer` with a Q width. Bands with less than 0.05 dB gain are skipped.
String eqChain(EqSettings settings) {
  if (!settings.enabled) return '';
  final filters = <String>[];
  for (final band in settings.bands) {
    if (band.gainDb.abs() < 0.05) continue;
    final freq = formatNumber(band.frequencyHz.clamp(20.0, 20000.0), digits: 1);
    final gain = formatNumber(band.gainDb.clamp(-24.0, 24.0), digits: 2);
    switch (band.type) {
      case EqBandType.lowShelf:
        filters.add('bass=g=$gain:f=$freq:w=0.5');
      case EqBandType.highShelf:
        filters.add('treble=g=$gain:f=$freq:w=0.5');
      case EqBandType.peak:
        filters.add('equalizer=f=$freq:t=q:w=${formatNumber(band.q.clamp(0.1, 20.0), digits: 2)}:g=$gain');
    }
  }
  return filters.join(',');
}

/// Compressor and optional limiter chain.
///
/// `acompressor` takes a linear threshold and linear make-up gain.
String compressorChain(CompressorSettings settings) {
  if (!settings.isActive) return '';
  final filters = <String>[];
  final threshold = linearFromDb(settings.thresholdDb).clamp(0.000976563, 1.0);
  final makeup = linearFromDb(settings.makeupDb).clamp(1.0, 64.0);
  filters.add(
    'acompressor=threshold=${formatNumber(threshold, digits: 6)}:ratio=${formatNumber(settings.ratio.clamp(1.0, 20.0), digits: 2)}'
    ':attack=${formatNumber(settings.attackMs.clamp(0.01, 2000.0), digits: 1)}'
    ':release=${formatNumber(settings.releaseMs.clamp(0.01, 9000.0), digits: 1)}'
    ':makeup=${formatNumber(makeup, digits: 4)}:knee=2.5:detection=rms:link=maximum',
  );
  if (settings.limiter) {
    final limit = linearFromDb(settings.limitDb.clamp(-24.0, 0.0)).clamp(0.0625, 1.0);
    filters.add(
      'alimiter=limit=${formatNumber(limit, digits: 5)}:attack=5:release=50:level=false',
    );
  }
  return filters.join(',');
}

/// Full per-clip / per-track chain in signal order: noise reduction, EQ, then
/// compressor / limiter. Empty when nothing is active.
String audioProcessChain(AudioProcessSettings settings) {
  return [
    noiseReductionChain(settings.noiseReduction),
    eqChain(settings.eq),
    compressorChain(settings.compressor),
  ].where((part) => part.isNotEmpty).join(',');
}

/// Rounds a ducking amount in dB to the `sidechaincompress` ratio (1..20).
double duckingRatioFor(double amountDb) => (1 + amountDb.abs() * 0.75).clamp(1.0, 20.0).toDouble();

/// `sidechaincompress` filter that ducks a music stream under the speech
/// sidechain. The amount in dB becomes the compression ratio, and the
/// threshold in dB becomes a linear level.
String sidechainDuckFilter(ProjectAudioSettings audio) {
  final threshold = linearFromDb(audio.duckingThresholdDb).clamp(0.000976563, 1.0);
  return 'sidechaincompress=threshold=${formatNumber(threshold, digits: 6)}'
      ':ratio=${formatNumber(duckingRatioFor(audio.duckingAmountDb), digits: 2)}'
      ':attack=${formatNumber(audio.duckingAttackMs.clamp(0.01, 2000.0), digits: 1)}'
      ':release=${formatNumber(audio.duckingReleaseMs.clamp(0.01, 9000.0), digits: 1)}'
      ':makeup=1';
}

/// Loudness normalization filter for the export master (`loudnorm`).
String loudnormFilter(double targetLufs) =>
    'loudnorm=I=${formatNumber(targetLufs.clamp(-60.0, 0.0), digits: 1)}:TP=-1.5:LRA=11';

/// FFmpeg arguments that measure [inputPath] with `astats` (prints to the log).
List<String> astatsMeasureArgs(String inputPath) => [
  '-hide_banner',
  '-nostdin',
  '-i',
  inputPath,
  '-vn',
  '-af',
  'astats=metadata=0:reset=0',
  '-f',
  'null',
  '-',
];

/// FFmpeg arguments that measure EBU R128 integrated loudness of [inputPath].
List<String> ebur128MeasureArgs(String inputPath) => [
  '-hide_banner',
  '-nostdin',
  '-i',
  inputPath,
  '-vn',
  '-af',
  'ebur128=framelog=quiet',
  '-f',
  'null',
  '-',
];

/// FFmpeg arguments that render [inputPath] to a processed 48 kHz stereo WAV
/// with [settings] (used for the noise reduction preview and compare).
List<String> audioProcessWavArgs({
  required String inputPath,
  required String outputPath,
  required AudioProcessSettings settings,
  int durationMs = 0,
  double gain = 1,
}) {
  final chain = <String>[audioProcessChain(settings)];
  if ((gain - 1).abs() > 0.001) chain.add('volume=${formatNumber(gain)}');
  final graph = chain.where((part) => part.isNotEmpty).join(',');
  return [
    '-y',
    '-hide_banner',
    '-nostdin',
    '-i',
    inputPath,
    '-vn',
    if (durationMs > 0) ...['-t', formatNumber(durationMs / 1000.0, digits: 3)],
    if (graph.isNotEmpty) ...['-af', graph],
    '-ar',
    '48000',
    '-ac',
    '2',
    '-c:a',
    'pcm_s16le',
    outputPath,
  ];
}

/// Measurements parsed from FFmpeg `astats` output.
class AudioStats {
  const AudioStats({this.rmsDb, this.noiseFloorDb, this.peakDb});

  final double? rmsDb;
  final double? noiseFloorDb;
  final double? peakDb;

  bool get hasValues => rmsDb != null || noiseFloorDb != null || peakDb != null;

  @override
  String toString() => 'AudioStats(rmsDb: $rmsDb, noiseFloorDb: $noiseFloorDb, peakDb: $peakDb)';
}

double? _parseDb(String raw) {
  final value = raw.trim();
  if (value == '-inf' || value == 'inf' || value == 'nan') return value == '-inf' ? -120 : null;
  return double.tryParse(value);
}

double? _lastStat(String logs, String label) {
  final matches = RegExp('$label:\\s*(-?inf|-?[0-9.]+)').allMatches(logs);
  double? value;
  for (final match in matches) {
    // "Overall" is printed last; the last match is the overall value.
    value = _parseDb(match.group(1)!);
  }
  return value;
}

/// Reads RMS level, noise floor and peak level in dB from `astats` logs.
AudioStats parseAstats(String logs) {
  return AudioStats(
    rmsDb: _lastStat(logs, 'RMS level dB'),
    noiseFloorDb: _lastStat(logs, 'Noise floor dB'),
    peakDb: _lastStat(logs, 'Peak level dB'),
  );
}

/// Reads the integrated loudness (LUFS) from `ebur128` logs.
double? parseIntegratedLufs(String logs) {
  final matches = RegExp(r'I:\s*(-?[0-9.]+)\s*LUFS').allMatches(logs);
  double? value;
  for (final match in matches) {
    value = double.tryParse(match.group(1)!);
  }
  return value;
}
