import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/render/render_plan.dart';

/// Rasterizes a text or subtitle layer into a transparent PNG of the export
/// canvas size. It uses the Flutter text engine, so the fonts and the Arabic
/// shaping match what the user saw in the preview.
typedef TextRasterizer = Future<Uint8List> Function(
  PlanVisualLayer layer,
  int width,
  int height,
);

bool _containsArabic(String text) {
  for (final rune in text.runes) {
    if (rune >= 0x0600 && rune <= 0x06FF) return true;
  }
  return false;
}

Color? _parseHexColor(String? raw) {
  if (raw == null) return null;
  var hex = raw.trim();
  if (hex.startsWith('#')) hex = hex.substring(1);
  if (hex.length == 6) hex = 'FF$hex';
  if (hex.length == 8) {
    final value = int.tryParse(hex, radix: 16);
    if (value != null) return Color(value);
  }
  if (hex.length == 3) {
    final r = hex[0] * 2;
    final g = hex[1] * 2;
    final b = hex[2] * 2;
    final value = int.tryParse('FF$r$g$b', radix: 16);
    if (value != null) return Color(value);
  }
  return null;
}

FontWeight _weight(int value) {
  final index = ((value ~/ 100) - 1).clamp(0, 8);
  return FontWeight.values[index];
}

/// Default rasterizer: draws [layer]'s text on a transparent canvas-sized PNG.
Future<Uint8List> rasterizeTextLayerPng(
  PlanVisualLayer layer,
  int width,
  int height,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );
  final raw = layer.text ?? '';
  final scale = height / 720.0;
  final sub = layer.subtitleStyle;
  final spec = layer.textStyle;
  final w = width.toDouble();
  final hpx = height.toDouble();

  final text = spec != null && spec.uppercase ? raw.toUpperCase() : raw;
  final fontSize = ((spec?.fontSize ?? sub?.fontSize ?? 28) * scale)
      .clamp(10.0, 400.0)
      .toDouble();
  final color =
      _parseHexColor(spec?.color ?? sub?.color) ?? const Color(0xFFFFFFFF);
  final background = spec?.backgroundColor != null
      ? _parseHexColor(spec?.backgroundColor)
      : _parseHexColor(sub?.backgroundColor);
  final outline = spec?.strokeColor != null && spec!.strokeWidth > 0
      ? _parseHexColor(spec.strokeColor)
      : (sub != null && sub.outlineWidth > 0
            ? _parseHexColor(sub.outlineColor)
            : null);
  final outlineWidth = spec != null
      ? spec.strokeWidth * scale
      : (sub?.outlineWidth ?? 0) * scale;
  final fontWeight = _weight(spec?.fontWeight ?? sub?.fontWeight ?? 600);
  final align = spec != null
      ? switch (spec.alignment) {
          TextAlignment.start => TextAlign.start,
          TextAlignment.center => TextAlign.center,
          TextAlignment.end => TextAlign.end,
        }
      : switch (sub?.alignment ?? SubtitleAlignment.center) {
          SubtitleAlignment.left => TextAlign.left,
          SubtitleAlignment.center => TextAlign.center,
          SubtitleAlignment.right => TextAlign.right,
        };
  final direction = _containsArabic(text)
      ? TextDirection.rtl
      : TextDirection.ltr;

  final baseStyle = TextStyle(
    color: color,
    fontSize: fontSize,
    fontWeight: fontWeight,
    fontFamily: spec?.fontFamily ?? sub?.fontFamily,
    height: spec?.lineHeight ?? 1.2,
    letterSpacing: (spec?.letterSpacing ?? 0) * scale,
    fontStyle: (spec?.italic ?? sub?.italic ?? false)
        ? FontStyle.italic
        : FontStyle.normal,
    shadows: [
      if (outline != null)
        for (final dx in [-1.0, 1.0])
          for (final dy in [-1.0, 1.0])
            Shadow(
              color: outline,
              offset: Offset(dx * outlineWidth, dy * outlineWidth),
            ),
      if (sub != null && sub.shadow > 0)
        Shadow(
          color: _parseHexColor(sub.shadowColor) ?? const Color(0xCC000000),
          offset: Offset(sub.shadow * scale * 0.6, sub.shadow * scale * 0.6),
          blurRadius: sub.shadow * scale * 0.6,
        ),
    ],
  );

  final padX = w * 0.05;
  final painter = TextPainter(
    text: TextSpan(text: text, style: baseStyle),
    textAlign: align,
    textDirection: direction,
    maxLines: sub?.maxLines ?? 6,
  )..layout(maxWidth: w - padX * 2);

  final boxW = painter.width + (background != null ? 16.0 * scale : 0.0);
  final boxH = painter.height + (background != null ? 8.0 * scale : 0.0);

  double x;
  final alignment = spec?.alignment ?? TextAlignment.center;
  switch (alignment) {
    case TextAlignment.start:
      x = padX;
    case TextAlignment.center:
      x = (w - boxW) / 2;
    case TextAlignment.end:
      x = w - padX - boxW;
  }

  double y;
  if (sub != null) {
    final margin = sub.marginVertical * hpx;
    switch (sub.position) {
      case SubtitlePosition.top:
        y = margin;
      case SubtitlePosition.center:
        y = (hpx - boxH) / 2;
      case SubtitlePosition.bottom:
        y = hpx - margin - boxH;
    }
  } else {
    y = (hpx - boxH) / 2;
  }
  x = x.clamp(0.0, w - boxW).toDouble();
  y = y.clamp(0.0, hpx - boxH).toDouble();

  canvas.save();
  canvas.translate(x, y);
  if (background != null) {
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, boxW, boxH),
      Radius.circular(6 * scale),
    );
    canvas.drawRRect(rrect, Paint()..color = background);
  }
  painter.paint(
    canvas,
    Offset(
      background != null ? 8 * scale : 0,
      background != null ? 4 * scale : 0,
    ),
  );
  canvas.restore();

  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  if (data == null) {
    throw StateError('Could not encode the text layer as PNG.');
  }
  return data.buffer.asUint8List();
}
