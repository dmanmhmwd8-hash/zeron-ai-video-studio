import 'package:material_ui/material_ui.dart';

/// The small video surface the editor talks to. The production implementation
/// is [VideoPlayerAdapter] over the `video_player` plugin (ExoPlayer on
/// Android, AVPlayer on iOS, native playback on desktop); tests use a fake.
///
/// The adapter plays exactly one file at a time. The editor opens the primary
/// video clip at the playhead and keeps it in sync with the timeline clock.
abstract interface class PreviewPlayerAdapter {
  /// True once a file is open and its first frame is ready.
  bool get isReady;

  /// Absolute path of the open file, or null.
  String? get currentPath;

  /// Current playback position of the open file in milliseconds.
  int get positionMs;

  bool get isPlaying;

  /// Video size in pixels of the open file, when known.
  Size? get videoSize;

  /// Opens [filePath] and waits until it can render a frame.
  Future<void> open(String filePath);

  Future<void> play();

  Future<void> pause();

  Future<void> seekTo(int positionMs);

  /// Playback rate. Values outside what the platform supports are clamped.
  Future<void> setSpeed(double speed);

  /// Linear volume between 0 and 1.
  Future<void> setVolume(double volume);

  /// The video surface, fitted inside the available space.
  Widget buildView({BoxFit fit = BoxFit.contain});

  Future<void> dispose();
}

/// Creates the preview player used by the editing workspace.
typedef PreviewPlayerFactory = PreviewPlayerAdapter Function();
