import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';

/// Track kinds the timeline understands. Every kind maps to a normal
/// [TimelineTrack]; the type tells the editor and the renderer how to treat it.
enum TrackType {
  video,
  audio,
  image,
  text,
  subtitle,
  overlay,
  effect,
  pictureInPicture,
}

/// Interpolation between two keyframes.
enum KeyframeInterpolation { linear, step, easeIn, easeOut, easeInOut, bezier }

/// One animated property value at a point in time.
///
/// Inside a clip, [timeMs] is relative to the clip start. On a track, [timeMs]
/// is relative to the timeline start.
class Keyframe {
  const Keyframe({
    required this.id,
    required this.timeMs,
    required this.property,
    required this.value,
    this.interpolation = KeyframeInterpolation.linear,
    this.bezier = defaultBezier,
  });

  static const List<double> defaultBezier = [0.25, 0.1, 0.25, 1.0];

  final String id;
  final int timeMs;

  /// Name of the animated property, for example `opacity` or `scaleX`.
  final String property;
  final double value;
  final KeyframeInterpolation interpolation;

  /// Four control points `[x1, y1, x2, y2]` used when [interpolation] is
  /// [KeyframeInterpolation.bezier].
  final List<double> bezier;

  Keyframe copyWith({
    int? timeMs,
    String? property,
    double? value,
    KeyframeInterpolation? interpolation,
    List<double>? bezier,
  }) {
    return Keyframe(
      id: id,
      timeMs: timeMs ?? this.timeMs,
      property: property ?? this.property,
      value: value ?? this.value,
      interpolation: interpolation ?? this.interpolation,
      bezier: bezier ?? this.bezier,
    );
  }

  factory Keyframe.fromJson(JsonMap json, {String path = 'keyframe'}) {
    final interpolation = JsonRead.enumByName(
      KeyframeInterpolation.values,
      JsonRead.stringOrNull(json, 'interpolation', path) ?? KeyframeInterpolation.linear.name,
      '$path.interpolation',
    );
    final bezierRaw = JsonRead.list(json, 'bezier', path, required: false);
    final bezier = bezierRaw.isEmpty
        ? defaultBezier
        : [
            for (final v in bezierRaw)
              if (v is num)
                v.toDouble()
              else
                throw ProjectFormatException(
                  'Bezier control points must be numbers',
                  path: '$path.bezier',
                ),
          ];
    return Keyframe(
      id: JsonRead.string(json, 'id', path),
      timeMs: JsonRead.integer(json, 'timeMs', path),
      property: JsonRead.string(json, 'property', path),
      value: JsonRead.number(json, 'value', path),
      interpolation: interpolation,
      bezier: bezier,
    );
  }

  JsonMap toJson() => {
    'id': id,
    'timeMs': timeMs,
    'property': property,
    'value': value,
    'interpolation': interpolation.name,
    'bezier': bezier,
  };
}

/// An effect applied to a track, a clip or the whole project.
///
/// [effectType] is an identifier owned by the effects engine of a later phase
/// (for example `blur` or `brightness`). [params] holds its settings.
class EffectInstance {
  const EffectInstance({
    required this.id,
    required this.effectType,
    this.enabled = true,
    this.startMs,
    this.endMs,
    this.params = const {},
  });

  final String id;
  final String effectType;
  final bool enabled;

  /// Optional time range in milliseconds. Null means the whole parent.
  final int? startMs;
  final int? endMs;
  final JsonMap params;

  EffectInstance copyWith({
    String? effectType,
    bool? enabled,
    int? startMs,
    int? endMs,
    JsonMap? params,
  }) {
    return EffectInstance(
      id: id,
      effectType: effectType ?? this.effectType,
      enabled: enabled ?? this.enabled,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      params: params ?? this.params,
    );
  }

  factory EffectInstance.fromJson(JsonMap json, {String path = 'effect'}) {
    return EffectInstance(
      id: JsonRead.string(json, 'id', path),
      effectType: JsonRead.string(json, 'type', path),
      enabled: JsonRead.boolean(json, 'enabled', path, fallback: true),
      startMs: JsonRead.integerOrNull(json, 'startMs', path),
      endMs: JsonRead.integerOrNull(json, 'endMs', path),
      params: JsonRead.custom(json, 'params', path),
    );
  }

