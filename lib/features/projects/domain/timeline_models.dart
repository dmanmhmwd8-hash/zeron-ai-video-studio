import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';

/// Type of a timeline track.
enum TrackType { video, audio, text, image, overlay }

/// A track on the timeline.
class TimelineTrack {
  const TimelineTrack({
    required this.id,
    required this.type,
    required this.name,
    this.muted = false,
    this.solo = false,
    this.locked = false,
    this.enabled = true,
    this.volume = 1.0,
    this.height,
    this.clips = const [],
    this.effects = const [],
    this.transitions = const [],
    this.keyframes = const [],
    this.extensions = const {},
  });

  final String id;
  final TrackType type;
  final String name;
  final bool muted;
  final bool solo;
  final bool locked;
  final bool enabled;
  final double volume;
  final int? height;
  final List<TimelineClip> clips;
  final List<EffectInstance> effects;
  final List<TransitionInstance> transitions;
  final List<Keyframe> keyframes;
  final JsonMap extensions;

  int get durationMs {
    var result = 0;
    for (final clip in clips) {
      result = math.max(result, clip.timelineEndMs);
    }
    return result;
  }

  TimelineTrack copyWith({
    String? name,
    bool? muted,
    bool? solo,
    bool? locked,
    bool? enabled,
    double? volume,
    int? height,
    bool clearHeight = false,
    List<TimelineClip>? clips,
    List<EffectInstance>? effects,
    List<TransitionInstance>? transitions,
    List<Keyframe>? keyframes,
    JsonMap? extensions,
  }) {
    return TimelineTrack(
      id: id,
      type: type,
      name: name ?? this.name,
      muted: muted ?? this.muted,
      solo: solo ?? this.solo,
      locked: locked ?? this.locked,
      enabled: enabled ?? this.enabled,
      volume: volume ?? this.volume,
      height: clearHeight ? null : (height ?? this.height),
      clips: clips ?? this.clips,
      effects: effects ?? this.effects,
      transitions: transitions ?? this.transitions,
      keyframes: keyframes ?? this.keyframes,
      extensions: extensions ?? this.extensions,
    );
  }

  factory TimelineTrack.fromJson(JsonMap json, {String path = 'track'}) {
    final clipsRaw = JsonRead.list(json, 'clips', path, required: false);
    final effectsRaw = JsonRead.list(json, 'effects', path, required: false);
    final transitionsRaw = JsonRead.list(json, 'transitions', path, required: false);
    final keyframesRaw = JsonRead.list(json, 'keyframes', path, required: false);
    final extensionsRaw = JsonRead.optionalMap(json, 'extensions', path);

    return TimelineTrack(
      id: JsonRead.string(json, 'id', path),
      type: JsonRead.enumByName(TrackType.values, JsonRead.string(json, 'type', path), '$path.type'),
      name: JsonRead.string(json, 'name', path),
      muted: JsonRead.boolean(json, 'muted', path, fallback: false),
      solo: JsonRead.boolean(json, 'solo', path, fallback: false),
      locked: JsonRead.boolean(json, 'locked', path, fallback: false),
      enabled: JsonRead.boolean(json, 'enabled', path, fallback: true),
      volume: JsonRead.number(json, 'volume', path, fallback: 1),
      height: JsonRead.integerOrNull(json, 'height', path),
      clips: [
        for (var i = 0; i < clipsRaw.length; i++)
          TimelineClip.fromJson(
            JsonRead.asMap(clipsRaw[i], '$path.clips[$i]'),
            path: '$path.clips[$i]',
          ),
      ],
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
      extensions: extensionsRaw.isEmpty ? const {} : extensionsRaw,
    );
  }

  JsonMap toJson() => {
    'id': id,
    'type': type.name,
    'name': name,
    'muted': muted,
    'solo': solo,
    'locked': locked,
    'enabled': enabled,
    'volume': volume,
    'height': height,
    'clips': [for (final clip in clips) clip.toJson()],
    'effects': [for (final effect in effects) effect.toJson()],
    'transitions': [for (final transition in transitions) transition.toJson()],
    'keyframes': [for (final keyframe in keyframes) keyframe.toJson()],
    'extensions': extensions,
  };
}

/// A clip on a timeline track.
class TimelineClip {
  const TimelineClip({
    required this.id,
    this.sourceRef,
    required this.label,
    required this.timelineStartMs,
    required this.durationMs,
    this.startInSourceMs = 0,
    this.speed = 1,
    this.volume = 1,
    this.opacity = 1,
    this.color,
    this.transform = ClipTransform.identity,
    this.textStyle,
    this.subtitleStyle,
    this.effects = const [],
    this.keyframes = const [],
    this.extensions = const {},
  });

  final String id;
  final String? sourceRef;
  final String label;
  final int timelineStartMs;
  final int durationMs;
  final int startInSourceMs;
  final double speed;
  final double volume;
  final double opacity;
  final ColorAdjustments? color;
  final ClipTransform transform;
  final TextStyleSpec? textStyle;
  final SubtitleStyleSpec? subtitleStyle;
  final List<EffectInstance> effects;
  final List<Keyframe> keyframes;
  final JsonMap extensions;

