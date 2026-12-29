import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// A named time range inside one media file, for example a speech segment or
/// a detected scene.
class MediaTimeRange {
  const MediaTimeRange({
    required this.startMs,
    required this.endMs,
    this.label,
    this.confidence,
  });

  final int startMs;
  final int endMs;
  final String? label;

  /// Confidence between 0 and 1 when the analyzer reports one.
  final double? confidence;

  int get durationMs => endMs - startMs;
}

/// Result of analyzing one media source: technical facts, speech segments,
/// scene cuts and content labels.
class MediaAnalysis {
  const MediaAnalysis({
    required this.mediaId,
    this.durationMs,
    this.width,
    this.height,
    this.fps,
    this.hasAudio,
    this.codec,
    this.bitrateKbps,
    this.speechSegments = const [],
    this.scenes = const [],
    this.labels = const [],
    this.extra = const {},
  });

  final String mediaId;
  final int? durationMs;
  final int? width;
  final int? height;
  final double? fps;
  final bool? hasAudio;
  final String? codec;
  final int? bitrateKbps;

  /// Segments that contain speech, used by auto-subtitles and smart cutting.
  final List<MediaTimeRange> speechSegments;

  /// Scene boundaries detected in a video.
  final List<MediaTimeRange> scenes;

  /// Content labels, for example `outdoor`, `interview`, `product`.
  final List<String> labels;

  /// Additional analyzer output kept for later phases.
  final Map<String, dynamic> extra;
}

/// Reads the content of media files: speech, scenes, labels and technical
/// details. Phase 1 uses a simpler prober during import; this engine adds
/// content understanding in the AI phases.
abstract interface class MediaAnalyzer {
  /// Analyzes one media source. [filePath] is the resolved file on disk.
  Future<MediaAnalysis> analyze(MediaSource source, {required String filePath});

  /// Analyzes several sources in order, reporting each result as it finishes.
  ///
  /// [resolvePath] turns a media source into an absolute file path; return
  /// null to skip a missing source.
  Stream<MediaAnalysis> analyzeBatch(
    List<MediaSource> sources, {
    required String? Function(MediaSource source) resolvePath,
  });

  /// Stops work for [mediaId]. A cancelled analysis completes with an
  /// [EngineException] with code `cancelled`.
  Future<void> cancel(String mediaId);

  /// Releases native resources held by the analyzer.
  Future<void> dispose();
}
