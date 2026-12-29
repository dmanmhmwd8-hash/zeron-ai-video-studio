import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';

/// A complete export request: what to export and with which settings.
class ExportRequest {
  const ExportRequest({
    required this.project,
    required this.settings,
    this.range,
    this.outputPath,
  });

  final Project project;

  /// Codec, container, bitrates and size. Defaults to `project.exportSettings`.
  final ExportSettings settings;

  /// Part of the timeline to export. Null exports the whole timeline.
  final TimeRangeMs? range;

  /// Destination file. Null lets the engine build a file name from the
  /// project name inside the app documents folder.
  final String? outputPath;
}

/// Handle of a running export job.
class ExportJob {
  const ExportJob({required this.id, required this.request});

  final String id;
  final ExportRequest request;
}

/// Result of a finished export.
class ExportResult {
  const ExportResult({
    required this.jobId,
    required this.outputPath,
    required this.sizeBytes,
    required this.durationMs,
    required this.container,
    required this.videoCodec,
    required this.audioCodec,
    this.thumbnailPath,
  });

  final String jobId;
  final String outputPath;
  final int sizeBytes;
  final int durationMs;
  final ExportContainer container;
  final VideoCodec videoCodec;
  final AudioCodec audioCodec;

  /// Optional poster frame extracted from the finished file.
  final String? thumbnailPath;
}

/// Final delivery: renders the timeline, encodes video and audio, muxes them
/// and writes a shareable file. Phase 1 defines the contract only; the export
/// engine arrives in the export phase and reads `Project.exportSettings`.
abstract interface class ExportEngine {
  /// Starts an export job. Throws [EngineException] when the settings cannot
  /// be encoded, for example an unsupported codec for the container.
  Future<ExportJob> start(ExportRequest request);

  /// Progress updates of [jobId], ending with a completed, cancelled or
  /// failed state. Fractions cover encoding only; muxing reports `stage`.
  Stream<EngineJobProgress> progress(String jobId);

  /// Waits for [jobId] to finish and returns the result file.
  Future<ExportResult> result(String jobId);

  Future<void> cancel(String jobId);

  /// Cancels all jobs and releases native resources.
  Future<void> dispose();
}
