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
            fileIndex: index,
            totalFiles: files.length,
            fileName: file.name,
            stage: stage,
            fileFraction: fraction,
          ),
        );
      }

      final saved = await _importOne(
        projectId: projectId,
        file: file,
        requestedMode: mode,
        report: report,
        notices: notices,
      );
      if (saved.source != null) {
        imported.add(saved.source!);
      } else if (saved.failure != null) {
        failures.add(saved.failure!);
      }
    }

    return ImportResult(imported: imported, failures: failures, notices: notices);
  }

  Future<_SingleImport> _importOne({
    required String projectId,
    required PickedMediaFile file,
    required MediaStorageMode requestedMode,
    required void Function(ImportStage stage, double fraction) report,
    required List<ImportNotice> notices,
  }) async {
    final type = MediaFileTypes.typeForFileName(file.name);
    if (type == null) {
      return _SingleImport.failed(
        ImportFailure(fileName: file.name, reason: ImportFailureReason.unsupportedType),
      );
    }

    final mediaId = _ids.next('m');
    final extension = MediaFileTypes.safeExtension(file.name);
    final mediaDir = storage.mediaDirectory(projectId);
    final thumbsDir = storage.thumbnailsDirectory(projectId);
    final localPath = file.localPath;

    // Decide how the file is stored.
    var effectiveMode = requestedMode;
    if (requestedMode == MediaStorageMode.reference) {
      if (localPath == null || localPath.isEmpty) {
        effectiveMode = MediaStorageMode.copy;
        notices.add(ImportNotice(fileName: file.name, kind: ImportNoticeKind.referencedSourceCopied));
      } else if (!File(localPath).existsSync()) {
        return _SingleImport.failed(
          ImportFailure(fileName: file.name, reason: ImportFailureReason.sourceMissing, detail: localPath),
        );
      }
    }

    File? copiedFile;
    String storedPath;
    int sizeBytes;
    String relativePath = '';
    String? originalPath = localPath;

    try {
      if (effectiveMode == MediaStorageMode.copy) {
        if (localPath != null && localPath.isNotEmpty && !File(localPath).existsSync() && file.sizeBytes != null) {
          // A path was given but the file is gone. A pure content-URI source
          // has no path and is copied from its stream instead.
          return _SingleImport.failed(
            ImportFailure(fileName: file.name, reason: ImportFailureReason.sourceMissing, detail: localPath),
          );
        }
        report(ImportStage.copying, 0);
        final destination = File(p.join(mediaDir.path, '$mediaId.$extension'));
        final copy = await _copyStream(
          file: file,
          destination: destination,
          onBytes: (written) {
            final total = file.sizeBytes;
            if (total != null && total > 0) {
              // Copying covers the first half of the file's progress.
              report(ImportStage.copying, 0.45 * (written / total).clamp(0.0, 1.0));
            }
          },
        );
        if (copy.failure != null) {
          return _SingleImport.failed(copy.failure!);
        }
        copiedFile = destination;
        storedPath = destination.path;
        sizeBytes = copy.bytesWritten;
        relativePath = p.posix.join('media', '$mediaId.$extension');
      } else {
        // Reference mode with a real local file.
        storedPath = localPath!;
        report(ImportStage.copying, 0.5);
        sizeBytes = await File(storedPath).length();
        originalPath = storedPath;
      }

      // Metadata.
      report(ImportStage.analyzing, 0.55);
      MediaProbeResult probe;
      try {
        probe = await prober.probe(storedPath, type);
      } catch (error) {
        debugPrint('MediaImportEngine: probe failed for $storedPath: $error');
        probe = MediaProbeResult.empty;
      }
      report(ImportStage.analyzing, 0.6);

      // Thumbnail.
      String? thumbnailPath;
      File? thumbnailFile;
      if (type != MediaType.audio) {
        report(ImportStage.thumbnail, 0.65);
        thumbnailFile = File(p.join(thumbsDir.path, '$mediaId.jpg'));
        final generated = await thumbnailGenerator.generate(
          sourcePath: storedPath,
          type: type,
          destination: thumbnailFile,
        );
        if (generated != null && await generated.exists()) {
          thumbnailPath = p.posix.join('thumbnails', '$mediaId.jpg');
        }
        report(ImportStage.thumbnail, 0.75);
      }

      // Checksum.
      String? checksum;
      if (sizeBytes > 0 && sizeBytes <= maxChecksumBytes) {
        report(ImportStage.checksum, 0.8);
        try {
          final pathForIsolate = storedPath;
          checksum = await Isolate.run(() => computeFileSha256(pathForIsolate));
        } catch (_) {
          checksum = null;
        }
        report(ImportStage.checksum, 0.95);
      }

      report(ImportStage.finalizing, 0.97);
      final source = MediaSource(
        id: mediaId,
        name: file.name,
        type: type,
        storageMode: effectiveMode,
        relativePath: relativePath,
        originalPath: originalPath,
        sizeBytes: sizeBytes,
        durationMs: probe.durationMs,
        width: probe.width,
        height: probe.height,
        fps: probe.fps,
        // Containers that cannot report audio tracks are assumed to carry
        // audio for video, and always carry audio for audio files.
        hasAudio: probe.hasAudio ?? (type != MediaType.image),
        checksum: checksum,
        thumbnailPath: thumbnailPath,
        codec: probe.codec,
        importedAt: _clock().toUtc(),
      );
      report(ImportStage.finalizing, 1);
      return _SingleImport.imported(source);
    } on FileSystemException catch (error) {
      await _cleanup(copiedFile);
      return _SingleImport.failed(
        ImportFailure(
          fileName: file.name,
          reason: _isOutOfSpace(error) ? ImportFailureReason.storageError : ImportFailureReason.readFailed,
          detail: error.toString(),
        ),
      );
    } catch (error) {
      await _cleanup(copiedFile);
      return _SingleImport.failed(
        ImportFailure(fileName: file.name, reason: ImportFailureReason.readFailed, detail: error.toString()),
      );
    }
  }

  Future<_CopyOutcome> _copyStream({
    required PickedMediaFile file,
    required File destination,
    required void Function(int bytesWritten) onBytes,
  }) async {
    IOSink? sink;
    try {
      await destination.parent.create(recursive: true);
      sink = destination.openWrite();
      var written = 0;
      await for (final chunk in file.openRead()) {
        sink.add(chunk);
        written += chunk.length;
        onBytes(written);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      return _CopyOutcome(bytesWritten: written);
    } on FileSystemException catch (error) {
      await _closeQuietly(sink);
      await _cleanup(destination);
      return _CopyOutcome(
        failure: ImportFailure(
          fileName: file.name,
          reason: _isOutOfSpace(error) ? ImportFailureReason.storageError : ImportFailureReason.readFailed,
          detail: error.toString(),
        ),
      );
    } catch (error) {
      await _closeQuietly(sink);
      await _cleanup(destination);
      return _CopyOutcome(
        failure: ImportFailure(fileName: file.name, reason: ImportFailureReason.readFailed, detail: error.toString()),
      );
    }
  }

  Future<void> _closeQuietly(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.close();
    } catch (_) {
      // The stream is already failing; nothing more to do.
    }
  }

  Future<void> _cleanup(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best-effort cleanup of a partial copy.
    }
  }

  static bool _isOutOfSpace(FileSystemException error) {
    final code = error.osError?.errorCode;
    // ENOSPC on Linux/Android (28) and macOS/iOS (28); Windows: 112.
    return code == 28 || code == 112;
  }
}

/// Streams [path] through SHA-256 in chunks. Runs in a background isolate.
Future<String> computeFileSha256(String path) async {
  final output = _DigestSink();
  final input = sha256.startChunkedConversion(output);
  await for (final chunk in File(path).openRead()) {
    input.add(chunk);
  }
  input.close();
  final digest = output.value;
  if (digest == null) {
    throw StateError('SHA-256 conversion produced no digest');
  }
  return digest.toString();
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

class _CopyOutcome {
  const _CopyOutcome({this.bytesWritten = 0, this.failure});

  final int bytesWritten;
  final ImportFailure? failure;
}

class _SingleImport {
  const _SingleImport({this.source, this.failure});

  factory _SingleImport.imported(MediaSource source) => _SingleImport(source: source);

  factory _SingleImport.failed(ImportFailure failure) => _SingleImport(failure: failure);

  final MediaSource? source;
  final ImportFailure? failure;
}
