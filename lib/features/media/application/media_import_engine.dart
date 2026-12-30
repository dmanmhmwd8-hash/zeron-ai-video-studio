import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/features/media/domain/media_file_types.dart';
import 'package:zeron_ai_video_studio/features/media/domain/picked_media_file.dart';
import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/media/thumbnails/thumbnail_generator.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Step of the import pipeline for one file.
enum ImportStage { copying, analyzing, thumbnail, checksum, finalizing }

/// Progress report emitted while files are imported.
class ImportProgress {
  const ImportProgress({
    required this.fileIndex,
    required this.totalFiles,
    required this.fileName,
    required this.stage,
    required this.fileFraction,
  });

  /// Zero-based index of the file being processed.
  final int fileIndex;
  final int totalFiles;
  final String fileName;
  final ImportStage stage;

  /// Progress within the current file, between 0 and 1. It never decreases
  /// for a file: each stage owns a slice of the range.
  final double fileFraction;

  /// Progress of the whole batch, between 0 and 1.
  double get overallFraction {
    if (totalFiles <= 0) return 1;
    final clamped = fileFraction.clamp(0.0, 1.0);
    return ((fileIndex + clamped) / totalFiles).clamp(0.0, 1.0);
  }
}

/// Why one file could not be imported.
enum ImportFailureReason { unsupportedType, sourceMissing, readFailed, storageError, toolMissing }

/// A file that was not imported, with the reason.
class ImportFailure {
  const ImportFailure({required this.fileName, required this.reason, this.detail});

  final String fileName;
  final ImportFailureReason reason;

  /// Raw error text for diagnostics. The UI shows a localized reason.
  final String? detail;

  @override
  String toString() => 'ImportFailure($fileName, ${reason.name}${detail == null ? '' : ': $detail'})';
}

/// A non-fatal remark about a file that was imported in a different way than
/// requested.
enum ImportNoticeKind {
  /// Reference mode was requested, but the source has no local path (for
  /// example an Android content URI), so the file was copied instead.
  referencedSourceCopied,
}

class ImportNotice {
  const ImportNotice({required this.fileName, required this.kind});

  final String fileName;
  final ImportNoticeKind kind;
}

/// Result of one import batch. A batch can partly succeed.
class ImportResult {
  const ImportResult({
    required this.imported,
    required this.failures,
    required this.notices,
  });

  final List<MediaSource> imported;
  final List<ImportFailure> failures;
  final List<ImportNotice> notices;

  bool get hasFailures => failures.isNotEmpty;
  bool get isEmpty => imported.isEmpty && failures.isEmpty;
}

/// Copies or references picked files into a project, reads their metadata,
/// generates thumbnails and returns [MediaSource] records.
///
/// The engine does not edit the project JSON. The caller adds the returned
/// sources to the project and saves it through the repository. That keeps the
/// engine independent and easy to test.
///
/// Memory use stays flat: files are streamed in chunks, checksums are computed
/// in an isolate from a stream, and no media file is ever loaded whole.
class MediaImportEngine {
  MediaImportEngine({
    required this.storage,
    required this.prober,
    required this.thumbnailGenerator,
    IdGenerator? idGenerator,
    DateTime Function()? clock,
    this.maxChecksumBytes = defaultMaxChecksumBytes,
  }) : _ids = idGenerator ?? IdGenerator(),
       _clock = clock ?? DateTime.now;

  /// Files up to this size get a SHA-256 checksum. Larger files still store
  /// their exact size, which is enough to detect most surprises.
  static const int defaultMaxChecksumBytes = 512 * 1024 * 1024;

  final StorageManager storage;
  final MediaProber prober;
  final ThumbnailGenerator thumbnailGenerator;
  final IdGenerator _ids;
  final DateTime Function() _clock;
  final int maxChecksumBytes;

  Future<ImportResult> importFiles({
    required String projectId,
    required List<PickedMediaFile> files,
    MediaStorageMode mode = MediaStorageMode.copy,
    void Function(ImportProgress progress)? onProgress,
  }) async {
    final imported = <MediaSource>[];
    final failures = <ImportFailure>[];
    final notices = <ImportNotice>[];

    for (var index = 0; index < files.length; index++) {
      final file = files[index];
      void report(ImportStage stage, double fraction) {
        onProgress?.call(
          ImportProgress(
            fileIndex