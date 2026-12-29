import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Project-wide audio settings owned by the audio engine of a later phase.
class ProjectAudioSettings {
  const ProjectAudioSettings({
    this.masterVolume = 1,
    this.sampleRate = 48000,
    this.channels = 2,
    this.normalize = false,
    this.targetLufs = -14,
    this.ducking = false,
    this.duckingAmountDb = -12,
    this.duckingAttackMs = 200,
    this.duckingReleaseMs = 400,
    this.duckingThresholdDb = -25,
    this.noiseReduction = false,
    this.custom = const {},
  });

  final double masterVolume;
  final int sampleRate;

  /// 1 = mono, 2 = stereo.
  final int channels;

  /// Loudness normalization on export.
  final bool normalize;

  /// Target loudness for [normalize], in LUFS.
  final double targetLufs;

  /// Lower music under speech automatically.
  final bool ducking;

  /// How far the music drops under speech, in dB (-60..0).
  final double duckingAmountDb;

  /// Attack time of the ducking compressor in milliseconds.
  final double duckingAttackMs;

  /// Release time of the ducking compressor in milliseconds.
  final double duckingReleaseMs;

  /// Speech level in dB where ducking starts (-60..0).
  final double duckingThresholdDb;
  final bool noiseReduction;
  final JsonMap custom;

  ProjectAudioSettings copyWith({
    double? masterVolume,
    int? sampleRate,
    int? channels,
    bool? normalize,
    double? targetLufs,
    bool? ducking,
    double? duckingAmountDb,
    double? duckingAttackMs,
    double? duckingReleaseMs,
    double? duckingThresholdDb,
    bool? noiseReduction,
    JsonMap? custom,
  }) {
    return ProjectAudioSettings(
      masterVolume: masterVolume ?? this.masterVolume,
      sampleRate: sampleRate ?? this.sampleRate,
      channels: channels ?? this.channels,
      normalize: normalize ?? this.normalize,
      targetLufs: targetLufs ?? this.targetLufs,
      ducking: ducking ?? this.ducking,
      duckingAmountDb: duckingAmountDb ?? this.duckingAmountDb,
      duckingAttackMs: duckingAttackMs ?? this.duckingAttackMs,
      duckingReleaseMs: duckingReleaseMs ?? this.duckingReleaseMs,
      duckingThresholdDb: duckingThresholdDb ?? this.duckingThresholdDb,
      noiseReduction: noiseReduction ?? this.noiseReduction,
      custom: custom ?? this.custom,
    );
  }

  factory ProjectAudioSettings.fromJson(JsonMap json, {String path = 'audio'}) {
    return ProjectAudioSettings(
      masterVolume: JsonRead.number(json, 'masterVolume', path, fallback: 1),
      sampleRate: JsonRead.integer(json, 'sampleRate', path, fallback: 48000),
      channels: JsonRead.integer(json, 'channels', path, fallback: 2),
      normalize: JsonRead.boolean(json, 'normalize', path, fallback: false),
      targetLufs: JsonRead.number(json, 'targetLufs', path, fallback: -14),
      ducking: JsonRead.boolean(json, 'ducking', path, fallback: false),
      duckingAmountDb: JsonRead.number(json, 'duckingAmountDb', path, fallback: -12),
      duckingAttackMs: JsonRead.number(json, 'duckingAttackMs', path, fallback: 200),
      duckingReleaseMs: JsonRead.number(json, 'duckingReleaseMs', path, fallback: 400),
      duckingThresholdDb: JsonRead.number(json, 'duckingThresholdDb', path, fallback: -25),
      noiseReduction: JsonRead.boolean(json, 'noiseReduction', path, fallback: false),
      custom: JsonRead.custom(json, 'custom', path),
    );
  }

  JsonMap toJson() => {
    'masterVolume': masterVolume,
    'sampleRate': sampleRate,
    'channels': channels,
    'normalize': normalize,
    'targetLufs': targetLufs,
    'ducking': ducking,
    'duckingAmountDb': duckingAmountDb,
    'duckingAttackMs': duckingAttackMs,
    'duckingReleaseMs': duckingReleaseMs,
    'duckingThresholdDb': duckingThresholdDb,
    'noiseReduction': noiseReduction,
    'custom': deepCopyJsonMap(custom),
  };
}

/// Project-wide color settings owned by the color grading phase.
class ProjectColorSettings {
  const ProjectColorSettings({
    this.master = ColorAdjustments.neutral,
    this.workingColorSpace = 'rec.709',
    this.custom = const {},
  });

  final ColorAdjustments master;
  final String workingColorSpace;
  final JsonMap custom;

  factory ProjectColorSettings.fromJson(JsonMap json, {String path = 'color'}) {
    final masterRaw = JsonRead.optionalMap(json, 'master', path);
    return ProjectColorSettings(
      master: masterRaw.isEmpty
          ? ColorAdjustments.neutral
          : ColorAdjustments.fromJson(masterRaw, path: '$path.master'),
      workingColorSpace: JsonRead.stringOrNull(json, 'workingColorSpace', path) ?? 'rec.709',
      custom: JsonRead.custom(json, 'custom', path),
    );
  }

