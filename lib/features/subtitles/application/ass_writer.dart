import 'dart:math' as math;

import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/karaoke_timing.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';

/// Parses `#AARRGGBB` (or `#RRGGBB`) into (alpha, red, green, blue), 0-255.
/// Returns null when the string is not a colour.
List<int>? parseHexColorArgb(String raw) {
  var hex = raw.trim();
  if (hex.startsWith('#')) hex = hex.substring(1);
  if (hex.length == 6) hex = 'FF$hex';
  if (hex.length != 8) return null;
  final value = int.tryParse(hex, radix: 16);
  if (value == null) return null;
  return [(value >> 24) & 0xFF, (value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF];
}

/// Converts `#AARRGGBB` to an ASS colour `&HAABBGGRR` (ASS alpha 00 = opaque).
String assColorFromHex(String hex, {String fallback = '&H00FFFFFF'}) {
  final argb = parseHexColorArgb(hex);
  if (argb == null) return fallback;
  final alpha = 0xFF - argb[0];
  String two(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
  return '&H${two(alpha)}${two(argb[3])}${two(argb[2])}${two(argb[1])}';
}

/// ASS timestamp `H:MM:SS.cc` for [ms].
String assTimestamp(int ms) {
  final clamped = ms < 0 ? 0 : ms;
  final totalCs = (clamped / 10).round();
  final cs = totalCs % 100;
  final totalSeconds = totalCs ~/ 100;
  final seconds = totalSeconds % 60;
  final totalMinutes = totalSeconds ~/ 60;
  final minutes = totalMinutes % 60;
  final hours = totalMinutes ~/ 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return '$hours:${two(minutes)}:${two(seconds)}.${two(cs)}';
}

/// Plain ASS text: newlines become `\N`; raw carriage returns are removed.
String escapeAssText(String text) {
  return text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll('\n', r'\N');
}

String _styleName(String? styleId) {
  if (styleId == null || styleId.isEmpty || styleId == kDefaultSubtitleStyleId) return 'Default';
  final safe = styleId.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
  return 'S_$safe';
}

/// Numpad alignment of the ASS style (1-3 bottom, 4-6 middle, 7-9 top).
int assAlignment(SubtitlePosition position, SubtitleAlignment alignment) {
  final column = switch (alignment) {
    SubtitleAlignment.left => 1,
    SubtitleAlignment.center => 2,
    SubtitleAlignment.right => 3,
  };
  return switch (position) {
    SubtitlePosition.bottom => column,
    SubtitlePosition.center => column + 3,
    SubtitlePosition.top => column + 6,
  };
}

/// One `Style:` line of the `[V4+ Styles]` section.
///
/// With the background box on (and a visible box colour), ASS uses
/// BorderStyle 3: the outline colour becomes the box colour and the outline
/// width becomes the box padding. Without the box, BorderStyle 1 draws the
/// text outline. Shadow and its colour work in both modes.
String assStyleLine({
  required String name,
  required SubtitleStyleSpec style,
  required int width,
  required int height,
}) {
  final scale = height / 720.0;
  final fontSize = (style.fontSize * scale).clamp(8.0, 400.0);
  final boxArgb = parseHexColorArgb(style.backgroundColor);
  final hasBox = style.backgroundBox && boxArgb != null && boxArgb[0] > 0;
  final primary = assColorFromHex(style.karaoke ? style.karaokeHighlightColor : style.color);
  final secondary = assColorFromHex(style.color);
  final outlineColour = hasBox ? assColorFromHex(style.backgroundColor) : assColorFromHex(style.outlineColor);
  final outlineWidth = hasBox ? math.max(style.outlineWidth, 6.0) * scale : style.outlineWidth * scale;
  final backColour = assColorFromHex(style.shadowColor);
  final shadow = style.shadow * scale;
  final marginV = (style.marginVertical.clamp(0.0, 0.5) * height).round();
  final marginH = (width * 0.05).round();
  final alignment = assAlignment(style.position, style.alignment);
  final bold = style.fontWeight >= 600 ? -1 : 0;
  final italic = style.italic ? -1 : 0;
  final font = (style.fontFamily == null || style.fontFamily!.trim().isEmpty) ? 'Arial' : style.fontFamily!.trim();
  String d(double v) {
    final fixed = v.toStringAsFixed(2);
    return fixed.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  return 'Style: $name,$font,${d(fontSize)},$primary,$secondary,$outlineColour,$backColour,'
      '$bold,$italic,0,0,100,100,0,0,${hasBox ? 3 : 1},${d(outlineWidth)},${d(shadow)},'
      '$alignment,$marginH,$marginH,$marginV,1';
}

/// Builds a complete ASS subtitle file for [cues] that share one [style].
///
/// [width] and [height] are the script resolution (the export canvas size).
/// [title] is only a comment. Cues without words or with [SubtitleStyleSpec.karaoke]
/// off are written as plain dialogue lines.
String buildAssDocument({
  required List<SubtitleCue> cues,
  required SubtitleStyleSpec style,
  required int width,
  required int height,
  String title = 'ZERON AI Video Studio',
}) {
  final sorted = [...cues]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final buffer = StringBuffer()
    ..writeln('[Script Info]')
    ..writeln('; $title')
    ..writeln('ScriptType: v4.00+')
    ..writeln('PlayResX: $width')
    ..writeln('PlayResY: $height')
    ..writeln('WrapStyle: 0')
    ..writeln('ScaledBorderAndShadow: yes')
    ..writeln()
    ..writeln('[V4+ Styles]')
    ..writeln(
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, '
      'Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, '
      'Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    )
    ..writeln(assStyleLine(name: 'Default', style: style, width: width, height: height))
    ..writeln()
    ..writeln('[Events]')
    ..writeln('Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text');
  for (final cue in sorted) {
    if (cue.endMs <= cue.startMs) continue;
    final text = style.karaoke ? karaokeAssText(cue, karaoke: true) : escapeAssText(cue.text.trim());
    if (text.trim().isEmpty) continue;
    buffer.writeln(
      'Dialogue: 0,${assTimestamp(cue.startMs)},${assTimestamp(cue.endMs)},Default,,0,0,0,,$text',
    );
  }
  return buffer.toString();
}

/// Builds the ASS file for a whole project: one ASS style per subtitle style
/// used by the cues, and karaoke tags where the style turns karaoke on.
String buildProjectAss(
  Project project,
  List<SubtitleCue> cues, {
  required int width,
  required int height,
  String title = 'ZERON AI Video Studio',
}) {
  final sorted = [...cues]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final styles = <String, SubtitleStyleSpec>{};
  for (final cue in sorted) {
    final name = _styleName(cue.styleId);
    styles.putIfAbsent(name, () => resolveSubtitleStyle(project, cue.styleId));
  }
  if (styles.isEmpty) {
    styles['Default'] = resolveSubtitleStyle(project, null);
  }
  final buffer = StringBuffer()
    ..writeln('[Script Info]')
    ..writeln('; $title')
    ..writeln('ScriptType: v4.00+')
    ..writeln('PlayResX: $width')
    ..writeln('PlayResY: $height')
    ..writeln('WrapStyle: 0')
    ..writeln('ScaledBorderAndShadow: yes')
    ..writeln()
    ..writeln('[V4+ Styles]')
    ..writeln(
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, '
      'Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, '
      'Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    );
  for (final entry in styles.entries) {
    buffer.writeln(assStyleLine(name: entry.key, style: entry.value, width: width, height: height));
  }
  buffer
    ..writeln()
    ..writeln('[Events]')
    ..writeln('Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text');
  for (final cue in sorted) {
    if (cue.endMs <= cue.startMs) continue;
    final name = _styleName(cue.styleId);
    final style = styles[name]!;
    final text = style.karaoke ? karaokeAssText(cue, karaoke: true) : escapeAssText(cue.text.trim());
    if (text.trim().isEmpty) continue;
    buffer.writeln('Dialogue: 0,${assTimestamp(cue.startMs)},${assTimestamp(cue.endMs)},$name,,0,0,0,,$text');
  }
  return buffer.toString();
}
