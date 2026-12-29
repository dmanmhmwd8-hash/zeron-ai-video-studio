import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';

/// Subtitle text formats with plain cue text and timing: SRT and WebVTT.
class SubtitleCodec {
  const SubtitleCodec._();

  /// SRT timestamp `HH:MM:SS,mmm`.
  static String srtTime(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final millis = clamped % 1000;
    final totalSeconds = clamped ~/ 1000;
    final seconds = totalSeconds % 60;
    final totalMinutes = totalSeconds ~/ 60;
    final minutes = totalMinutes % 60;
    final hours = totalMinutes ~/ 60;
    String two(int v) => v.toString().padLeft(2, '0');
    String three(int v) => v.toString().padLeft(3, '0');
    return '${two(hours)}:${two(minutes)}:${two(seconds)},${three(millis)}';
  }

  /// WebVTT timestamp `HH:MM:SS.mmm`.
  static String vttTime(int ms) => srtTime(ms).replaceFirst(',', '.');

  /// Serializes [cues] as SubRip (SRT) text.
  static String encodeSrt(List<SubtitleCue> cues) {
    final sorted = [...cues]..sort((a, b) => a.startMs.compareTo(b.startMs));
    final buffer = StringBuffer();
    var index = 1;
    for (final cue in sorted) {
      if (cue.endMs <= cue.startMs) continue;
      final text = cue.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
      buffer
        ..writeln(index++)
        ..writeln('${srtTime(cue.startMs)} --> ${srtTime(cue.endMs)}')
        ..writeln(text)
        ..writeln();
    }
    return buffer.toString();
  }

  /// Serializes [cues] as WebVTT text.
  static String encodeVtt(List<SubtitleCue> cues) {
    final sorted = [...cues]..sort((a, b) => a.startMs.compareTo(b.startMs));
    final buffer = StringBuffer()
      ..writeln('WEBVTT')
      ..writeln();
    for (final cue in sorted) {
      if (cue.endMs <= cue.startMs) continue;
      final text = cue.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
      buffer
        ..writeln('${vttTime(cue.startMs)} --> ${vttTime(cue.endMs)}')
        ..writeln(text)
        ..writeln();
    }
    return buffer.toString();
  }

  static final RegExp _timingLine = RegExp(
    r'^\s*((?:\d{1,3}:)?\d{1,2}:\d{2}[,.]\d{1,3})\s*-->\s*((?:\d{1,3}:)?\d{1,2}:\d{2}[,.]\d{1,3})(?:\s+.*)?$',
  );

  /// Parses `HH:MM:SS,mmm`, `MM:SS.mmm` or `SS.mmm` to milliseconds.
  static int? parseTime(String raw) {
    final text = raw.trim().replaceAll(',', '.');
    final parts = text.split(':');
    if (parts.isEmpty || parts.length > 3) return null;
    final secondsPart = parts.last;
    final dot = secondsPart.indexOf('.');
    final seconds = double.tryParse(secondsPart);
    if (seconds == null || seconds < 0) return null;
    final millis = dot >= 0 ? int.tryParse(secondsPart.substring(dot + 1).padRight(3, '0').substring(0, 3)) : 0;
    if (millis == null) return null;
    var totalSeconds = seconds.floor();
    var minutes = 0;
    var hours = 0;
    if (parts.length >= 2) {
      minutes = int.tryParse(parts[parts.length - 2]) ?? -1;
      if (minutes < 0) return null;
    }
    if (parts.length == 3) {
      hours = int.tryParse(parts[0]) ?? -1;
      if (hours < 0) return null;
    }
    return ((hours * 60 + minutes) * 60 + totalSeconds) * 1000 + millis;
  }

  static String _cleanText(List<String> lines, {required bool stripTags}) {
    var text = lines.join('\n').trim();
    if (stripTags) {
      text = text.replaceAll(RegExp(r'<[^>]+>'), '');
      text = text
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&nbsp;', ' ');
    }
    return text;
  }

  static List<SubtitleCue> _decode(
    String content, {
    required bool webVtt,
  }) {
    var normalized = content;
    if (normalized.startsWith('\uFEFF')) normalized = normalized.substring(1);
    normalized = normalized.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    if (webVtt) {
      final firstNonEmpty = lines.firstWhere((line) => line.trim().isNotEmpty, orElse: () => '');
      if (!firstNonEmpty.trim().startsWith('WEBVTT')) {
        throw const EngineException('invalid_subtitle_file', 'The file does not start with WEBVTT.');
      }
    }
    final cues = <SubtitleCue>[];
    var block = <String>[];
    var index = 0;

    void flush() {
      if (block.isEmpty) return;
      final blockLines = [...block];
      block = [];
      if (webVtt) {
        final head = blockLines.first.trim();
        if (head.startsWith('WEBVTT') || head.startsWith('NOTE') || head.startsWith('STYLE') || head.startsWith('REGION')) {
          return;
        }
      }
      // Find the timing line: SRT allows an index line before it, VTT a cue id.
      var timingIndex = -1;
      for (var i = 0; i < blockLines.length && i < 2; i++) {
        if (_timingLine.hasMatch(blockLines[i])) {
          timingIndex = i;
          break;
        }
      }
      if (timingIndex < 0) {
        if (webVtt || cues.isNotEmpty || blockLines.any((line) => line.trim().isNotEmpty)) {
          throw const EngineException('invalid_subtitle_file', 'A subtitle block has no timing line.');
        }
        return;
      }
      final match = _timingLine.firstMatch(blockLines[timingIndex])!;
      final start = parseTime(match.group(1)!);
      final end = parseTime(match.group(2)!);
      if (start == null || end == null || end <= start) {
        throw EngineException('invalid_subtitle_file', 'Invalid cue time range: ${blockLines[timingIndex].trim()}');
      }
      final text = _cleanText(blockLines.sublist(timingIndex + 1), stripTags: webVtt);
      index++;
      cues.add(SubtitleCue(id: 'cue_$index', startMs: start, endMs: end, text: text));
    }

    for (final line in lines) {
      if (line.trim().isEmpty) {
        flush();
      } else {
        block.add(line);
      }
    }
    flush();
    if (cues.isEmpty) {
      throw const EngineException('invalid_subtitle_file', 'The file has no subtitle cues.');
    }
    return cues;
  }

  /// Parses SRT text. Throws [EngineException] with code
  /// `invalid_subtitle_file` when the content is not valid SRT.
  static List<SubtitleCue> decodeSrt(String content) => _decode(content, webVtt: false);

  /// Parses WebVTT text. Throws [EngineException] with code
  /// `invalid_subtitle_file` when the content is not valid VTT.
  static List<SubtitleCue> decodeVtt(String content) => _decode(content, webVtt: true);
}