  JsonMap toJson() => {
    'id': id,
    'type': effectType,
    'enabled': enabled,
    'startMs': startMs,
    'endMs': endMs,
    'params': deepCopyJsonMap(params),
  };
}

/// A transition between two neighbouring clips on the same track.
class TransitionInstance {
  const TransitionInstance({
    required this.id,
    required this.transitionType,
    required this.fromClipId,
    required this.toClipId,
    required this.durationMs,
    this.params = const {},
  });

  final String id;

  /// Identifier owned by the effects engine of a later phase, for example
  /// `crossDissolve` or `slide`.
  final String transitionType;
  final String fromClipId;
  final String toClipId;

  /// Length of the overlap in milliseconds.
  final int durationMs;
  final JsonMap params;

  TransitionInstance copyWith({
    String? transitionType,
    String? fromClipId,
    String? toClipId,
    int? durationMs,
    JsonMap? params,
  }) {
    return TransitionInstance(
      id: id,
      transitionType: transitionType ?? this.transitionType,
      fromClipId: fromClipId ?? this.fromClipId,
      toClipId: toClipId ?? this.toClipId,
      durationMs: durationMs ?? this.durationMs,
      params: params ?? this.params,
    );
  }

  factory TransitionInstance.fromJson(JsonMap json, {String path = 'transition'}) {
    return TransitionInstance(
      id: JsonRead.string(json, 'id', path),
      transitionType: JsonRead.string(json, 'type', path),
      fromClipId: JsonRead.string(json, 'fromClipId', path),
      toClipId: JsonRead.string(json, 'toClipId', path),
      durationMs: JsonRead.integer(json, 'durationMs', path),
      params: JsonRead.custom(json, 'params', path),
    );
  }

  JsonMap toJson() => {
    'id': id,
    'type': transitionType,
    'fromClipId': fromClipId,
    'toClipId': toClipId,
    'durationMs': durationMs,
    'params': deepCopyJsonMap(params),
  };
}

/// Cropping insets as fractions of the source frame (0 = no crop, 0.1 = 10%).
class ClipCrop {
  const ClipCrop({
    this.left = 0,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
  });

  static const ClipCrop none = ClipCrop();

  final double left;
  final double top;
  final double right;
  final double bottom;

  bool get isIdentity => left == 0 && top == 0 && right == 0 && bottom == 0;

  /// Width of the visible area as a fraction of the source width.
  double get visibleWidthFraction => math.max(0, 1 - left - right);

  /// Height of the visible area as a fraction of the source height.
  double get visibleHeightFraction => math.max(0, 1 - top - bottom);

  ClipCrop copyWith({double? left, double? top, double? right, double? bottom}) {
    return ClipCrop(
      left: left ?? this.left,
      top: top ?? this.top,
      right: right ?? this.right,
      bottom: bottom ?? this.bottom,
    );
  }

  factory ClipCrop.fromJson(JsonMap json, {String path = 'crop'}) {
    return ClipCrop(
      left: JsonRead.number(json, 'left', path, fallback: 0),
      top: JsonRead.number(json, 'top', path, fallback: 0),
      right: JsonRead.number(json, 'right', path, fallback: 0),
      bottom: JsonRead.number(json, 'bottom', path, fallback: 0),
    );
  }

  JsonMap toJson() => {'left': left, 'top': top, 'right': right, 'bottom': bottom};
}

/// Position, scale, rotation and crop of a clip inside the frame.
///
/// [positionX] and [positionY] are offsets in frame units: `0` is centred,
/// `1` moves the clip by one full frame width or height.
class ClipTransform {
  const ClipTransform({
    this.positionX = 0,
    this.positionY = 0,
    this.scaleX = 1,
    this.scaleY = 1,
    this.rotationDeg = 0,
    this.anchorX = 0.5,
    this.anchorY = 0.5,
    this.crop = ClipCrop.none,
  });

  static const ClipTransform identity = ClipTransform();

  final double positionX;
  final double positionY;
  final double scaleX;
  final double scaleY;
  final double rotationDeg;

  /// Normalized anchor point inside the clip (0.5, 0.5 is the centre).
  final double anchorX;
  final double anchorY;
  final ClipCrop crop;

