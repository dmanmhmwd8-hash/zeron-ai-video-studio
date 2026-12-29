import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'package:zeron_ai_video_studio/features/editor/presentation/player/preview_player_adapter.dart';

/// Real [PreviewPlayerAdapter] over the `video_player` plugin.
///
/// `video_player` decodes with the platform player: ExoPlayer/Media3 on
/// Android, AVPlayer on iOS and native players on desktop. No network is used:
/// only local files are opened with [VideoPlayerController.file].
class VideoPlayerAdapter implements PreviewPlayerAdapter {
  VideoPlayerAdapter({this.maxSpeed = 4.0, this.minSpeed = 0.25});

  /// Platform players accept a limited rate range (AVPlayer: 0..2 on most
  /// devices, ExoPlayer: 0.1..4 or more). The editor clamps to this range.
  final double maxSpeed;
  final double minSpeed;

  VideoPlayerController? _controller;
  double _volume = 1;
  double _speed = 1;
  int _pendingSeekMs = 0;
  bool _disposed = false;

  @override
  bool get isReady {
    final c = _controller;
    return c != null && c.value.isInitialized;
  }

  @override
  String? get currentPath => _controller?.dataSource;

  @override
  int get positionMs => _controller?.value.position.inMilliseconds ?? 0;

  @override
  bool get isPlaying => _controller?.value.isPlaying ?? false;

  @override
  Size? get videoSize {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return null;
    final size = c.value.size;
    return size.isEmpty ? null : size;
  }

  @override
  Future<void> open(String filePath) async {
    final previous = _controller;
    _controller = null;
    if (previous != null) {
      try {
        await previous.pause();
      } catch (_) {}
      try {
        await previous.dispose();
      } catch (_) {}
    }
    if (_disposed) return;
    final controller = VideoPlayerController.file(
      File(filePath),
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
    );
    _controller = controller;
    await controller.initialize();
    if (_disposed) {
      await controller.dispose();
      return;
    }
    await controller.setLooping(false);
    await controller.setVolume(_volume);
    await controller.setPlaybackSpeed(_speed);
    if (_pendingSeekMs > 0) {
      await controller.seekTo(Duration(milliseconds: _pendingSeekMs));
    }
  }

  @override
  Future<void> play() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    await c.play();
  }

  @override
  Future<void> pause() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) await c.pause();
  }

  @override
  Future<void> seekTo(int positionMs) async {
    _pendingSeekMs = positionMs;
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    await c.seekTo(Duration(milliseconds: positionMs < 0 ? 0 : positionMs));
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed.clamp(minSpeed, maxSpeed).toDouble();
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    await c.setPlaybackSpeed(_speed);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0).toDouble();
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    await c.setVolume(_volume);
  }

  @override
  Widget buildView({BoxFit fit = BoxFit.contain}) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return const SizedBox.shrink();
    final size = c.value.size;
    if (size.isEmpty) return VideoPlayer(c);
    return FittedBox(
      fit: fit,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: VideoPlayer(c),
      ),
    );
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final c = _controller;
    _controller = null;
    if (c != null) {
      try {
        await c.dispose();
      } catch (_) {}
    }
  }
}
