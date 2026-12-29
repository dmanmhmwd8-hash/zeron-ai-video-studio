import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';

/// The three media kinds the studio can hold.
enum MediaType { video, image, audio }

/// How a media source is stored.
///
/// * [copy] keeps a copy inside the project folder (`projects/<id>/media/`).
///   The project stays complete even if the original file is deleted.
/// * [reference] keeps the original file where it is. The project stores an
///   absolute path instead.
enum MediaStorageMode { copy, reference }

/// One media file registered in a project.
///
/// Paths are relative to the project folder for copied files (for example
/// `media/m_abc.mp4` or `thumbnails/m_abc.jpg`) and absolute for referenced
/// files. `sizeBytes` is always stored; `checksum` is a SHA-256 hex digest
/// when it could be computed.
class MediaSource {
  const MediaSource({
    required this.id,
    required this.name,
    required this.type,
    required this.storageMode,
    required this.sizeBytes,
    required this.importedAt,
    this.relativePath = '',
    this.originalPath,
    this.durationMs,
    this.width,
    this.height,
    this.fps,
    this.hasAudio = false,
    this.checksum,
    this.thumbnailPath,
    this.codec,
    this.extra = const {},
  });

  final String id;

  /// Original file name shown to the user, for example `clip_01.mp4`.
  final String name;
  final MediaType type;
  final MediaStorageMode storageMode;

  /// Path inside the project folder. Empty for referenced files.
  final String relativePath;

  /// Absolute path of the original file. Set for referenced files and kept
  /// for copied files so the user can see where a file came from.
  final String? originalPath;

  final int sizeBytes;

  /// Duration in milliseconds. Null for images and for files whose container
  /// could not be probed.
  final int? durationMs;
  final int? width;
  final int? height;

  /// Frames per second for video files when the container reports it.
  final double? fps;

  /// True when the source carries an audio track. For videos this is taken
  /// from the container, or assumed true when the container cannot tell.
  final bool hasAudio;

  /// SHA-256 digest in lowercase hex, or null when it was skipped.
  final String? checksum;

  /// Path of the generated preview, relative to the project folder.
  final String? thumbnailPath;

  /// Codec or format label from the container, for example `h264` or `aac`.
  final String? codec;

  final DateTime importedAt;

  /// Free-form metadata reserved for later phases.
  final JsonMap extra;

  bool get isCopied => storageMode == MediaStorageMode.copy;
  bool get isReferenced => storageMode == MediaStorageMode.reference;
  bool get isVisual => type == MediaType.video || type == MediaType.image;
  bool get hasThumbnail => thumbnailPath != null && thumbnailPath!.isNotEmpty;

  MediaSource copyWith({
    String? name,
    MediaType? type,
    MediaStorageMode? storageMode,
    String? relativePath,
    String? originalPath,
    int? sizeBytes,
    int? durationMs,
    int? width,
    int? height,
    double? fps,
    bool? hasAudio,
    String? checksum,
    String? thumbnailPath,
    String? codec,
    DateTime? importedAt,
    JsonMap? extra,
  }) {
    return MediaSource(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      storageMode: storageMode ?? this.storageMode,
      relativePath: relativePath ?? this.relativePath,
      originalPath: originalPath ?? this.originalPath,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      durationMs: durationMs ?? this.durationMs,
      width: width ?? this.width,
      height: height ?? this.height,
      fps: fps ?? this.fps,
      hasAudio: hasAudio ?? this.hasAudio,
      checksum: checksum ?? this.checksum,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      codec: codec ?? this.codec,
      importedAt: importedAt ?? this.importedAt,
      extra: extra ?? this.extra,
    );
  }

  factory MediaSource.fromJson(JsonMap json, {String path = 'mediaSource'}) {
    final typeName = JsonRead.string(json, 'type', path);
    final storageName = JsonRead.string(json, 'storageMode', path);
    return MediaSource(
      id: JsonRead.string(json, 'id', path),
      name: JsonRead.string(json, 'name', path),
      type: JsonRead.enumByName(MediaType.values, typeName, '$path.type'),
      storageMode: JsonRead.enumByName(MediaStorageMode.values, storageName, '$path.storageMode'),
      relativePath: JsonRead.string(json, 'path', path),
      originalPath: JsonRead.stringOrNull(json, 'originalPath', path),
      sizeBytes: JsonRead.integer(json, 'sizeBytes', path),
      durationMs: JsonRead.integerOrNull(json, 'durationMs', path),
      width: JsonRead.integerOrNull(json, 'width', path),
      height: JsonRead.integerOrNull(json, 'height', path),
      fps: JsonRead.numberOrNull(json, 'fps', path),
      hasAudio: JsonRead.boolean(json, 'hasAudio', path, fallback: false),
      checksum: JsonRead.stringOrNull(json, 'checksum', path),
      thumbnailPath: JsonRead.stringOrNull(json, 'thumbnailPath', path),
      codec: JsonRead.stringOrNull(json, 'codec', path),
      importedAt: JsonRead.dateTime(json, 'importedAt', path),
      extra: JsonRead.custom(json, 'extra', path),
    );
  }

  JsonMap toJson() => {
    'id': id,
    'name': name,
    'type': type.name,
    'storageMode': storageMode.name,
    'path': relativePath,
    'originalPath': originalPath,
    'sizeBytes': sizeBytes,
    'durationMs': durationMs,
    'width': width,
    'height': height,
    'fps': fps,
    'hasAudio': hasAudio,
    'checksum': checksum,
    'thumbnailPath': thumbnailPath,
    'codec': codec,
    'importedAt': importedAt.toUtc().toIso8601String(),
    'extra': deepCopyJsonMap(extra),
  };
}