  bool get isIdentity =>
      positionX == 0 &&
      positionY == 0 &&
      scaleX == 1 &&
      scaleY == 1 &&
      rotationDeg == 0 &&
      anchorX == 0.5 &&
      anchorY == 0.5 &&
      crop.isIdentity;

  ClipTransform copyWith({
    double? positionX,
    double? positionY,
    double? scaleX,
    double? scaleY,
    double? rotationDeg,
    double? anchorX,
    double? anchorY,
    ClipCrop? crop,
  }) {
    return ClipTransform(
      positionX: positionX ?? this.positionX,
      positionY: positionY ?? this.positionY,
      scaleX: scaleX ?? this.scaleX,
      scaleY: scaleY ?? this.scaleY,
      rotationDeg: rotationDeg ?? this.rotationDeg,
      anchorX: anchorX ?? this.anchorX,
      anchorY: anchorY ?? this.anchorY,
      crop: crop ?? this.crop,
    );
  }

  factory ClipTransform.fromJson(JsonMap json, {String path = 'transform'}) {
    final position = JsonRead.optionalMap(json, 'position', path);
    final scale = JsonRead.optionalMap(json, 'scale', path);
    final anchor = JsonRead.optionalMap(json, 'anchor', path);
    final crop = JsonRead.optionalMap(json, 'crop', path);
    return ClipTransform(
      positionX: JsonRead.number(position, 'x', '$path.position', fallback: 0),
      positionY: JsonRead.number(position, 'y', '$path.position', fallback: 0),
      scaleX: JsonRead.number(scale, 'x', '$path.scale', fallback: 1),
      scaleY: JsonRead.number(scale, 'y', '$path.scale', fallback: 1),
      rotationDeg: JsonRead.number(json, 'rotationDeg', path, fallback: 0),
      anchorX: JsonRead.number(anchor, 'x', '$path.anchor', fallback: 0.5),
      anchorY: JsonRead.number(anchor, 'y', '$path.anchor', fallback: 0.5),
      crop: crop.isEmpty ? ClipCrop.none : ClipCrop.fromJson(crop, path: '$path.crop'),
    );
  }

  JsonMap toJson() => {
    'position': {'x': positionX, 'y': positionY},
    'scale': {'x': scaleX, 'y': scaleY},
    'rotationDeg': rotationDeg,
    'anchor': {'x': anchorX, 'y': anchorY},
    'crop': crop.toJson(),
  };
}

/// Color adjustments. Every value is neutral at `0`; a lookup table is off
/// when [lutId] is null.
class ColorAdjustments {
  const ColorAdjustments({
    this.exposure = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.temperature = 0,
    this.tint = 0,
    this.highlights = 0,
    this.shadows = 0,
    this.vibrance = 0,
    this.fade = 0,
    this.vignette = 0,
    this.sharpen = 0,
    this.lutId,
    this.lutStrength = 1,
  });

  static const ColorAdjustments neutral = ColorAdjustments();

  final double exposure;
  final double contrast;
  final double saturation;
  final double temperature;
  final double tint;
  final double highlights;
  final double shadows;
  final double vibrance;
  final double fade;
  final double vignette;
  final double sharpen;
  final String? lutId;
  final double lutStrength;

  bool get isNeutral =>
      exposure == 0 &&
      contrast == 0 &&
      saturation == 0 &&
      temperature == 0 &&
      tint == 0 &&
      highlights == 0 &&
      shadows == 0 &&
      vibrance == 0 &&
      fade == 0 &&
      vignette == 0 &&
      sharpen == 0 &&
      lutId == null &&
      lutStrength == 1;

  ColorAdjustments copyWith({
    double? exposure,
    double? contrast,
    double? saturation,
    double? temperature,
    double? tint,
    double? highlights,
    double? shadows,
    double? vibrance,
    double? fade,
    double? vignette,
    double? sharpen,
    String? lutId,
    bool clearLut = false,
    double? lutStrength,
  }) {
    return ColorAdjustments(
      exposure: exposure ?? this.exposure,
      contrast: contrast ?? this.contrast,
      saturation: saturation ?? this.saturation,
      temperature: temperature ?? this.temperature,
      tint: tint ?? this.tint,
      highlights: highlights ?? this.highlights,
      shadows: shadows ?? this.shadows,
      vibrance: vibrance ?? this.vibrance,
      fade: fade ?? this.fade,
      vignette: vignette ?? this.vignette,
      sharpen: sharpen ?? this.sharpen,
      lutId: clearLut ? null : (lutId ?? this.lutId),
      lutStrength: lutStrength ?? this.lutStrength,
    );
  }

