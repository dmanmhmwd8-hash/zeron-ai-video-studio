import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

double _clampDouble(double value, double min, double max) =>
    value.isFinite ? value.clamp(min, max).toDouble() : min;

/// Noise reduction chain settings for one clip or track: a high-pass filter, a
/// spectral denoiser (`afftdn`) and a downward expander / noise gate (`agate`).
class NoiseReductionSettings {
  const NoiseReductionSettings({
    this.enabled = false,
    this.highpassHz = 80,
    this.denoiseDb = 20,
    this.gateDb = -45,
    this.gateRatio = 2,
    this.gateAttackMs = 5,
    this.gateReleaseMs = 120,
  });

  static const NoiseReductionSettings off = NoiseReductionSettings();

  final bool enabled;

  /// High-pass cutoff in Hz (0 switches the filter off).
  final double highpassHz;

  /// Amount of spectral noise reduction in dB (0..48).
  final double denoiseDb;

  /// Gate threshold in dB (0 = open, -60 = closed).
  final double gateDb;

  /// Expansion ratio of the gate (1..20).
  final double gateRatio;
  final double gateAttackMs;
  final double gateReleaseMs;

  bool get isActive => enabled;

  factory NoiseReductionSettings.fromJson(JsonMap json, {String path = 'noiseReduction'}) {
    return NoiseReductionSettings(
      enabled: JsonRead.boolean(json, 'enabled', path, fallback: false),
      highpassHz: _clampDouble(JsonRead.number(json, 'highpassHz', path, fallback: 80), 0, 2000),
      denoiseDb: _clampDouble(JsonRead.number(json, 'denoiseDb', path, fallback: 20), 0, 48),
      gateDb: _clampDouble(JsonRead.number(json, 'gateDb', path, fallback: -45), -80, 0),
      gateRatio: _clampDouble(JsonRead.number(json, 'gateRatio', path, fallback: 2), 1, 20),
      gateAttackMs: _clampDouble(JsonRead.number(json, 'gateAttackMs', path, fallback: 5), 0.1, 500),
      gateReleaseMs: _clampDouble(JsonRead.number(json, 'gateReleaseMs', path, fallback: 120), 5, 5000),
    );
  }

  JsonMap toJson() => {
    'enabled': enabled,
    'highpassHz': highpassHz,
    'denoiseDb': denoiseDb,
    'gateDb': gateDb,
    'gateRatio': gateRatio,
    'gateAttackMs': gateAttackMs,
    'gateReleaseMs': gateReleaseMs,
  };

  NoiseReductionSettings copyWith({
    bool? enabled,
    double? highpassHz,
    double? denoiseDb,
    double? gateDb,
    double? gateRatio,
    double? gateAttackMs,
    double? gateReleaseMs,
  }) {
    return NoiseReductionSettings(
      enabled: enabled ?? this.enabled,
      highpassHz: highpassHz ?? this.highpassHz,
      denoiseDb: denoiseDb ?? this.denoiseDb,
      gateDb: gateDb ?? this.gateDb,
      gateRatio: gateRatio ?? this.gateRatio,
      gateAttackMs: gateAttackMs ?? this.gateAttackMs,
      gateReleaseMs: gateReleaseMs ?? this.gateReleaseMs,
    );
  }
}

/// Shape of one equalizer band.
enum EqBandType { lowShelf, peak, highShelf }

/// One band of the parametric equalizer.
class EqBand {
  const EqBand({
    required this.frequencyHz,
    this.gainDb = 0,
    this.q = 1,
    this.type = EqBandType.peak,
  });

  static const EqBand low = EqBand(frequencyHz: 120, type: EqBandType.lowShelf);
  static const EqBand lowMid = EqBand(frequencyHz: 500);
  static const EqBand highMid = EqBand(frequencyHz: 2000);
  static const EqBand high = EqBand(frequencyHz: 8000, type: EqBandType.highShelf);

  final double frequencyHz;
  final double gainDb;
  final double q;
  final EqBandType type;

  factory EqBand.fromJson(JsonMap json, {String path = 'band'}) {
    final typeName = JsonRead.stringOrNull(json, 'type', path) ?? EqBandType.peak.name;
    return EqBand(
      frequencyHz: _clampDouble(JsonRead.number(json, 'frequencyHz', path, fallback: 1000), 20, 20000),
      gainDb: _clampDouble(JsonRead.number(json, 'gainDb', path, fallback: 0), -24, 24),
      q: _clampDouble(JsonRead.number(json, 'q', path, fallback: 1), 0.1, 20),
      type: EqBandType.values.firstWhere((t) => t.name == typeName, orElse: () => EqBandType.peak),
    );
  }

  JsonMap toJson() => {'frequencyHz': frequencyHz, 'gainDb': gainDb, 'q': q, 'type': type.name};

  EqBand copyWith({double? frequencyHz, double? gainDb, double? q, EqBandType? type}) {
    return EqBand(
      frequencyHz: frequencyHz ?? this.frequencyHz,
      gainDb: gainDb ?? this.gainDb,
      q: q ?? this.q,
      type: type ?? this.type,
    );
  }
}

