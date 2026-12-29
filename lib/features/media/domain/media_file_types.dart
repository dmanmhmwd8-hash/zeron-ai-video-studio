import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// File extensions the import engine accepts, grouped by media type.
abstract final class MediaFileTypes {
  static const Map<MediaType, List<String>> allowedExtensions = {
    MediaType.video: ['mp4', 'mov', 'm4v', 'mkv', 'webm', 'avi', '3gp', 'mpeg', 'mpg', 'ts'],
    MediaType.image: ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'],
    MediaType.audio: ['mp3', 'm4a', 'wav', 'aac', 'flac', 'ogg', 'opus', 'aiff'],
  };

  static final Map<String, MediaType> _byExtension = {
    for (final entry in allowedExtensions.entries)
      for (final extension in entry.value) extension: entry.key,
  };

  /// Media type for a file name, or null when the extension is not supported.
  static MediaType? typeForFileName(String fileName) {
    final extension = extensionOf(fileName);
    if (extension == null) return null;
    return _byExtension[extension];
  }

  static MediaType? typeForExtension(String extension) =>
      _byExtension[extension.toLowerCase()];

  /// Lowercase extension without the dot, or null when there is none.
  static String? extensionOf(String fileName) {
    final base = fileName.split(RegExp(r'[\\/]')).last;
    final dot = base.lastIndexOf('.');
    if (dot <= 0 || dot == base.length - 1) return null;
    return base.substring(dot + 1).toLowerCase();
  }

  /// A filesystem-safe extension for stored copies. Falls back to `bin`.
  static String safeExtension(String fileName) {
    final extension = extensionOf(fileName);
    if (extension == null) return 'bin';
    final cleaned = extension.replaceAll(RegExp('[^a-z0-9]'), '');
    if (cleaned.isEmpty || cleaned.length > 8) return 'bin';
    return cleaned;
  }
}