  JsonMap toJson() => {
    'master': master.toJson(),
    'workingColorSpace': workingColorSpace,
    'custom': deepCopyJsonMap(custom),
  };
}

/// Extension block of the project document.
///
/// It holds everything that is not a media source or a timeline track:
/// project-level effects and transitions, keyframes, color and audio settings,
/// named text and subtitle styles, and a free-form [custom] map. Later phases
/// can add fields inside [custom] (or raise the schema version) without
/// breaking older readers.
class ProjectExtensions {
  const ProjectExtensions({
    this.effects = const [],
    this.transitions = const [],
    this.keyframes = const [],
    this.color = const ProjectColorSettings(),
    this.audio = const ProjectAudioSettings(),
    this.textStyles = const {},
    this.subtitleStyles = const {},
    this.custom = const {},
  });

  final List<EffectInstance> effects;
  final List<TransitionInstance> transitions;
  final List<Keyframe> keyframes;
  final ProjectColorSettings color;
  final ProjectAudioSettings audio;

  /// Named text styles, for example `title` or `lowerThird`.
  final Map<String, TextStyleSpec> textStyles;

  /// Named subtitle styles, for example `default`.
  final Map<String, SubtitleStyleSpec> subtitleStyles;

  /// Free-form data reserved for later phases.
  final JsonMap custom;

  ProjectExtensions copyWith({
    List<EffectInstance>? effects,
    List<TransitionInstance>? transitions,
    List<Keyframe>? keyframes,
    ProjectColorSettings? color,
    ProjectAudioSettings? audio,
    Map<String, TextStyleSpec>? textStyles,
    Map<String, SubtitleStyleSpec>? subtitleStyles,
    JsonMap? custom,
  }) {
    return ProjectExtensions(
      effects: effects ?? this.effects,
      transitions: transitions ?? this.transitions,
      keyframes: keyframes ?? this.keyframes,
      color: color ?? this.color,
      audio: audio ?? this.audio,
      textStyles: textStyles ?? this.textStyles,
      subtitleStyles: subtitleStyles ?? this.subtitleStyles,
      custom: custom ?? this.custom,
    );
  }

  factory ProjectExtensions.fromJson(JsonMap json, {String path = 'extensions'}) {
    final effectsRaw = JsonRead.list(json, 'effects', path, required: false);
    final transitionsRaw = JsonRead.list(json, 'transitions', path, required: false);
    final keyframesRaw = JsonRead.list(json, 'keyframes', path, required: false);
    final colorRaw = JsonRead.optionalMap(json, 'color', path);
    final audioRaw = JsonRead.optionalMap(json, 'audio', path);

    return ProjectExtensions(
      effects: [
        for (var i = 0; i < effectsRaw.length; i++)
          EffectInstance.fromJson(
            JsonRead.asMap(effectsRaw[i], '$path.effects[$i]'),
            path: '$path.effects[$i]',
          ),
      ],
      transitions: [
        for (var i = 0; i < transitionsRaw.length; i++)
          TransitionInstance.fromJson(
            JsonRead.asMap(transitionsRaw[i], '$path.transitions[$i]'),
            path: '$path.transitions[$i]',
          ),
      ],
      keyframes: [
        for (var i = 0; i < keyframesRaw.length; i++)
          Keyframe.fromJson(
            JsonRead.asMap(keyframesRaw[i], '$path.keyframes[$i]'),
            path: '$path.keyframes[$i]',
          ),
      ],
      color: colorRaw.isEmpty
          ? const ProjectColorSettings()
          : ProjectColorSettings.fromJson(colorRaw, path: '$path.color'),
      audio: audioRaw.isEmpty
          ? const ProjectAudioSettings()
          : ProjectAudioSettings.fromJson(audioRaw, path: '$path.audio'),
      textStyles: JsonRead.typedMap(
        json,
        'textStyles',
        path,
        (map, itemPath) => TextStyleSpec.fromJson(map, path: itemPath),
      ),
      subtitleStyles: JsonRead.typedMap(
        json,
        'subtitleStyles',
        path,
        (map, itemPath) => SubtitleStyleSpec.fromJson(map, path: itemPath),
      ),
      custom: JsonRead.custom(json, 'custom', path),
    );
  }

  JsonMap toJson() => {
    'effects': [for (final e in effects) e.toJson()],
    'transitions': [for (final t in transitions) t.toJson()],
    'keyframes': [for (final k in keyframes) k.toJson()],
    'color': color.toJson(),
    'audio': audio.toJson(),
    'textStyles': {
      for (final entry in textStyles.entries) entry.key: entry.value.toJson(),
    },
    'subtitleStyles': {
      for (final entry in subtitleStyles.entries) entry.key: entry.value.toJson(),
    },
    'custom': deepCopyJsonMap(custom),
  };
}
