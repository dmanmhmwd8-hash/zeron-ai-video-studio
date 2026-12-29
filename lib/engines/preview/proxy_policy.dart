import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Decides when a source needs a low-resolution preview proxy.
///
/// A video needs a proxy when its longest edge is above [maxEdge] (default
/// 1280 px) or its bitrate is above [maxBitrateKbps] (default 6000 kbps).
/// Images and audio never get a proxy.
class ProxyPolicy {
  const ProxyPolicy({
    this.maxEdge = 1280,
    this.maxBitrateKbps = 6000,
    this.proxyMaxEdge = 960,
    this.proxyVideoBitrateKbps = 1600,
    this.proxyAudioBitrateKbps = 128,
  });

  final int maxEdge;
  final int maxBitrateKbps;

  /// Longest edge of the generated proxy.
  final int proxyMaxEdge;
  final int proxyVideoBitrateKbps;
  final int proxyAudioBitrateKbps;

  bool needsProxy({int? width, int? height, int? bitrateKbps}) {
    final longest = math.max(width ?? 0, height ?? 0);
    if (longest > maxEdge) return true;
    if (bitrateKbps != null && bitrateKbps > maxBitrateKbps) return true;
    return false;
  }

  /// Estimated overall bitrate of an imported source in kbps, from its size
  /// and duration, or from [MediaSource.extra] when the prober recorded one.
  static int? bitrateKbpsFor(MediaSource source) {
    final extra = source.extra['bitrateKbps'];
    if (extra is num && extra > 0) return extra.round();
    final duration = source.durationMs;
    final size = source.sizeBytes;
    if (duration != null && duration > 0 && size > 0) {
      return (size * 8 / duration).round();
    }
    return null;
  }

  bool sourceNeedsProxy(MediaSource source) {
    if (source.type != MediaType.video) return false;
    return needsProxy(
      width: source.width,
      height: source.height,
      bitrateKbps: bitrateKbpsFor(source),
    );
  }
}
