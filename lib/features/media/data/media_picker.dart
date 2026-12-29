import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'package:zeron_ai_video_studio/features/media/domain/media_file_types.dart';
import 'package:zeron_ai_video_studio/features/media/domain/picked_media_file.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Opens the system file picker for one media type.
abstract interface class MediaPicker {
  /// Returns the chosen files, or an empty list when the user cancels.
  /// Throws [MediaPickException] when the picker fails.
  Future<List<PickedMediaFile>> pick(MediaType type);
}

/// Real picker backed by the `file_picker` plugin (SAF on Android,
/// UIDocumentPicker / photo picker on iOS).
class FilePickerMediaPicker implements MediaPicker {
  const FilePickerMediaPicker();

  @override
  Future<List<PickedMediaFile>> pick(MediaType type) async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: MediaFileTypes.allowedExtensions[type],
      );
    } on PlatformException catch (error) {
      throw MediaPickException('The file picker failed', cause: error);
    } catch (error) {
      throw MediaPickException('The file picker failed', cause: error);
    }

    final result = <PickedMediaFile>[];
    for (final file in files) {
      final localPath = file.path;
      var size = file.lengthSync();
      if (size == null) {
        try {
          size = localPath != null ? await File(localPath).length() : await file.length();
        } catch (_) {
          size = null;
        }
      }
      result.add(
        PickedMediaFile(
          name: file.name,
          localPath: localPath,
          sizeBytes: size,
          openRead: () {
            final path = localPath;
            if (path != null) return File(path).openRead();
            return file.readAsByteStream();
          },
        ),
      );
    }
    return result;
  }
}