  int get timelineEndMs => timelineStartMs + durationMs;

  TimelineClip copyWith({
    String? label,
    int? timelineStartMs,
    int? durationMs,
    int? startInSourceMs,
    double? speed,
    double? volume,
    double? opacity,
    ColorAdjustments? color,
    bool clearColor = false,
    ClipTransform? transform,
    TextStyleSpec? textStyle,
    bool clearTextStyle = false,
    SubtitleStyleSpec? subtitleStyle,
    bool clearSubtitleStyle = false,
    List<EffectInstance>? effects,
    List<Keyframe>? keyframes,
    JsonMap? extensions,
  }) {
    return TimelineClip(
      id: id,
      sourceRef: sourceRef,
      label: label ?? this.label,
      timelineStartMs: timelineStartMs ?? this.timelineStartMs,
      durationMs: durationMs ?? this.durationMs,
      startInSourceMs: startInSourceMs ?? this.startInSourceMs,
      speed: speed ?? this.speed,
      volume: volume ?? this.volume,
      opacity: opacity ?? this.opacity,
      color: clearColor ? null : (color ?? this.color),
      transform: transform ?? this.transform,
      textStyle: clearTextStyle ? null : (textStyle ?? this.textStyle),
      subtitleStyle: clearSubtitleStyle ? null : (subtitleStyle ?? this.subtitleStyle),
      effects: effects ?? this.effects,
      keyframes: keyframes ?? this.keyframes,
      extensions: extensions ?? this.extensions,
    );
  }

  factory TimelineClip.fromJson(JsonMap json, {String path = 'clip'}) {
    final effectsRaw = JsonRead.list(json, 'effects', path, required: false);
    final keyframesRaw = JsonRead.list(json, 'keyframes', path, required: false);
    final extensionsRaw = JsonRead.optionalMap(json, 'extensions', path);
    final colorRaw = JsonRead.optionalMap(json, 'color', path);
    final transformRaw = JsonRead.optionalMap(json, 'transform', path);
    final textStyleRaw = JsonRead.optionalMap(json, 'textStyle', path);
    final subtitleStyleRaw = JsonRead.optionalMap(json, 'subtitleStyle', path);

    return TimelineClip(
      id: JsonRead.string(json, 'id', path),
      sourceRef: JsonRead.stringOrNull(json, 'sourceRef', path),
      label: JsonRead.string(json, 'label', path),
      timelineStartMs: JsonRead.integer(json, 'timelineStartMs', path),
      durationMs: JsonRead.integer(json, 'durationMs', path),
      startInSourceMs: JsonRead.integer(json, 'startInSourceMs', path, fallback: 0),
      speed: JsonRead.number(json, 'speed', path, fallback: 1),
      volume: JsonRead.number(json, 'volume', path, fallback: 1),
      opacity: JsonRead.number(json, 'opacity', path, fallback: 1),
      color: colorRaw.isEmpty ? null : ColorAdjustments.fromJson(colorRaw, path: '$path.color'),
      transform: transformRaw.isEmpty
          ? ClipTransform.identity
          : ClipTransform.fromJson(transformRaw, path: '$path.transform'),
      textStyle: textStyleRaw.isEmpty ? null : TextStyleSpec.fromJson(textStyleRaw, path: '$path.textStyle'),
      subtitleStyle: subtitleStyleRaw.isEmpty
          ? null
          : SubtitleStyleSpec.fromJson(subtitleStyleRaw, path: '$path.subtitleStyle'),
      effects: [
        for (var i = 0; i < effectsRaw.length; i++)
          EffectInstance.fromJson(
            JsonRead.asMap(effectsRaw[i], '$path.effects[$i]'),
            path: '$path.effects[$i]',
          ),
      ],
      keyframes: [
        for (var i = 0; i < keyframesRaw.length; i++)
          Keyframe.fromJson(
            JsonRead.asMap(keyframesRaw[i], '$path.keyframes[$i]'),
            path: '$path.keyframes[$i]',
          ),
      ],
      extensions: extensionsRaw.isEmpty ? const {} : extensionsRaw,
    );
  }

  JsonMap toJson() => {
    'id': id,
    'sourceRef': sourceRef,
    'label': label,
    'timelineStartMs': timelineStartMs,
    'durationMs': durationMs,
    'startInSourceMs': startInSourceMs,
    'speed': speed,
    'volume': volume,
    'opacity': opacity,
    'color': color?.toJson(),
    'transform': transform.toJson(),
    'textStyle': textStyle?.toJson(),
    'subtitleStyle': subtitleStyle?.toJson(),
    'effects': [for (final effect in effects) effect.toJson()],
    'keyframes': [for (final keyframe in keyframes) keyframe.toJson()],
    'extensions': extensions,
  };
}
