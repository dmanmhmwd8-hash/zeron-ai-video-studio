/// Formats [ms] as `mm:ss.mmm` (or `h:mm:ss.mmm` when an hour or more).
String formatSubtitleTime(int ms) {
  final clamped = ms < 0 ? 0 : ms;
  final millis = clamped % 1000;
  final totalSeconds = clamped ~/ 1000;
  final seconds = totalSeconds % 60;
  final totalMinutes = totalSeconds ~/ 60;
  final minutes = totalMinutes % 60;
  final hours = totalMinutes ~/ 60;
  String two(int v) => v.toString().padLeft(2, '0');
  String three(int v) => v.toString().padLeft(3, '0');
  if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}.${three(millis)}';
  return '${two(minutes)}:${two(seconds)}.${three(millis)}';
}

/// Parses `mm:ss.mmm`, `hh:mm:ss.mmm`, `ss.mmm` or plain seconds.
/// Returns null when the text is not a valid time.
int? parseSubtitleTime(String raw) {
  final text = raw.trim().replaceAll(',', '.');
  if (text.isEmpty) return null;
  final parts = text.split(':');
  if (parts.length > 3) return null;
  double? toDouble(String value) => double.tryParse(value);
  var seconds = toDouble(parts.last);
  if (seconds == null || seconds < 0) return null;
  var minutes = 0.0;
  var hours = 0.0;
  if (parts.length >= 2) {
    minutes = toDouble(parts[parts.length - 2]) ?? double.nan;
    if (minutes.isNaN || minutes < 0) return null;
  }
  if (parts.length == 3) {
    hours = toDouble(parts[0]) ?? double.nan;
    if (hours.isNaN || hours < 0) return null;
  }
  return (((hours * 60 + minutes) * 60 + seconds) * 1000).round();
}

/// Replaces the time part of one cue's end/start; used for re-time edits.
/// Returns a formatted `mm:ss.mmm` label for the UI.
String cueTimeLabel(int ms) => formatSubtitleTime(ms);
