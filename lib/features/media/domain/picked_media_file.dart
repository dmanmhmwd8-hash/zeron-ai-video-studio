import 'dart:typed_data';

/// A file chosen by the user in the system picker, before it is imported.
///
/// The picker never loads the file into memory. [openRead] returns a fresh
/// byte stream every time it is called, so the import engine can copy large
/// videos in chunks.
class PickedMediaFile {
  const PickedMediaFile({
    required this.name,
    required this.openRead,
    this.localPath,
    this.sizeBytes,
  });

  /// File name with extension, shown to the user and used to detect the type.
  final String name;

  /// Local file path when the picker provides one. On Android some sources
  /// are content URIs only; then this is null and [openRead] still works.
  final String? localPath;

  /// File size when known without reading the file.
  final int? sizeBytes;

  /// Opens a new stream of file bytes.
  final Stream<List<int>> Function() openRead;

  /// A picked file backed by a real file on disk.
  factory PickedMediaFile.fromBytesSource({
    required String name,
    required String? localPath,
    required int? sizeBytes,
    required Stream<Uint8List> Function() openRead,
  }) {
    return PickedMediaFile(
      name: name,
      localPath: localPath,
      sizeBytes: sizeBytes,
      openRead: openRead,
    );
  }
}

/// Thrown when the system file picker itself fails to open or returns an
/// error. Cancelling the picker is not an error and returns an empty list.
class MediaPickException implements Exception {
  MediaPickException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'MediaPickException: $message';
}
