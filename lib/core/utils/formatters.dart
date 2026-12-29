import 'package:intl/intl.dart';

/// Formats a duration as `m:ss` or `h:mm:ss`.
///
/// Negative values are clamped to zero. Returns an empty string for `null`;
/// callers show their own localized placeholder for unknown durations.
String formatDuration(int? milliseconds) {
  if (milliseconds == null) return '';
  final totalSeconds = milliseconds < 0 ? 0 : (milliseconds / 1000).floor();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}';
  return '$minutes:${two(seconds)}';
}

/// Formats a byte count with binary units: `512 B`, `1.4 KB`, `36.2 MB`.
String formatBytes(int bytes) {
  if (bytes < 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  final digits = value >= 100 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unitIndex]}';
}

/// Returns `width × height` or `null` when either value is missing.
String? formatResolution(int? width, int? height) {
  if (width == null || height == null || width <= 0 || height <= 0) {
    return null;
  }
  return '$width × $height';
}

/// Formats a frame rate without a trailing `.0`.
String formatFps(double fps) {
  if ((fps - fps.round()).abs() < 0.005) return fps.round().toString();
  return fps.toStringAsFixed(2);
}

/// Formats a date for display, for example `28 Dec 2026` or `٢٨ ديسمبر ٢٠٢٦`.
String formatDate(DateTime date, String localeName) {
  final local = date.toLocal();
  try {
    return DateFormat('d MMM yyyy', localeName).format(local);
  } catch (_) {
    // Falls back to an ISO date if locale data is not initialized yet.
    return DateFormat('yyyy-MM-dd').format(local);
  }
}

/// Short date without the year, for example `28 Dec`.
String formatDateShort(DateTime date, String localeName) {
  final local = date.toLocal();
  try {
    return DateFormat('d MMM', localeName).format(local);
  } catch (_) {
    return DateFormat('MM-dd').format(local);
  }
}

/// Formats a date and time, for example `28 Dec 2026, 14:05`.
String formatDateTime(DateTime date, String localeName) {
  final local = date.toLocal();
  try {
    return DateFormat('d MMM yyyy, HH:mm', localeName).format(local);
  } catch (_) {
    return DateFormat('yyyy-MM-dd HH:mm').format(local);
  }
}
