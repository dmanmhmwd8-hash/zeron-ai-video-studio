import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/audio/application/audio_filters.dart' show formatNumber;
import 'package:zeron_ai_video_studio/features/effects/domain/effect_catalog.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Result of turning the effects of one clip into FFmpeg filters.
class ClipEffectChain {
  const ClipEffectChain({
    required this.filters,
    required this.speedRampSetpts,
    required this.hasSpeedRamp,
    required this.warnings,
    this.rampStartSpeed,
    this.rampEndSpeed,
  });

  /// Filters that run after the clip is scaled to the canvas (blur, mask, ...).
  final List<String> filters;

  /// `setpts` expression of a speed ramp, applied to source time before `fps`.
  final String? speedRampSetpts;
  final bool hasSpeedRamp;
  final List<String> warnings;

  /// Speeds of the first enabled speed ramp (null when there is none).
  final double? rampStartSpeed;
  final double? rampEndSpeed;

  bool get isEmpty => filters.isEmpty && speedRampSetpts == null;
}

/// Builds the FFmpeg filters for the enabled [effects] of one visual clip.
///
/// Regular effects map to real FFmpeg filters:
/// * `blur` -> `gblur=sigma=<radius>`
/// * `sharpen` -> `unsharp=5:5:<amount>:5:5:0`
/// * `vignette` -> `vignette=angle=<angle>`
/// * `filmGrain` -> `noise=alls=<strength>:allf=t+u`
/// * `glitch` -> `rgbashift` + `noise`
/// * `chromaticAberration` -> `rgbashift=rh=<shift>:bh=-<shift>`
/// * `lightLeak` -> warm `colorbalance` wash with lifted brightness
/// * `mask` -> `geq` alpha mask (circle or rectangle) with feather
///
/// `speedRamp` is special: it returns a `setpts` expression ([speedRampSetpts])
/// that remaps source time so the clip starts at `startSpeed` and ends at
/// `endSpeed`, while the clip keeps its timeline slot. The export trims the
/// result to the clip's timeline duration. The first enabled speed ramp wins.
ClipEffectChain buildClipEffectChain(
  List<EffectInstance> effects, {
  required int sourceDurationMs,
  required double speed,
  required int timelineDurationMs,
}) {
  final filters = <String>[];
  final warnings = <String>[];
  String? rampSetpts;
  var hasRamp = false;
  double? rampStart;
  double? rampEnd;
  for (final effect in effects) {
    if (!effect.enabled) continue;
    if (effect.startMs != null || effect.endMs != null) {
      warnings.add('Effect "${effect.effectType}" has a time range; the export applies it to the whole clip.');
    }
    switch (effect.effectType) {
      case 'blur':
        final radius = effectNumber(effect, 'radius', 6, 0.5, 60);
        filters.add('gblur=sigma=${formatNumber(radius, digits: 2)}');
      case 'sharpen':
        final amount = effectNumber(effect, 'amount', 0.5, 0, 3);
        filters.add('unsharp=5:5:${formatNumber(amount, digits: 3)}:5:5:0');
      case 'vignette':
        final strength = effectNumber(effect, 'strength', 0.5, 0.05, 1);
        final angle = (math.pi / 4 * strength).clamp(0.05, 1.4).toDouble();
        filters.add('vignette=angle=${formatNumber(angle, digits: 4)}');
      case 'filmGrain':
        final strength = effectNumber(effect, 'strength', 14, 1, 100);
        filters.add('noise=alls=${formatNumber(strength, digits: 1)}:allf=t+u');
      case 'glitch':
        final strength = effectNumber(effect, 'strength', 0.5, 0.05, 1);
        final shift = (1 + strength * 12).round();
        final noise = (strength * 45).clamp(4, 60).toDouble();
        filters.add(
          'rgbashift=rh=$shift:bh=${-shift}:rv=${(shift / 2).round()}:bv=${-(shift / 2).round()},'
          'noise=alls=${formatNumber(noise, digits: 1)}:allf=t',
        );
      case 'chromaticAberration':
        final shift = effectNumber(effect, 'shift', 4, 0.5, 40).round();
        filters.add('rgbashift=rh=$shift:bh=${-shift}');
      case 'lightLeak':
        final i = effectNumber(effect, 'intensity', 0.5, 0.05, 1);
        filters.add(
          'colorbalance=rs=${formatNumber(0.35 * i)}:gs=${formatNumber(0.18 * i)}:bs=${formatNumber(-0.25 * i)}'
          ':rm=${formatNumber(0.25 * i)}:gm=${formatNumber(0.12 * i)}:bm=${formatNumber(-0.18 * i)}'
          ':rh=${formatNumber(0.2 * i)}:gh=${formatNumber(0.08 * i)}:bh=${formatNumber(-0.12 * i)},'
          'eq=brightness=${formatNumber(0.05 * i)}:saturation=${formatNumber(1 + 0.15 * i)}',
        );
      case 'mask':
        final shape = effectChoice(effect, 'shape', const ['circle', 'rectangle'], 'circle');
        final feather = effectNumber(effect, 'feather', 0.08, 0.001, 0.5);
        final f = formatNumber(feather.clamp(0.001, 0.5), digits: 4);
        final alpha = shape == 'rectangle'
            ? 'alpha(X,Y)*clip(min(X,W-1-X)/max(1,min(W,H)*$f),0,1)*clip(min(Y,H-1-Y)/max(1,min(W,H)*$f),0,1)'
            : 'alpha(X,Y)*clip((min(W,H)*0.48-hypot(X-W/2,Y-H/2))/max(1,min(W,H)*$f),0,1)';
        filters.add("geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='$alpha'");
      case 'speedRamp':
        if (hasRamp) break;
        final s0 = effectNumber(effect, 'startSpeed', 0.5, 0.1, 8);
        final s1 = effectNumber(effect, 'endSpeed', 2, 0.1, 8);
        final spanS = math.max(0.04, (sourceDurationMs / 1000.0).clamp(0.04, 3600.0).toDouble());
        rampSetpts = speedRampSetpts(startSpeed: s0, endSpeed: s1, sourceSpanSeconds: spanS);
        rampStart = s0;
        rampEnd = s1;
        hasRamp = true;
      default:
        warnings.add('Effect "${effect.effectType}" is not supported by the export and was skipped.');
    }
  }
  return ClipEffectChain(
    filters: filters,
    speedRampSetpts: rampSetpts,
    hasSpeedRamp: hasRamp,
    warnings: warnings,
    rampStartSpeed: rampStart,
    rampEndSpeed: rampEnd,
  );
}

/// `setpts` expression for a linear speed ramp over a source span of
/// [sourceSpanSeconds] seconds.
///
/// With speed `s(p) = s0 + (s1 - s0) * p / S` at source time `p`, the output
/// time is the integral of `1 / s(p)`:
///
///   `T(p) = (S / (s1 - s0)) * ln(s(p) / s0)`   when `s1 != s0`,
///   `T(p) = p / s0`                            when `s1 == s0`.
///
/// The expression uses `PTS` after `setpts=PTS-STARTPTS`, so `PTS` is `p`.
String speedRampSetpts({
  required double startSpeed,
  required double endSpeed,
  required double sourceSpanSeconds,
}) {
  final s0 = startSpeed;
  final s1 = endSpeed;
  final span = formatNumber(sourceSpanSeconds, digits: 4);
  if ((s1 - s0).abs() < 0.001) {
    return 'setpts=(PTS-STARTPTS)/${formatNumber(s0)}';
  }
  final diff = formatNumber(s1 - s0, digits: 4);
  final s0s = formatNumber(s0, digits: 4);
  return "setpts='($span/$diff)*log(($s0s+($diff)*(PTS-STARTPTS)/$span)/$s0s)'";
}
