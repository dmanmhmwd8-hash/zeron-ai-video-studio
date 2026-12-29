import 'dart:typed_data';

import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// One rendered preview frame, kept as encoded image bytes (JPEG or PNG).
class RenderedFrame {
  const RenderedFrame({
    required this.timelineMs,
    required this.width,
    required this.height,
    required this.bytes,
    this.isPng = false,
  });

  final int timelineMs;
  final int width;
  final int height;
  final Uint8List bytes;
  final bool isPng;
}

/// Decoding, compositing and frame-level effects of the video tracks.
///
/// The rendering engine asks this engine for frames; the timeline editor asks
/// it for preview frames and filmstrip thumbnails. Phase 1 defines the
/// contract only. The FFmpeg-backed implementation arrives in a later phase.
abstract interface class VideoProcessingEngine {
  /// Opens the project's media and prepares decoders. Safe to call again
  /// after the project changes; only changed sources are reopened.
  Future<void> prepare(Project project);

  /// Renders the composite frame at [timelineMs] scaled to fit
  /// [maxWidth] x [maxHeight]. Returns null when nothing is visible.
  Future<RenderedFrame?> renderFrame({
    required Project project,
    required int timelineMs,
    required int maxWidth,
    required int maxHeight,
  });

  /// Renders [count] evenly spaced thumbnails between [startMs] and [endMs],
  /// used for timeline filmstrips and scrub previews.
  Future<List<RenderedFrame>> renderThumbnails({
    required Project project,
    required int startMs,
    required int endMs,
    required int count,
    required int width,
    required int height,
  });

  /// Releases decoders and native buffers.
  Future<void> release();
}