  factory ColorAdjustments.fromJson(JsonMap json, {String path = 'color'}) {
    return ColorAdjustments(
      exposure: JsonRead.number(json, 'exposure', path, fallback: 0),
      contrast: JsonRead.number(json, 'contrast', path, fallback: 0),
      saturation: JsonRead.number(json, 'saturation', path, fallback: 0),
      temperature: JsonRead.number(json, 'temperature', path, fallback: 0),
      tint: JsonRead.number(json, 'tint', path, fallback: 0),
      highlights: JsonRead.number(json, 'highlights', path, fallback: 0),
      shadows: JsonRead.number(json, 'shadows', path, fallback: 0),
      vibrance: JsonRead.number(json, 'vibrance', path, fallback: 0),
      fade: JsonRead.number(json, 'fade', path, fallback: 0),
      vignette: JsonRead.number(json, 'vignette', path, fallback: 0),
      sharpen: JsonRead.number(json, 'sharpen', path, fallback: 0),
      lutId: JsonRead.stringOrNull(json, 'lutId', path),
      lutStrength: JsonRead.number(json, 'lutStrength', path, fallback: 1),
    );
  }

  JsonMap toJson() => {
    'exposure': exposure,
    'contrast': contrast,
    'saturation': saturation,
    'temperature': temperature,
    'tint': tint,
    'highlights': highlights,
    'shadows': shadows,
    'vibrance': vibrance,
    'fade': fade,
    'vignette': vignette,
    'sharpen': sharpen,
    'lutId': lutId,
    'lutStrength': lutStrength,
  };
}

/// How a title or caption is laid out inside the frame.
enum TextAlignment { start, center, end }

/// Style of a text clip (titles, lower thirds, captions). Colors are
/// `#RRGGBB` or `#AARRGGBB` hex strings.
class TextStyleSpec {
  const TextStyleSpec({
    this.fontFamily,
    this.fontSize = 28,
    this.fontWeight = 600,
    this.color = '#FFFFFFFF',
    this.backgroundColor,
    this.alignment = TextAlignment.center,
    this.lineHeight = 1.2,
    this.letterSpacing = 0,
    this.italic = false,
    this.underline = false,
    this.uppercase = false,
    this.strokeColor,
    this.strokeWidth = 0,
  });

  static const TextStyleSpec standard = TextStyleSpec();

  final String? fontFamily;
  final double fontSize;
  final int fontWeight;
  final String color;
  final String? backgroundColor;
  final TextAlignment alignment;
  final double lineHeight;
  final double letterSpacing;
  final bool italic;
  final bool underline;
  final bool uppercase;
  final String? strokeColor;
  final double strokeWidth;

  factory TextStyleSpec.fromJson(JsonMap json, {String path = 'textStyle'}) {
    return TextStyleSpec(
      fontFamily: JsonRead.stringOrNull(json, 'fontFamily', path),
      fontSize: JsonRead.number(json, 'fontSize', path, fallback: 28),
      fontWeight: JsonRead.integer(json, 'fontWeight', path, fallback: 600),
      color: JsonRead.stringOrNull(json, 'color', path) ?? '#FFFFFFFF',
      backgroundColor: JsonRead.stringOrNull(json, 'backgroundColor', path),
      alignment: JsonRead.enumByName(
        TextAlignment.values,
        JsonRead.stringOrNull(json, 'alignment', path) ?? TextAlignment.center.name,
        '$path.alignment',
      ),
      lineHeight: JsonRead.number(json, 'lineHeight', path, fallback: 1.2),
      letterSpacing: JsonRead.number(json, 'letterSpacing', path, fallback: 0),
      italic: JsonRead.boolean(json, 'italic', path, fallback: false),
      underline: JsonRead.boolean(json, 'underline', path, fallback: false),
      uppercase: JsonRead.boolean(json, 'uppercase', path, fallback: false),
      strokeColor: JsonRead.stringOrNull(json, 'strokeColor', path),
      strokeWidth: JsonRead.number(json, 'strokeWidth', path, fallback: 0),
    );
  }

