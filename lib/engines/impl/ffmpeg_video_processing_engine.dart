import 'dart:math' as math;

import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';
import 'package:zeron_ai_video_studio/engines/video_processing_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_resolver.dart';

/// [VideoProcessingEngine] over FFmpeg frame extraction.
///
/// `renderFrame` returns the **base visual layer only**: the topmost visible
/// clip whose source is a video file, decoded at its speed-aware source time.
/// Text, subtitles, images and overlays are composited live by the editor UI;
/// a full composite render belongs to the export engine (not part of Phase 2).
class FfmpegVideoProcessingEngine implements VideoProcessingEngine {
  FfmpegVideoProcessingEngine({
    required this.processing,
    required this.resolveMediaPath,
  });

  final MediaProcessingEngine processing;

  /// Turns a media source into an absolute file path, or null when missing.
  final String? Function(MediaSource source) resolveMediaPath;

  Map<String, MediaSource> _sources = const {};

  @override
  Future<void> prepare(Project project) async {
    _sources = {for (final source in project.mediaSources) source.id: source};
  }

  @override
  Future<RenderedFrame?> renderFrame({
    required Project project,
    required int timelineMs,
    required int maxWidth,
    required int maxHeight,
  }) async {
    if (_sources.isEmpty) await prepare(project);
    final resolution = resolveTimeline(project, timelineMs);
    for (final resolved in resolution.visibleClips.reversed) {
      final source = _sources[resolved.clip.sourceRef];
      if (source == null || source.type != MediaType.video) continue;
      final path = resolveMediaPath(source);
      if (path == null) continue;
      final frame = await processing.extractFrame(
        filePath: path,
        timeMs: _clampSourceTime(resolved, source),
        width: math.max(2, maxWidth),
        height: math.max(2, maxHeight),
      );
      return RenderedFrame(
        timelineMs: timelineMs,
        width: frame.width,
        height: frame.height,
        bytes: frame.bytes,
        isPng: frame.isPng,
      );
    }
    return null;
  }

  int _clampSourceTime(ResolvedClip resolved, MediaSource source) {
    final duration = source.durationMs;
    final sourceMs = math.max(0, resolved.sourceMs);
    if (duration == null || duration <= 0) return sourceMs;
    return math.min(sourceMs, duration - 1);
  }

  @override
  Future<List<RenderedFrame>> renderThumbnails({
    required Project project,
    required int startMs,
    required int endMs,
    required int count,
    required int width,
    required int height,
  }) async {
    if (count < 1) return const [];
    final from = math.max(0, startMs);
    final to = math.max(from, endMs);
    final span = to - from;
    final frames = <RenderedFrame>[];
    for (var i = 0; i < math.min(count, 64); i++) {
      final t = from + (span == 0 ? 0 : (span * i / (count - 1)).round());
      final frame = await renderFrame(
        project: project,
        timelineMs: t,
        maxWidth: width,
        maxHeight: height,
      );
      if (frame != null) frames.add(frame);
    }
    return frames;
  }

  @override
  Future<void> release() async {
    _sources = const {};
  }
}
