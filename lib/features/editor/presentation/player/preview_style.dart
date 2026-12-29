import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// True when [color] has adjustments that the live preview does not show
/// (they are rendered by the export only).
bool hasExportOnlyColor(ColorAdjustments? color) {
  if (color == null) return false;
  return color.highlights != 0 ||
      color.shadows != 0 ||
      color.vibrance != 0 ||
      color.fade != 0 ||
      color.sharpen != 0 ||
      color.vignette != 0 ||
      color.lutId != null;
}

/// A 4x5 colour matrix for the cheap part of [color]: exposure (as a gain),
/// contrast, saturation, temperature and tint. Returns null when the colour
/// is neutral. Sharpen, vignette, highlights, shadows, vibrance and fade are
/// export-only and are reported by [hasExportOnlyColor].
List<double>? previewColorMatrix(ColorAdjustments? color) {
  if (color == null) return null;
  if (color.exposure == 0 && color.contrast == 0 && color.saturation == 0 && color.temperature == 0 && color.tint == 0) {
    return null;
  }
  // Saturation matrix (Rec. 709 luma weights).
  final s = (1 + color.saturation).clamp(0.0, 2.0);
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
  // Contrast around mid grey, plus exposure gain.
  final c = (1 + color.contrast * 0.8).clamp(0.1, 2.5);
  final gain = (1 + color.exposure * 0.6).clamp(0.2, 2.5) * c;
  final offset = 0.5 * (1 - c) * 255.0;
  // Temperature: warm = more red, less blue. Tint: more green when negative.
  final rr = gain * (1 + color.temperature * 0.15);
  final gg = gain * (1 - color.tint * 0.10);
  final bb = gain * (1 - color.temperature * 0.15);
  return [
    (sr + s) * rr, sg * rr, sb * rr, 0, offset,
    sr * gg, (sg + s) * gg, sb * gg, 0, offset,
    sr * bb, sg * bb, (sb + s) * bb, 0, offset,
    0, 0, 0, 1, 0,
  ];
}

/// Wraps [child] with the preview colour filter for [color], if any.
Widget applyPreviewColor(Widget child, ColorAdjustments? color) {
  final matrix = previewColorMatrix(color);
  if (matrix == null) return child;
  return ColorFiltered(colorFilter: ColorFilter.matrix(matrix), child: child);
}