  JsonMap toJson() => {
    'fontFamily': fontFamily,
    'fontSize': fontSize,
    'fontWeight': fontWeight,
    'color': color,
    'backgroundColor': backgroundColor,
    'alignment': alignment.name,
    'lineHeight': lineHeight,
    'letterSpacing': letterSpacing,
    'italic': italic,
    'underline': underline,
    'uppercase': uppercase,
    'strokeColor': strokeColor,
    'strokeWidth': strokeWidth,
  };
}

/// Where subtitles sit inside the frame.
enum SubtitlePosition { top, center, bottom }

/// Horizontal alignment of subtitle text.
enum SubtitleAlignment { left, center, right }

/// Style of rendered subtitles.
///
/// Colours use the `#AARRGGBB` form. [karaoke] switches on per-word highlight
/// from the cue's word timings; [karaokeHighlightColor] is the spoken colour.
class SubtitleStyleSpec {
  const SubtitleStyleSpec({
    this.fontFamily,
    this.fontSize = 22,
    this.fontWeight = 600,
    this.color = '#FFFFFFFF',
    this.outlineColor = '#FF000000',
    this.outlineWidth = 2,
    this.backgroundColor = '#99000000',
    this.backgroundBox = true,
    this.position = SubtitlePosition.bottom,
    this.alignment = SubtitleAlignment.center,
    this.marginVertical = 0.08,
    this.maxLines = 2,
    this.italic = false,
    this.shadow = 0,
    this.shadowColor = '#CC000000',
    this.karaoke = false,
    this.karaokeHighlightColor = '#FFFFD400',
  });

  static const SubtitleStyleSpec standard = SubtitleStyleSpec();

  /// Maximum number of text lines shown per subtitle cue.
  static const int maxAllowedLines = 10;

  final String? fontFamily;
  final double fontSize;
  final int fontWeight;
  final String color;
  final String outlineColor;
  final double outlineWidth;
  final String backgroundColor;

  /// Draws [backgroundColor] as a box behind the text.
  final bool backgroundBox;
  final SubtitlePosition position;
  final SubtitleAlignment alignment;

  /// Distance from the top or bottom frame edge as a fraction of frame height.
  final double marginVertical;
  final int maxLines;
  final bool italic;

  /// Shadow size in style pixels (0 = none).
  final double shadow;
  final String shadowColor;

  /// Highlights each word as it is spoken (see [karaokeHighlightColor]).
  final bool karaoke;
  final String karaokeHighlightColor;

  SubtitleStyleSpec copyWith({
    String? fontFamily,
    double? fontSize,
    int? fontWeight,
    String? color,
    String? outlineColor,
    double? outlineWidth,
    String? backgroundColor,
    bool? backgroundBox,
    SubtitlePosition? position,
    SubtitleAlignment? alignment,
    double? marginVertical,
    int? maxLines,
    bool? italic,
    double? shadow,
    String? shadowColor,
    bool? karaoke,
    String? karaokeHighlightColor,
  }) {
    return SubtitleStyleSpec(
      fontFamily: fontFamily ?? this.fontFamily,
      fontSize: fontSize ?? this.fontSize,
      fontWeight: fontWeight ?? this.fontWeight,
      color: color ?? this.color,
      outlineColor: outlineColor ?? this.outlineColor,
      outlineWidth: outlineWidth ?? this.outlineWidth,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      backgroundBox: backgroundBox ?? this.backgroundBox,
      position: position ?? this.position,
      alignment: alignment ?? this.alignment,
      marginVertical: marginVertical ?? this.marginVertical,
      maxLines: maxLines ?? this.maxLines,
      italic: italic ?? this.italic,
      shadow: shadow ?? this.shadow,
      shadowColor: shadowColor ?? this.shadowColor,
      karaoke: karaoke ?? this.karaoke,
      karaokeHighlightColor: karaokeHighlightColor ?? this.karaokeHighlightColor,
    );
  }

