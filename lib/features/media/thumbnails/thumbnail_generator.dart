import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:image/image.dart' as img;

import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Creates small JPEG previews for videos and images.
///
/// The generator is best-effort: a missing thumbnail never fails an import.
/// Returning null means "no preview available" and the UI shows a placeholder.
abstract interface class ThumbnailGenerator {
  /// Writes a preview of [sourcePath] to [destination] and returns the file,
  /// or null when no preview could be made.
  Future<File?> generate({
    required String sourcePath,
    required MediaType type,
    required File destination,
  });
}

/// Real generator:
///
/// * video → native frame grabber (`MediaMetadataRetriever` on Android,
///   `AVAssetImageGenerator` on iOS) through `fc_native_video_thumbnail`;
/// * image → decoded and resized in a background isolate with the pure Dart
///   `image` package, with EXIF orientation applied;
/// * audio → null (no preview).
class NativeThumbnailGenerator implements ThumbnailGenerator {
  const NativeThumbnailGenerator({
    this.videoWidth = 480,
    this.videoHeight = 480,
    this.imageMaxDimension = 480,
    this.jpegQuality = 82,
  });

  final int videoWidth;
  final int videoHeight;
  final int imageMaxDimension;
  final int jpegQuality;

  @override
  Future<File?> generate({
    required String sourcePath,
    required MediaType type,
    required File destination,
  }) async {
    try {
      await destination.parent.create(recursive: true);
      switch (type) {
        case MediaType.video:
          final ok = await FcNativeVideoThumbnail().saveThumbnailToFile(
            srcFile: sourcePath,
            destFile: destination.path,
            width: videoWidth,
            height: videoHeight,
            format: 'jpeg',
            quality: jpegQuality,
          );
          if (ok && await destination.exists() && await destination.length() > 0) {
            return destination;
          }
          return null;
        case MediaType.image:
          final ok = await Isolate.run(
            () => _writeImageThumbnail(sourcePath, destination.path, imageMaxDimension, jpegQuality),
          );
          return ok ? destination : null;
        case MediaType.audio:
          return null;
      }
    } catch (_) {
      // Thumbnail failures are not import failures. The UI shows a placeholder.
      return null;
    }
  }
}

/// Runs inside a background isolate. Returns true when the preview was written.
bool _writeImageThumbnail(String sourcePath, String destinationPath, int maxDimension, int quality) {
  final bytes = File(sourcePath).readAsBytesSync();
  var decoded = img.decodeImage(bytes);
  if (decoded == null) return false;
  decoded = img.bakeOrientation(decoded);
  final longestSide = math.max(decoded.width, decoded.height);
  if (longestSide > maxDimension) {
    final scale = maxDimension / longestSide;
    final width = math.max(1, (decoded.width * scale).round());
    final height = math.max(1, (decoded.height * scale).round());
    decoded = img.copyResize(
      decoded,
      width: width,
      height: height,
      interpolation: img.Interpolation.average,
    );
  }
  final jpeg = img.encodeJpg(decoded, quality: quality);
  File(destinationPath).writeAsBytesSync(jpeg, flush: true);
  return true;
}
