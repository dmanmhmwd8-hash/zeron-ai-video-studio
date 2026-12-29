import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Property names stored in [Keyframe.property]. The preview and the export
/// both read values through this file, so they always agree.
class KeyframeProperties {
  static const String positionX = 'positionX';
  static const String positionY = 'positionY';
  static const String scaleX = 'scaleX';
  static const String scaleY = 'scaleY';
  static const String rotation = 'rotation';
  static const String opacity = 'opacity';
  static const String volume = 'volume';
  static const String exposure = 'exposure';
  static const String contrast = 'contrast';
  static const String saturation = 'saturation';
  static const String temperature = 'temperature';
  static const String tint = 'tint';
  static const String highlights = 'highlights';
  static const String shadows = 'shadows';
  static const String vibrance = 'vibrance';
  static const String fade = 'fade';
  static const String vignette = 'vignette';
  static const String sharpen = 'sharpen';

  /// Transform, opacity and volume properties: available on every clip.
  static const List<String> common = [
    opacity,
    volume,
    positionX,
    positionY,
    scaleX,
    scaleY,
    rotation,
  ];

  /// Colour properties: available on visual clips.
  static const List<String> color = [
    exposure,
    contrast,
    saturation,
    temperature,
    tint,
    highlights,
    shadows,
    vibrance,
    fade,
    vignette,
    sharpen,
  ];

  static const Map<String, double> minValue = {
    opacity: 0,
    volume: 0,
    positionX: -1,
    positionY: -1,
    scaleX: 0.05,
    scaleY: 0.05,
    rotation: -360,
    exposure: -1,
    contrast: -1,
    saturation: -1,
    temperature: -1,
    tint: -1,
    highlights: -1,
    shadows: -1,
    vibrance: -1,
    fade: 0,
    vignette: 0,
    sharpen: 0,
  };

  static const Map<String, double> maxValue = {
    opacity: 1,
    volume: 2,
    positionX: 1,
    positionY: 1,
    scaleX: 8,
    scaleY: 8,
    rotation: 360,
    exposure: 1,
    contrast: 1,
    saturation: 1,
    temperature: 1,
    tint: 1,
    highlights: 1,
    shadows: 1,
    vibrance: 1,
    fade: 1,
    vignette: 1,
    sharpen: 1,
  };

  static bool isKnown(String property) => minValue.containsKey(property);
}

/// Maps a normalized progress `t` (0..1) through an interpolation curve.
///
/// * `linear`: `t`
/// * `step`: `0` (the previous keyframe holds until the next one)
/// * `easeIn`: quadratic ease in, `easeOut`: quadratic ease out,
///   `easeInOut`: quadratic ease in-out
/// * `bezier`: cubic Bezier with the four control points
///   `[x1, y1, x2, y2]` (CSS `cubic-bezier` convention)
double applyKeyframeCurve(
  double t,
  KeyframeInterpolation interpolation, {
  List<double> bezier = Keyframe.defaultBezier,
}) {
  final x = t.isFinite ? t.clamp(0.0, 1.0).toDouble() : 0.0;
  switch (interpolation) {
    case KeyframeInterpolation.linear:
      return x;
    case KeyframeInterpolation.step:
      return 0.0;
    case KeyframeInterpolation.easeIn:
      return x * x;
    case KeyframeInterpolation.easeOut:
      final inv = 1 - x;
      return 1 - inv * inv;
    case KeyframeInterpolation.easeInOut:
      if (x < 0.5) return 2 * x * x;
      final inv = -2 * x + 2;
      return 1 - (inv * inv) / 2;
    case KeyframeInterpolation.bezier:
      return _cubicBezier(x, bezier);
  }
}

