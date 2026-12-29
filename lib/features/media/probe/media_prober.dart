import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Technical facts read from a media file.
class MediaProbeResult {
  const MediaProbeResult({
    this.durationMs,
    this.width,
    this.height,
    this.fps,
    this.hasAudio,
    this.codec,
  });

  static const MediaProbeResult empty = MediaProbeResult();

  final int? durationMs;
  final int? width;
  final int? height;
  final double? fps;

  /// Null when the container probe cannot tell.
  final bool? hasAudio;
  final String? codec;

  bool get hasUsefulData => durationMs != null || (width != null && height != null);

  MediaProbeResult merge(MediaProbeResult other) {
    return MediaProbeResult(
      durationMs: other.durationMs ?? durationMs,
      width: other.width ?? width,
      height: other.height ?? height,
      fps: other.fps ?? fps,
      hasAudio: other.hasAudio ?? hasAudio,
      codec: other.codec ?? codec,
    );
  }
}

/// Reads duration, size, frame rate, codec and audio presence from a file
/// without loading the media into memory.
abstract interface class MediaProber {
  /// Reads metadata from [filePath]. Throws when the file cannot be read or
  /// the format is not supported by this prober.
  Future<MediaProbeResult> probe(String filePath, MediaType type);
}

/// Picks the best prober for each file:
///
/// * images → pure Dart header parser (reads only the first bytes);
/// * MP4/MOV/M4A family → pure Dart ISO-BMFF box parser (reads only `moov`);
/// * everything else → platform player probe.
class CompositeMediaProber implements MediaProber {
  CompositeMediaProber({
    required this.isoBmffProbe,
    required this.imageHeaderProbe,
    required this.fallbackProber,
  });

  final MediaProber isoBmffProbe;
  final MediaProber imageHeaderProbe;
  final MediaProber fallbackProber;

  @override
  Future<MediaProbeResult> probe(String filePath, MediaType type) async {
    if (type == MediaType.image) {
      try {
        return await imageHeaderProbe.probe(filePath, type);
      } catch (_) {
        return const MediaProbeResult(hasAudio: false);
      }
    }

    MediaProbeResult primary = MediaProbeResult.empty;
    try {
      primary = await isoBmffProbe.probe(filePath, type);
    } catch (_) {
      primary = MediaProbeResult.empty;
    }
    if (primary.hasUsefulData) {
      return MediaProbeResult(
        durationMs: primary.durationMs,
        width: primary.width,
        height: primary.height,
        fps: primary.fps,
        hasAudio: primary.hasAudio ?? (type != MediaType.image),
        codec: primary.codec,
      );
    }

    try {
      final fallback = await fallbackProber.probe(filePath, type);
      return MediaProbeResult(
        durationMs: fallback.durationMs,
        width: fallback.width,
        height: fallback.height,
        fps: fallback.fps,
        hasAudio: fallback.hasAudio ?? (type != MediaType.image),
        codec: fallback.codec,
      );
    } catch (_) {
      return MediaProbeResult(hasAudio: type != MediaType.image);
    }
  }
}
