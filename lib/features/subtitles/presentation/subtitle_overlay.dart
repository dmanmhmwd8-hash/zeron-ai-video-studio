import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/ass_writer.dart';

/// True when [text] contains Arabic or Hebrew letters (right-to-left text).
bool containsRtlText(String text) {
  for (final rune in text.runes) {
    if ((rune >= 0x0590 && rune <= 0x06FF) ||
        (rune >= 0x0750 && rune <= 0x077F) ||
        (rune >= 0xFB50 && rune <= 0xFDFF) ||
        (rune >= 0xFE70 && rune <= 0xFEFF)) {
      return true;
    }
  }
  return false;
}

/// Text direction for a subtitle cue: right-to-left for Arabic/Hebrew text,
/// left-to-right otherwise.
TextDirection textDirectionFor(String text) =>
    containsRtlText(text) ? TextDirection.rtl : TextDirection.ltr;

/// Text alignment that matches [SubtitleAlignment].
TextAlign textAlignFor(SubtitleAlignment alignment) => switch (alignment) {
  SubtitleAlignment.left => TextAlign.left,
  SubtitleAlignment.center => TextAlign.center,
  SubtitleAlignment.right => TextAlign.right,
};

/// Alignment in the frame for [SubtitlePosition] and [SubtitleAlignment].
Alignment frameAlignmentFor(SubtitlePosition position, SubtitleAlignment alignment) {
  final x = switch (alignment) {
    SubtitleAlignment.left => -1.0,
    SubtitleAlignment.center => 0.0,
    SubtitleAlignment.right => 1.0,
  };
  final y = switch (position) {
    SubtitlePosition.top => -1.0,
    SubtitlePosition.center => 0.0,
    SubtitlePosition.bottom => 1.0,
  };
  return Alignment(x, y);
}

/// Draws one subtitle cue over a preview frame with its style: font size,
/// colour, outline, shadow, background box, position, alignment, right-to-left
/// direction for Arabic, and karaoke per-word highlight when [timeMs] is set
/// and the style turns karaoke on.
class SubtitleOverlay extends StatelessWidget {
  const SubtitleOverlay({
    super.key,
    required this.text,
    required this.style,
    this.words = const [],
    this.timeMs,
    this.opacity = 1,
  });

  final String text;
  final SubtitleStyleSpec style;
  final List<SubtitleWord> words;

  /// Timeline time in milliseconds used for the karaoke highlight. Null shows
  /// the plain (unhighlighted) text.
  final int? timeMs;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final frameHeight = constraints.maxHeight;
        final frameWidth = constraints.maxWidth;
        if (frameHeight <= 0 || frameWidth <= 0 || text.trim().isEmpty) {
          return const SizedBox.shrink();
        }
        final scale = math.max(0.35, frameHeight / 720);
        final fontSize = (style.fontSize * scale).clamp(8.0, 400.0).toDouble();
        final color = _color(style.color) ?? Colors.white;
        final outlineColor = _color(style.outlineColor);
        final shadowColor = _color(style.shadowColor) ?? const Color(0xCC000000);
        final background = _color(style.backgroundColor);
        final fontWeight = _weight(style.fontWeight);
        final shadows = <Shadow>[
          if (style.shadow > 0)
            Shadow(
              color: shadowColor,
              offset: Offset(style.shadow * scale * 0.6, style.shadow * scale * 0.6),
              blurRadius: style.shadow * scale * 0.6,
            ),
        ];
        final base = TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: fontWeight,
          fontFamily: style.fontFamily,
          height: 1.2,
          fontStyle: style.italic ? FontStyle.italic : FontStyle.normal,
          shadows: shadows.isEmpty ? null : shadows,
        );
        final direction = textDirectionFor(text);
        final align = textAlignFor(style.alignment);

        Widget textWidget;
        final karaokeOn = style.karaoke && words.isNotEmpty && timeMs != null;
        if (karaokeOn) {
          final highlight = _color(style.karaokeHighlightColor) ?? const Color(0xFFFFD400);
          final spans = <InlineSpan>[];
          for (var i = 0; i < words.length; i++) {
            final word = words[i];
            final active = timeMs! >= word.startMs && timeMs! < word.endMs;
            spans.add(
              TextSpan(
                text: i == words.length - 1 ? word.text : '${word.text} ',
                style: base.copyWith(color: active ? highlight : color),
              ),
            );
          }
          textWidget = Text.rich(
            TextSpan(children: spans),
            textAlign: align,
            textDirection: direction,
            maxLines: style.maxLines,
            overflow: TextOverflow.ellipsis,
            style: base,
          );
        } else {
          textWidget = Text(
            text,
            textAlign: align,
            textDirection: direction,
            maxLines: style.maxLines,
            overflow: TextOverflow.ellipsis,
            style: base,
          );
        }

        if (outlineColor != null && style.outlineWidth > 0 && !style.backgroundBox) {
          final strokePaint = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = style.outlineWidth * scale
            ..strokeJoin = StrokeJoin.round
            ..color = outlineColor;
          final strokeStyle = base.copyWith(color: outlineColor, foreground: strokePaint, shadows: const []);
          textWidget = Stack(
            alignment: Alignment.center,
            children: [
              if (karaokeOn)
                Text.rich(
                  TextSpan(children: [TextSpan(text: text, style: strokeStyle)]),
                  textAlign: align,
                  textDirection: direction,
                  maxLines: style.maxLines,
                  overflow: TextOverflow.ellipsis,
                  style: strokeStyle,
                )
              else
                Text(
                  text,
                  textAlign: align,
                  textDirection: direction,
                  maxLines: style.maxLines,
                  overflow: TextOverflow.ellipsis,
                  style: strokeStyle,
                ),
              textWidget,
            ],
          );
        }

        final showBox = style.backgroundBox && background != null && background.a > 0;
        final boxed = showBox
            ? DecoratedBox(
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(4 * scale),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8 * scale, vertical: 3 * scale),
                  child: textWidget,
                ),
              )
            : textWidget;

        final alignment = frameAlignmentFor(style.position, style.alignment);
        final vertical = style.marginVertical.clamp(0.0, 0.5) * frameHeight;
        return Opacity(
          opacity: opacity.clamp(0.0, 1.0).toDouble(),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: frameWidth * 0.04, vertical: vertical),
            child: Align(alignment: alignment, child: boxed),
          ),
        );
      },
    );
  }

  static Color? _color(String? raw) {
    if (raw == null) return null;
    final argb = parseHexColorArgb(raw);
    if (argb == null) return null;
    return Color.fromARGB(argb[0], argb[1], argb[2], argb[3]);
  }

  static FontWeight _weight(int value) {
    final index = ((value ~/ 100) - 1).clamp(0, 8);
    return FontWeight.values[index];
  }
}