double _cubicBezier(double x, List<double> bezier) {
  if (bezier.length != 4) return x;
  final x1 = bezier[0].clamp(0.0, 1.0).toDouble();
  final y1 = bezier[1];
  final x2 = bezier[2].clamp(0.0, 1.0).toDouble();
  final y2 = bezier[3];
  double curveX(double u) {
    final v = 1 - u;
    return 3 * v * v * u * x1 + 3 * v * u * u * x2 + u * u * u;
  }

  double curveY(double u) {
    final v = 1 - u;
    return 3 * v * v * u * y1 + 3 * v * u * u * y2 + u * u * u;
  }

  // Bisection on the parameter: curveX is monotonic for x1, x2 in 0..1.
  var lo = 0.0;
  var hi = 1.0;
  for (var i = 0; i < 32; i++) {
    final mid = (lo + hi) / 2;
    if (curveX(mid) < x) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return curveY((lo + hi) / 2).clamp(0.0, 1.0).toDouble();
}

/// Keyframes of one property on one clip, sorted by time.
List<Keyframe> keyframesForProperty(List<Keyframe> keyframes, String property) {
  final list = [
    for (final k in keyframes)
      if (k.property == property) k,
  ];
  list.sort((a, b) {
    final byTime = a.timeMs.compareTo(b.timeMs);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });
  return list;
}

/// Value of one animated property at clip-local time [localMs].
///
/// * No keyframe for [property]: [fallback].
/// * Before the first keyframe: the first value.
/// * At or after the last keyframe: the last value.
/// * Between two keyframes: the first value plus the interpolated delta. The
///   interpolation of the *earlier* keyframe drives the segment.
double evaluateKeyframes(
  List<Keyframe> keyframes,
  String property,
  int localMs, {
  required double fallback,
}) {
  final list = keyframesForProperty(keyframes, property);
  if (list.isEmpty) return fallback;
  if (localMs <= list.first.timeMs) return list.first.value;
  if (localMs >= list.last.timeMs) return list.last.value;
  for (var i = 0; i < list.length - 1; i++) {
    final a = list[i];
    final b = list[i + 1];
    if (localMs >= a.timeMs && localMs < b.timeMs) {
      final span = b.timeMs - a.timeMs;
      if (span <= 0) return b.value;
      final x = (localMs - a.timeMs) / span;
      final curve = applyKeyframeCurve(x, a.interpolation, bezier: a.bezier);
      return a.value + (b.value - a.value) * curve;
    }
  }
  return list.last.value;
}

/// Transform of [clip] at clip-local time [localMs]: the clip's own transform
/// with the keyframed `positionX`, `positionY`, `scaleX`, `scaleY` and
/// `rotation` applied on top.
ClipTransform resolvedTransformAt(TimelineClip clip, int localMs) {
  final base = clip.transform;
  if (clip.keyframes.isEmpty) return base;
  final kfs = clip.keyframes;
  return base.copyWith(
    positionX: evaluateKeyframes(
      kfs,
      KeyframeProperties.positionX,
      localMs,
      fallback: base.positionX,
    ),
    positionY: evaluateKeyframes(
      kfs,
      KeyframeProperties.positionY,
      localMs,
      fallback: base.positionY,
    ),
    scaleX: evaluateKeyframes(
      kfs,
      KeyframeProperties.scaleX,
      localMs,
      fallback: base.scaleX,
    ),
    scaleY: evaluateKeyframes(
      kfs,
      KeyframeProperties.scaleY,
      localMs,
      fallback: base.scaleY,
    ),
    rotationDeg: evaluateKeyframes(
      kfs,
      KeyframeProperties.rotation,
      localMs,
      fallback: base.rotationDeg,
    ),
  );
}

/// Opacity of [clip] at clip-local time [localMs], 0..1.
double resolvedOpacityAt(TimelineClip clip, int localMs) {
  final value = evaluateKeyframes(
    clip.keyframes,
    KeyframeProperties.opacity,
    localMs,
    fallback: clip.opacity,
  );
  return value.clamp(0.0, 1.0).toDouble();
}

/// Volume of [clip] at clip-local time [localMs], 0..2.
double resolvedVolumeAt(TimelineClip clip, int localMs) {
  final value = evaluateKeyframes(
    clip.keyframes,
    KeyframeProperties.volume,
    localMs,
    fallback: clip.volume,
  );
  return value.clamp(0.0, 2.0).toDouble();
}

/// Colour adjustments of [clip] at clip-local time [localMs]. Keyframes for a
/// colour property replace the static value; every other field stays as set.
ColorAdjustments? resolvedColorAt(TimelineClip clip, int localMs) {
  final base = clip.color;
  final kfs = clip.keyframes;
  if (kfs.isEmpty) return base;
  var hasColorKeyframe = false;
  for (final k in kfs) {
    if (KeyframeProperties.color.contains(k.property)) {
      hasColorKeyframe = true;
      break;
    }
  }
  if (!hasColorKeyframe && base == null) return null;
  final b = base ?? const ColorAdjustments();
  double pick(String property, double fallback) =>
      evaluateKeyframes(kfs, property, localMs, fallback: fallback);
  return b.copyWith(
    exposure: pick(KeyframeProperties.exposure, b.exposure),
    contrast: pick(KeyframeProperties.contrast, b.contrast),
    saturation: pick(KeyframeProperties.saturation, b.saturation),
    temperature: pick(KeyframeProperties.temperature, b.temperature),
    tint: pick(KeyframeProperties.tint, b.tint),
    highlights: pick(KeyframeProperties.highlights, b.highlights),
    shadows: pick(KeyframeProperties.shadows, b.shadows),
    vibrance: pick(KeyframeProperties.vibrance, b.vibrance),
    fade: pick(KeyframeProperties.fade, b.fade),
    vignette: pick(KeyframeProperties.vignette, b.vignette),
    sharpen: pick(KeyframeProperties.sharpen, b.sharpen),
  );
}

/// Static value of one property on a clip (used when the user adds the first
/// keyframe for that property at the playhead).
double staticPropertyValue(TimelineClip clip, String property) {
  switch (property) {
    case KeyframeProperties.opacity:
      return clip.opacity;
    case KeyframeProperties.volume:
      return clip.volume;
    case KeyframeProperties.positionX:
      return clip.transform.positionX;
    case KeyframeProperties.positionY:
      return clip.transform.positionY;
    case KeyframeProperties.scaleX:
      return clip.transform.scaleX;
    case KeyframeProperties.scaleY:
      return clip.transform.scaleY;
    case KeyframeProperties.rotation:
      return clip.transform.rotationDeg;
  }
  final c = clip.color ?? const ColorAdjustments();
  return switch (property) {
    KeyframeProperties.exposure => c.exposure,
    KeyframeProperties.contrast => c.contrast,
    KeyframeProperties.saturation => c.saturation,
    KeyframeProperties.temperature => c.temperature,
    KeyframeProperties.tint => c.tint,
    KeyframeProperties.highlights => c.highlights,
    KeyframeProperties.shadows => c.shadows,
    KeyframeProperties.vibrance => c.vibrance,
    KeyframeProperties.fade => c.fade,
    KeyframeProperties.vignette => c.vignette,
    KeyframeProperties.sharpen => c.sharpen,
    _ => 0,
  };
}

/// Adds or replaces the keyframe of [property] at [timeMs] on [clip].
List<Keyframe> upsertKeyframeOnClip(
  TimelineClip clip, {
  required String newId,
  required String property,
  required int timeMs,
  double? value,
  KeyframeInterpolation? interpolation,
}) {
  final v =
      value ??
      evaluateKeyframes(
        clip.keyframes,
        property,
        timeMs,
        fallback: staticPropertyValue(clip, property),
      );
  final list = [
    for (final k in clip.keyframes)
      if (!(k.property == property && k.timeMs == timeMs)) k,
  ];
  final existing = keyframesForProperty(clip.keyframes, property);
  final interp =
      interpolation ??
      (existing.isEmpty
          ? KeyframeInterpolation.linear
          : existing.first.interpolation);
  list.add(
    Keyframe(
      id: newId,
      timeMs: timeMs.clamp(0, math.max(0, clip.timelineDurationMs - 1)).toInt(),
      property: property,
      value: v,
      interpolation: interp,
    ),
  );
  list.sort((a, b) => a.timeMs.compareTo(b.timeMs));
  return list;
}

/// Moves the keyframe [keyframeId] to [newTimeMs] (clamped into the clip).
List<Keyframe> moveKeyframeOnClip(
  TimelineClip clip,
  String keyframeId,
  int newTimeMs,
) {
  final maxTime = math.max(0, clip.timelineDurationMs - 1);
  return [
    for (final k in clip.keyframes)
      if (k.id == keyframeId)
        k.copyWith(timeMs: newTimeMs.clamp(0, maxTime).toInt())
      else
        k,
  ]..sort((a, b) => a.timeMs.compareTo(b.timeMs));
}