/// Parametric equalizer: 3 to 5 bands with a visible response curve.
class EqSettings {
  const EqSettings({this.enabled = false, this.bands = defaultBands});

  static const List<EqBand> defaultBands = [EqBand.low, EqBand.lowMid, EqBand.highMid, EqBand.high];
  static const EqSettings flat = EqSettings();
  static const int minBands = 3;
  static const int maxBands = 5;

  static EqSettings get defaults => const EqSettings(enabled: true, bands: defaultBands);

  final bool enabled;
  final List<EqBand> bands;

  bool get isActive => enabled && bands.any((b) => b.gainDb.abs() >= 0.05);

  factory EqSettings.fromJson(JsonMap json, {String path = 'eq'}) {
    final raw = JsonRead.list(json, 'bands', path, required: false);
    final bands = <EqBand>[
      for (var i = 0; i < raw.length; i++)
        EqBand.fromJson(JsonRead.asMap(raw[i], '$path.bands[$i]'), path: '$path.bands[$i]'),
    ];
    return EqSettings(
      enabled: JsonRead.boolean(json, 'enabled', path, fallback: false),
      bands: bands.isEmpty ? defaultBands : bands.take(maxBands).toList(),
    );
  }

  JsonMap toJson() => {'enabled': enabled, 'bands': [for (final b in bands) b.toJson()]};

  EqSettings copyWith({bool? enabled, List<EqBand>? bands}) {
    return EqSettings(enabled: enabled ?? this.enabled, bands: bands ?? this.bands);
  }

  EqSettings withBand(int index, EqBand band) {
    if (index < 0 || index >= bands.length) return this;
    final next = [...bands];
    next[index] = band;
    return copyWith(bands: next);
  }
}

/// Dynamics: a compressor (`acompressor`) with optional output limiter (`alimiter`).
class CompressorSettings {
  const CompressorSettings({
    this.enabled = false,
    this.thresholdDb = -18,
    this.ratio = 4,
    this.attackMs = 20,
    this.releaseMs = 200,
    this.makeupDb = 0,
    this.limiter = false,
    this.limitDb = -1,
  });

  static const CompressorSettings off = CompressorSettings();

  final bool enabled;

  /// Threshold in dB (0 = full scale).
  final double thresholdDb;

  /// Compression ratio (1 = no compression, 20 = hard limit).
  final double ratio;
  final double attackMs;
  final double releaseMs;

  /// Make-up gain after compression in dB (0..24).
  final double makeupDb;

  /// Adds an `alimiter` stage at [limitDb] after the compressor.
  final bool limiter;

  /// Limiter ceiling in dB (-12..0).
  final double limitDb;

  bool get isActive => enabled;

  factory CompressorSettings.fromJson(JsonMap json, {String path = 'compressor'}) {
    return CompressorSettings(
      enabled: JsonRead.boolean(json, 'enabled', path, fallback: false),
      thresholdDb: _clampDouble(JsonRead.number(json, 'thresholdDb', path, fallback: -18), -60, 0),
      ratio: _clampDouble(JsonRead.number(json, 'ratio', path, fallback: 4), 1, 20),
      attackMs: _clampDouble(JsonRead.number(json, 'attackMs', path, fallback: 20), 0.01, 2000),
      releaseMs: _clampDouble(JsonRead.number(json, 'releaseMs', path, fallback: 200), 0.01, 9000),
      makeupDb: _clampDouble(JsonRead.number(json, 'makeupDb', path, fallback: 0), 0, 24),
      limiter: JsonRead.boolean(json, 'limiter', path, fallback: false),
      limitDb: _clampDouble(JsonRead.number(json, 'limitDb', path, fallback: -1), -24, 0),
    );
  }

  JsonMap toJson() => {
    'enabled': enabled,
    'thresholdDb': thresholdDb,
    'ratio': ratio,
    'attackMs': attackMs,
    'releaseMs': releaseMs,
    'makeupDb': makeupDb,
    'limiter': limiter,
    'limitDb': limitDb,
  };

  CompressorSettings copyWith({
    bool? enabled,
    double? thresholdDb,
    double? ratio,
    double? attackMs,
    double? releaseMs,
    double? makeupDb,
    bool? limiter,
    double? limitDb,
  }) {
    return CompressorSettings(
      enabled: enabled ?? this.enabled,
      thresholdDb: thresholdDb ?? this.thresholdDb,
      ratio: ratio ?? this.ratio,
      attackMs: attackMs ?? this.attackMs,
      releaseMs: releaseMs ?? this.releaseMs,
      makeupDb: makeupDb ?? this.makeupDb,
      limiter: limiter ?? this.limiter,
      limitDb: limitDb ?? this.limitDb,
    );
  }
}

/// Audio processing of one clip or one track: noise reduction, EQ and dynamics.
class AudioProcessSettings {
  const AudioProcessSettings({
    this.noiseReduction = NoiseReductionSettings.off,
    this.eq = EqSettings.flat,
    this.compressor = CompressorSettings.off,
  });