  factory SubtitleStyleSpec.fromJson(JsonMap json, {String path = 'subtitleStyle'}) {
    return SubtitleStyleSpec(
      fontFamily: JsonRead.stringOrNull(json, 'fontFamily', path),
      fontSize: JsonRead.number(json, 'fontSize', path, fallback: 22),
      fontWeight: JsonRead.integer(json, 'fontWeight', path, fallback: 600),
      color: JsonRead.stringOrNull(json, 'color', path) ?? '#FFFFFFFF',
      outlineColor: JsonRead.stringOrNull(json, 'outlineColor', path) ?? '#FF000000',
      outlineWidth: JsonRead.number(json, 'outlineWidth', path, fallback: 2),
      backgroundColor: JsonRead.stringOrNull(json, 'backgroundColor', path) ?? '#99000000',
      backgroundBox: JsonRead.boolean(json, 'backgroundBox', path, fallback: true),
      position: JsonRead.enumByName(
        SubtitlePosition.values,
        JsonRead.stringOrNull(json, 'position', path) ?? SubtitlePosition.bottom.name,
        '$path.position',
      ),
      alignment: JsonRead.enumByName(
        SubtitleAlignment.values,
        JsonRead.stringOrNull(json, 'alignment', path) ?? SubtitleAlignment.center.name,
        '$path.alignment',
      ),
      marginVertical: JsonRead.number(json, 'marginVertical', path, fallback: 0.08),
      maxLines: JsonRead.integer(json, 'maxLines', path, fallback: 2),
      italic: JsonRead.boolean(json, 'italic', path, fallback: false),
      shadow: JsonRead.number(json, 'shadow', path, fallback: 0),
      shadowColor: JsonRead.stringOrNull(json, 'shadowColor', path) ?? '#CC000000',
      karaoke: JsonRead.boolean(json, 'karaoke', path, fallback: false),
      karaokeHighlightColor: JsonRead.stringOrNull(json, 'karaokeHighlightColor', path) ?? '#FFFFD400',
    );
  }

  JsonMap toJson() => {
    'fontFamily': fontFamily,
    'fontSize': fontSize,
    'fontWeight': fontWeight,
    'color': color,
    'outlineColor': outlineColor,
    'outlineWidth': outlineWidth,
    'backgroundColor': backgroundColor,
    'backgroundBox': backgroundBox,
    'position': position.name,
    'alignment': alignment.name,
    'marginVertical': marginVertical,
    'maxLines': maxLines,
    'italic': italic,
    'shadow': shadow,
    'shadowColor': shadowColor,
    'karaoke': karaoke,
    'karaokeHighlightColor': karaokeHighlightColor,
  };
}

/// One item on a track.
///
/// Times use milliseconds everywhere. [startInSourceMs] is the in-point in the
/// source media; [timelineStartMs] is where the clip begins on the timeline.
/// [durationMs] is measured in source time, so the time the clip occupies on
/// the timeline is `durationMs / speed`.
class TimelineClip {
  const TimelineClip({
    required this.id,
    this.sourceRef,
    this.label,
    this.startInSourceMs = 0,
    this.timelineStartMs = 0,
    required this.durationMs,
    this.speed = 1,
    this.volume = 1,
    this.opacity = 1,
    this.enabled = true,
    this.transform = ClipTransform.identity,
    this.keyframes = const [],
    this.effects = const [],
    this.color,
    this.textStyle,
    this.subtitleStyle,
    this.extensions = const {},
  });

  final String id;

  /// Id of the [MediaSource] this clip plays. Null for generated content such
  /// as text, subtitles, effects or (later) AI-generated clips.
  final String? sourceRef;
  final String? label;
  final int startInSourceMs;
  final int timelineStartMs;
  final int durationMs;

  /// Playback speed multiplier. `2` plays twice as fast; `0.5` is slow motion.
  final double speed;
  final double volume;
  final double opacity;
  final bool enabled;
  final ClipTransform transform;
  final List<Keyframe> keyframes;
  final List<EffectInstance> effects;
  final ColorAdjustments? color;
  final TextStyleSpec? textStyle;
  final SubtitleStyleSpec? subtitleStyle;

  /// Free-form data reserved for later phases.
  final JsonMap extensions;

