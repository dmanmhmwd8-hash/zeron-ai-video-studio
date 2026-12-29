import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Picks the media type for a dropped file path, using the same extension
/// table as the file picker. Returns null when the extension is not supported.
MediaType? mediaTypeForPath(String filePath, Map<MediaType, List<String>> allowedExtensions) {
  final ext = p.extension(filePath).replaceFirst('.', '').toLowerCase();
  if (ext.isEmpty) return null;
  for (final entry in allowedExtensions.entries) {
    if (entry.value.any((candidate) => candidate.toLowerCase() == ext)) return entry.key;
  }
  return null;
}