  static const AudioProcessSettings none = AudioProcessSettings();

  final NoiseReductionSettings noiseReduction;
  final EqSettings eq;
  final CompressorSettings compressor;

  bool get isActive => noiseReduction.isActive || eq.isActive || compressor.isActive;

  factory AudioProcessSettings.fromJson(JsonMap json, {String path = 'audioProcess'}) {
    final nr = JsonRead.optionalMap(json, 'noiseReduction', path);
    final eq = JsonRead.optionalMap(json, 'eq', path);
    final comp = JsonRead.optionalMap(json, 'compressor', path);
    return AudioProcessSettings(
      noiseReduction: nr.isEmpty ? NoiseReductionSettings.off : NoiseReductionSettings.fromJson(nr, path: '$path.noiseReduction'),
      eq: eq.isEmpty ? EqSettings.flat : EqSettings.fromJson(eq, path: '$path.eq'),
      compressor: comp.isEmpty ? CompressorSettings.off : CompressorSettings.fromJson(comp, path: '$path.compressor'),
    );
  }

  JsonMap toJson() => {
    'noiseReduction': noiseReduction.toJson(),
    'eq': eq.toJson(),
    'compressor': compressor.toJson(),
  };

  AudioProcessSettings copyWith({
    NoiseReductionSettings? noiseReduction,
    EqSettings? eq,
    CompressorSettings? compressor,
  }) {
    return AudioProcessSettings(
      noiseReduction: noiseReduction ?? this.noiseReduction,
      eq: eq ?? this.eq,
      compressor: compressor ?? this.compressor,
    );
  }

  /// Clip settings win over track settings, section by section, when active.
  static AudioProcessSettings merge(AudioProcessSettings track, AudioProcessSettings clip) {
    return AudioProcessSettings(
      noiseReduction: clip.noiseReduction.isActive ? clip.noiseReduction : track.noiseReduction,
      eq: clip.eq.isActive ? clip.eq : track.eq,
      compressor: clip.compressor.isActive ? clip.compressor : track.compressor,
    );
  }
}

/// Role of a track for automatic ducking.
enum TrackAudioRole { none, speech, music }

/// Audio settings stored on a track (`track.extensions['audio']`): the track
/// processing chain and the ducking role.
class TrackAudioSettings {
  const TrackAudioSettings({this.process = AudioProcessSettings.none, this.role = TrackAudioRole.none});

  static const TrackAudioSettings none = TrackAudioSettings();

  final AudioProcessSettings process;
  final TrackAudioRole role;

  factory TrackAudioSettings.fromJson(JsonMap json, {String path = 'trackAudio'}) {
    final process = JsonRead.optionalMap(json, 'process', path);
    final roleName = JsonRead.stringOrNull(json, 'role', path) ?? TrackAudioRole.none.name;
    return TrackAudioSettings(
      process: process.isEmpty ? AudioProcessSettings.none : AudioProcessSettings.fromJson(process, path: '$path.process'),
      role: TrackAudioRole.values.firstWhere((r) => r.name == roleName, orElse: () => TrackAudioRole.none),
    );
  }

  JsonMap toJson() => {'process': process.toJson(), 'role': role.name};

  TrackAudioSettings copyWith({AudioProcessSettings? process, TrackAudioRole? role}) {
    return TrackAudioSettings(process: process ?? this.process, role: role ?? this.role);
  }
}

/// Key of the per-clip audio block inside `clip.extensions`.
const String kClipAudioExtensionKey = 'audio';

/// Key of the per-track audio block inside `track.extensions`.
const String kTrackAudioExtensionKey = 'audio';

TrackAudioSettings trackAudioSettingsOf(TimelineTrack track) {
  final raw = track.extensions[kTrackAudioExtensionKey];
  if (raw is Map) {
    try {
      return TrackAudioSettings.fromJson(JsonRead.asMap(raw, 'track.extensions.audio'));
    } catch (_) {
      return TrackAudioSettings.none;
    }
  }
  return TrackAudioSettings.none;
}

AudioProcessSettings clipAudioSettingsOf(TimelineClip clip) {
  final raw = clip.extensions[kClipAudioExtensionKey];
  if (raw is Map) {
    try {
      return AudioProcessSettings.fromJson(JsonRead.asMap(raw, 'clip.extensions.audio'));
    } catch (_) {
      return AudioProcessSettings.none;
    }
  }
  return AudioProcessSettings.none;
}

TimelineClip withClipAudioSettings(TimelineClip clip, AudioProcessSettings settings) {
  return clip.copyWith(extensions: {...clip.extensions, kClipAudioExtensionKey: settings.toJson()});
}

TimelineTrack withTrackAudioSettings(TimelineTrack track, TrackAudioSettings settings) {
  return track.copyWith(extensions: {...track.extensions, kTrackAudioExtensionKey: settings.toJson()});
}