  /// Time the clip occupies on the timeline.
  int get timelineDurationMs => speed <= 0 ? 0 : (durationMs / speed).round();

  /// Timeline position where the clip ends.
  int get timelineEndMs => timelineStartMs + timelineDurationMs;

  bool get isVisible => enabled && opacity > 0;

  TimelineClip copyWith({
    String? sourceRef,
    bool clearSourceRef = false,
    String? label,
    bool clearLabel = false,
    int? startInSourceMs,
    int? timelineStartMs,
    int? durationMs,
    double? speed,
    double? volume,
    double? opacity,
    bool? enabled,
    ClipTransform? transform,
    List<Keyframe>? keyframes,
    List<EffectInstance>? effects,
    ColorAdjustments? color,
    bool clearColor = false,
    TextStyleSpec? textStyle,
    bool clearTextStyle = false,
    SubtitleStyleSpec? subtitleStyle,
    bool clearSubtitleStyle = false,
    JsonMap? extensions,
  }) {
    return TimelineClip(
      id: id,
      sourceRef: clearSourceRef ? null : (sourceRef ?? this.sourceRef),
      label: clearLabel ? null : (label ?? this.label),
      startInSourceMs: startInSourceMs ?? this.startInSourceMs,
      timelineStartMs: timelineStartMs ?? this.timelineStartMs,
      durationMs: durationMs ?? this.durationMs,
      speed: speed ?? this.speed,
      volume: volume ?? this.volume,
      opacity: opacity ?? this.opacity,
      enabled: enabled ?? this.enabled,
      transform: transform ?? this.transform,
      keyframes: keyframes ?? this.keyframes,
      effects: effects ?? this.effects,
      color: clearColor ? null : (color ?? this.color),
      textStyle: clearTextStyle ? null : (textStyle ?? this.textStyle),
      subtitleStyle: clearSubtitleStyle ? null : (subtitleStyle ?? this.subtitleStyle),
      extensions: extensions ?? this.extensions,
    );
  }

  factory TimelineClip.fromJson(JsonMap json, {String path = 'clip'}) {
    final keyframesRaw = JsonRead.list(json, 'keyframes', path, required: false);
    final effectsRaw = JsonRead.list(json, 'effects', path, required: false);
    final colorRaw = JsonRead.optionalMap(json, 'color', path);
    final textRaw = JsonRead.optionalMap(json, 'textStyle', path);
    final subtitleRaw = JsonRead.optionalMap(json, 'subtitleStyle', path);
    final transformRaw = JsonRead.optionalMap(json, 'transform', path);

    return TimelineClip(
      id: JsonRead.string(json, 'id', path),
      sourceRef: JsonRead.stringOrNull(json, 'sourceRef', path),
      label: JsonRead.stringOrNull(json, 'label', path),
      startInSourceMs: JsonRead.integer(json, 'startInSourceMs', path, fallback: 0),
      timelineStartMs: JsonRead.integer(json, 'timelineStartMs', path, fallback: 0),
      durationMs: JsonRead.integer(json, 'durationMs', path),
      speed: JsonRead.number(json, 'speed', path, fallback: 1),
      volume: JsonRead.number(json, 'volume', path, fallback: 1),
      opacity: JsonRead.number(json, 'opacity', path, fallback: 1),
      enabled: JsonRead.boolean(json, 'enabled', path, fallback: true),
      transform: transformRaw.isEmpty
          ? ClipTransform.identity
          : ClipTransform.fromJson(transformRaw, path: '$path.transform'),
      keyframes: [
        for (var i = 0; i < keyframesRaw.length; i++)
          Keyframe.fromJson(
            JsonRead.asMap(keyframesRaw[i], '$path.keyframes[$i]'),
            path: '$path.keyframes[$i]',
          ),
      ],
      effects: [
        for (var i = 0; i < effectsRaw.length; i++)
          EffectInstance.fromJson(
            JsonRead.asMap(effectsRaw[i], '$path.effects[$i]'),
            path: '$path.effects[$i]',
          ),
      ],
      color: colorRaw.isEmpty ? null : ColorAdjustments.fromJson(colorRaw, path: '$path.color'),
      textStyle: textRaw.isEmpty ? null : TextStyleSpec.fromJson(textRaw, path: '$path.textStyle'),
      subtitleStyle: subtitleRaw.isEmpty
          ? null
          : SubtitleStyleSpec.fromJson(subtitleRaw, path: '$path.subtitleStyle'),
      extensions: JsonRead.custom(json, 'extensions', path),
    );
  }

