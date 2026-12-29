import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// How the render output is packed.
enum RenderOutputKind {
  /// H.264/AAC MP4 file, ready to share.
  mp4,

  /// Image sequence (JPEG or PNG), useful for debugging and compositing.
  imageSequence,

  /// Raw frame stream for a live preview pipeline.
  previewStream,
}

/// A render job to run.
class RenderRequest {
  const RenderRequest({
    required this.project,
    required this.range,
    required this.width,
    required this.height,
    required this.fps,
    this.kind = RenderOutputKind.mp4,
    this.outputPath,
  });

  final Project project;
  final TimeRangeMs range;
  final int width;
  final int height;
  final int fps;
  final RenderOutputKind kind;

  /// Destination file or folder. Null lets the engine choose a location under
  /// the project's export folder.
  final String? outputPath;
}

/// Handle of a running render job.
class RenderJob {
  const RenderJob({required this.id, required this.request});

  final String id;
  final RenderRequest request;
}

/// Where a finished render left its output.
class RenderResult {
  const RenderResult({
    required this.jobId,
    required this.outputPath,
    required this.kind,
    required this.durationMs,
    required this.framesRendered,
    this.sizeBytes,
  });

  final String jobId;
  final String outputPath;
  final RenderOutputKind kind;
  final int durationMs;
  final int framesRendered;
  final int? sizeBytes;
}

/// Turns the timeline into pixels: frames, image sequences or a video file
/// without audio muxing. Phase 1 defines the contract only; the multi-track
/// renderer arrives in a later phase.
abstract interface class RenderingEngine {
  /// Starts a render job. Throws [EngineException] when the request is
  /// invalid, for example an empty timeline or odd frame size.
  Future<RenderJob> start(RenderRequest request);

  /// Progress updates of [jobId], ending with a completed, cancelled or
  /// failed state.
  Stream<EngineJobProgress> progress(String jobId);

  /// Waits for [jobId] to finish and returns its result. Throws
  /// [EngineException] when the job fails or is cancelled.
  Future<RenderResult> result(String jobId);

  Future<void> cancel(String jobId);

  /// Cancels all jobs and releases native resources.
  Future<void> dispose();
}
