import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/features/effects/domain/effect_catalog.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Applies the live-preview part of [effects] to [child].
///
/// Preview runs: blur (Gaussian blur), vignette (dark radial overlay), light
/// leak (warm gradient overlay) and mask (circle / rectangle clip, hard edge;
/// the feather is export-only). Sharpen, film grain, glitch, chromatic
/// aberration and speed ramp are not drawn live; the preview marks them as
/// simplified and the export applies the exact FFmpeg filter.
Widget applyPreviewEffects(Widget child, List<EffectInstance> effects) {
  var result = child;
  for (final effect in effects) {
    if (!effect.enabled) continue;
    switch (effect.effectType) {
      case 'blur':
        final radius = effectNumber(effect, 'radius', 6, 0.5, 40);
        result = ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: radius, sigmaY: radius, tileMode: TileMode.clamp),
          child: result,
        );
      case 'vignette':
        final strength = effectNumber(effect, 'strength', 0.5, 0.05, 1);
        result = Stack(
          fit: StackFit.passthrough,
          children: [
            result,
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      radius: 0.95,
                      colors: [Colors.transparent, Colors.black.withValues(alpha: (strength * 0.85).clamp(0.0, 0.85))],
                      stops: const [0.45, 1.0],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      case 'lightLeak':
        final intensity = effectNumber(effect, 'intensity', 0.5, 0.05, 1);
        result = Stack(
          fit: StackFit.passthrough,
          children: [
            result,
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        const Color(0xFFFFB25A).withValues(alpha: (0.55 * intensity).clamp(0.0, 0.6)),
                        Colors.transparent,
                        const Color(0xFFFF7A3A).withValues(alpha: (0.35 * intensity).clamp(0.0, 0.45)),
                      ],
                      stops: const [0.0, 0.55, 1.0],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      case 'mask':
        final shape = effectChoice(effect, 'shape', const ['circle', 'rectangle'], 'circle');
        result = ClipPath(
          clipper: _MaskClipper(circle: shape != 'rectangle'),
          child: result,
        );
    }
  }
  return result;
}

class _MaskClipper extends CustomClipper<Path> {
  _MaskClipper({required this.circle});

  final bool circle;

  @override
  Path getClip(Size size) {
    if (circle) {
      final radius = math.min(size.width, size.height) * 0.48;
      return Path()..addOval(Rect.fromCircle(center: Offset(size.width / 2, size.height / 2), radius: radius));
    }
    return Path()..addRect(Offset.zero & size);
  }

  @override
  bool shouldReclip(covariant _MaskClipper oldClipper) => oldClipper.circle != circle;
}