  JsonMap toJson() => {
    'id': id,
    'sourceRef': sourceRef,
    'label': label,
    'startInSourceMs': startInSourceMs,
    'timelineStartMs': timelineStartMs,
    'durationMs': durationMs,
    'speed': speed,
    'volume': volume,
    'opacity': opacity,
    'enabled': enabled,
    'transform': transform.toJson(),
    'keyframes': [for (final k in keyframes) k.toJson()],
    'effects': [for (final e in effects) e.toJson()],
    'color': color?.toJson(),
    'textStyle': textStyle?.toJson(),
    'subtitleStyle': subtitleStyle?.toJson(),
    'extensions': deepCopyJsonMap(extensions),
  };
}

/// One layer of the timeline. The order of tracks in the project is the order
/// of layers; the renderer of a later phase decides which one is on top.
class TimelineTrack {
  const TimelineTrack({
    required this.id,
    required this.type,
    required this.name,
    this.enabled = true,
    this.locked = false,
    this.muted = false,
    this.solo = false,
    this.volume = 1,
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
  final bool enabled;
  final bool locked;
  final bool muted;
  final bool solo;

  /// Track gain. Clips multiply their own volume with this value.
  final double volume;

  /// Preferred row height in the timeline editor. Null lets the editor choose.
  final double? height;
  final List<TimelineClip> clips;
  final List<EffectInstance> effects;
  final List<TransitionInstance> transitions;

  /// Track-level keyframes. Their time is relative to the timeline start.
  final List<Keyframe> keyframes;

  /// Free-form data reserved for later phases.
  final JsonMap extensions;

  /// End of the last clip on this track, in milliseconds.
  int get durationMs {
    var result = 0;
    for (final clip in clips) {
      result = math.max(result, clip.timelineEndMs);
    }
    return result;
  }

  TimelineClip? clipById(String clipId) {
    for (final clip in clips) {
      if (clip.id == clipId) return clip;
    }
    return null;
  }

  TimelineTrack copyWith({
    String? name,
    bool? enabled,
    bool? locked,
    bool? muted,
    bool? solo,
    double? volume,
    double? height,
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
      enabled: enabled ?? this.enabled,
      locked: locked ?? this.locked,
      muted: muted ?? this.muted,
      solo: solo ?? this.solo,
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
    final typeName = JsonRead.string(json, 'type', path);
    final clipsRaw = JsonRead.list(json, 'clips', path, required: false);
    final effectsRaw = JsonRead.list(json, 'effects', path, required: false);
    final transitionsRaw = JsonRead.list(json, 'transitions', path, required: false);
    final keyframesRaw = JsonRead.list(json, 'keyframes', path, required: false);

    return TimelineTrack(
      id: JsonRead.string(json, 'id', path),
      type: JsonRead.enumByName(TrackType.values, typeName, '$path.type'),
      name: JsonRead.string(json, 'name', path),
      enabled: JsonRead.boolean(json, 'enabled', path, fallback: true),
      locked: JsonRead.boolean(json, 'locked', path, fallback: false),
      muted: JsonRead.boolean(json, 'muted', path, fallback: false),
      solo: JsonRead.boolean(json, 'solo', path, fallback: false),
      volume: JsonRead.number(json, 'volume', path, fallback: 1),
      height: JsonRead.numberOrNull(json, 'height', path),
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
      extensions: JsonRead.custom(json, 'extensions', path),
    );
  }

  JsonMap toJson() => {
    'id': id,
    'type': type.name,
    'name': name,
    'enabled': enabled,
    'locked': locked,
    'muted': muted,
    'solo': solo,
    'volume': volume,
    'height': height,
    'clips': [for (final c in clips) c.toJson()],
    'effects': [for (final e in effects) e.toJson()],
    'transitions': [for (final t in transitions) t.toJson()],
    'keyframes': [for (final k in keyframes) k.toJson()],
    'extensions': deepCopyJsonMap(extensions),
  };
}
