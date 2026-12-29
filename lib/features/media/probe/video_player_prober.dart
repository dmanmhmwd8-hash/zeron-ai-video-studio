import 'dart:io';

import 'package:video_player/video_player.dart';

import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Fallback prober for containers the ISO-BMFF parser does not read
/// (MKV, WebM, AVI, MP3, WAV, FLAC, ...).
///
/// It opens the file with the platform media player (ExoPlayer on Android,
/// AVPlayer on iOS) only long enough to read duration and frame size, then
/// releases it. Frame rate is not exposed by the platform, so it stays null.
class VideoPlayerProber implements MediaProber {
  const VideoPlayerProber({this.timeout = const Duration(seconds: 12)});

  final Duration timeout;

  @override
  Future<MediaProbeResult> probe(String filePath, MediaType type) async {
    final controller = VideoPlayerController.file(File(filePath));
    try {
      await controller.initialize().timeout(timeout);
      final value = controller.value;
      final durationMs = value.duration.inMilliseconds;
      final width = value.size.width.round();
      final height = value.size.height.round();
      final isVisual = type == MediaType.video;
      return MediaProbeResult(
        durationMs: durationMs > 0 ? durationMs : null,
        width: isVisual && width > 0 ? width : null,
        height: isVisual && height > 0 ? height : null,
        fps: null,
        hasAudio: type == MediaType.audio ? true : null,
        codec: null,
      );
    } finally {
      await controller.dispose();
    }
  }
}
