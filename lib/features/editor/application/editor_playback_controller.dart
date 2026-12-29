import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'package:zeron_ai_video_studio/features/editor/application/editor_workspace_controller.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/player/preview_player_adapter.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_resolver.dart';

/// The clip the preview player currently shows as the base video layer.
class PreviewClip {
  const PreviewClip({required this.clip, required this.track, required this.media, required this.path});

  final TimelineClip clip;
  final TimelineTrack track;
  final MediaSource media;
  final String path;
}

/// Drives the preview player from the timeline clock.
///
/// The timeline playhead is the master clock. A [Ticker] advances it while
/// playing; the player opens the primary video clip under the playhead, seeks
/// it to the speed-aware source time and is corrected when it drifts by more
/// than [driftToleranceMs]. Gaps, images and text do not need the player: the
/// clock keeps running and the player pauses.
///
/// Live preview limits (honest list):
/// * One video file is decoded at a time: the base video clip on the primary
///   video track (or a single video clip in the timeline). Video clips on
///   other tracks (PiP / overlay) are not decoded live.
/// * Audio of the base video clip plays through the player (volume = clip
///   volume times track volume, muted to 0 by the mute button). Other audio
///   tracks are not mixed live.
class EditorPlaybackController extends ChangeNotifier {
  EditorPlaybackController({
    required this.workspace,
    required this.player,
    this.driftToleranceMs = 280,
  }) {
    _ticker = Ticker(_onTick, debugLabel: 'editorPlayback');
  }

  final EditorWorkspaceController workspace;
  final PreviewPlayerAdapter player;
  final int driftToleranceMs;

  late final Ticker _ticker;
  Duration _lastElapsed = Duration.zero;
  bool _muted = false;
  String? _activeClipId;
  String? _activeMediaId;
  String? _activePath;
  int _loadToken = 0;
  String? _playerError;
  bool _syncScheduled = false;
  bool _disposed = false;

  bool get isMuted => _muted;
  String? get playerError => _playerError;

  /// Clip id of the video shown as the live base layer, or null.
  String? get activeClipId => _activeClipId;
  String? get activeMediaId => _activeMediaId;

  /// True when the player has a decoded file ready to draw.
  bool get hasActiveVideo => _activeClipId != null && player.isReady;

  /// True when the live preview currently plays from a proxy file.
  bool get isProxyActive => workspace.isProxyPreview(_activeMediaId);

  /// True when the active clip's media needs a proxy that is still building.
  bool get isProxyPending {
    final project = workspace.project;
    final mediaId = _activeMediaId;
    if (project == null || mediaId == null) return false;
    final media = project.mediaById(mediaId);
    return media != null && workspace.isProxyPending(media);
  }

  /// The base video clip at [timelineMs]: the topmost visible clip whose
  /// source is a video file on track layer order (prefers a clip on a video
  /// track).
  PreviewClip? baseVideoClipAt(int timelineMs) {
    final project = workspace.project;
    if (project == null) return null;
    final resolution = resolveTimeline(project, timelineMs);
    for (final resolved in resolution.visibleClips.reversed) {
      final clip = resolved.clip;
      final ref = clip.sourceRef;
      final media = ref == null ? null : project.mediaById(ref);
      if (media == null || media.type != MediaType.video) continue;
      if (workspace.pathFor(media) == null) continue;
      // The proxy when one is ready, the original file otherwise.
      final source = workspace.previewFor(media);
      return PreviewClip(clip: clip, track: resolved.track, media: media, path: source.path);
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Transport controls
  // ---------------------------------------------------------------------------

  Future<void> togglePlay() async {
    if (workspace.isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> play() async {
    final project = workspace.project;
    if (project == null) return;
    final duration = workspace.timelineDurationMs;
    if (duration <= 0) return;
    if (workspace.playheadMs >= duration) {
      workspace.setPlayhead(0);
    }
    workspace.setPlaying(true);
    _playerError = null;
    _lastElapsed = Duration.zero;
    if (!_ticker.isActive) {
      _ticker.start();
    }
    notifyListeners();
    await _followPlayhead(playing: true);
  }

  Future<void> pause() async {
    if (_ticker.isActive) _ticker.stop(canceled: true);
    workspace.setPlaying(false);
    try {
      await player.pause();
    } catch (_) {}
    notifyListeners();
  }

  /// User scrub (timeline ruler, playhead drag, seek bar). Pauses playback and
  /// moves the preview to [timelineMs].
  Future<void> seekFromUser(int timelineMs) async {
    if (workspace.isPlaying) {
      await pause();
    }
    workspace.setPlayhead(timelineMs);
    await syncPausedPreview();
  }

  /// Moves the playhead while paused without pausing (used after edits).
  Future<void> refreshPreview() async {
    if (workspace.isPlaying) return;
    await syncPausedPreview();
  }

  /// Steps one frame forward ([direction] 1) or back (-1) and pauses.
  Future<void> stepFrame(int direction) async {
    final project = workspace.project;
    if (project == null) return;
    final frame = frameDurationMs(project.settings.fps);
    final step = frame <= 0 ? 33 : frame;
    if (workspace.isPlaying) await pause();
    await seekFromUser(workspace.playheadMs + direction * step);
  }

  Future<void> toggleMute() async {
    _muted = !_muted;
    notifyListeners();
    await _applyVolume();
  }

  /// Called by the workspace after the project changed (command, undo, redo).
  void onProjectChanged() {
    if (workspace.isPlaying) {
      // The next tick re-reads the timeline and corrects the player.
      return;
    }
    _schedulePausedSync();
  }

  /// Called when the preview source of [mediaId] changed (proxy is ready).
  void onPreviewSourceChanged(String mediaId) {
    if (mediaId != _activeMediaId) return;
    final media = workspace.project?.mediaById(mediaId);
    if (media == null) return;
    if (_activePath != null && _activePath == workspace.previewFor(media).path) {
      return;
    }
    if (workspace.isPlaying) {
      // The next clip activation picks the proxy; seeking now would glitch.
      return;
    }
    _activePath = null;
    _schedulePausedSync();
  }

  void _schedulePausedSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    scheduleMicrotask(() async {
      _syncScheduled = false;
      if (_disposed || workspace.isPlaying) return;
      await syncPausedPreview();
    });
  }

  /// Opens/seeks the player so it shows the frame at the current playhead.
  Future<void> syncPausedPreview() async {
    if (workspace.isPlaying) return;
    final target = baseVideoClipAt(workspace.playheadMs);
    if (target == null) {
      _activeClipId = null;
      _activeMediaId = null;
      try {
        await player.pause();
      } catch (_) {}
      notifyListeners();
      return;
    }
    await _activate(target, workspace.playheadMs, playing: false);
  }

  // ---------------------------------------------------------------------------
  // Ticker loop
  // ---------------------------------------------------------------------------

  void _onTick(Duration elapsed) {
    if (_disposed || !workspace.isPlaying) return;
    final delta = elapsed - _lastElapsed;
    _lastElapsed = elapsed;
    if (delta <= Duration.zero) return;
    final deltaMs = delta.inMicroseconds / 1000.0;
    final duration = workspace.timelineDurationMs;
    if (duration <= 0) {
      unawaited(pause());
      return;
    }
    final next = (workspace.playheadMs + deltaMs).round();
    if (next >= duration) {
      workspace.setPlayhead(duration);
      unawaited(pause());
      return;
    }
    workspace.setPlayhead(next);
    unawaited(_followPlayhead(playing: true));
  }

  Future<void> _followPlayhead({required bool playing}) async {
    final target = baseVideoClipAt(workspace.playheadMs);
    if (target == null) {
      if (_activeClipId != null) {
        _activeClipId = null;
        _activeMediaId = null;
        try {
          await player.pause();
        } catch (_) {}
      }
      return;
    }
    final currentPath = target.path;
    if (_activeClipId != target.clip.id || _activePath != currentPath) {
      await _activate(target, workspace.playheadMs, playing: playing);
      return;
    }
    if (!player.isReady) return;
    final expected = clipSourceSeekMs(target.clip, workspace.playheadMs);
    final actual = player.positionMs;
    if ((expected - actual).abs() > driftToleranceMs) {
      try {
        await player.seekTo(expected);
      } catch (_) {}
    }
    if (playing && !player.isPlaying) {
      try {
        await player.play();
      } catch (_) {}
    }
  }

  Future<void> _activate(PreviewClip target, int timelineMs, {required bool playing}) async {
    final token = ++_loadToken;
    final sourceMs = clipSourceSeekMs(target.clip, timelineMs);
    // Mark the media as active before the first await so a proxy that becomes
    // ready while the original is opening is not ignored: its notification
    // schedules a fresh sync, which then opens the proxy.
    _activeMediaId = target.media.id;
    try {
      if (_activePath != target.path || !player.isReady) {
        await player.open(target.path);
        if (token != _loadToken || _disposed) return;
        _activePath = target.path;
      }
      await player.setSpeed(target.clip.speed);
      await _applyVolume(target);
      await player.seekTo(sourceMs);
      if (token != _loadToken || _disposed) return;
      if (playing) {
        await player.play();
      } else {
        await player.pause();
      }
      _activeClipId = target.clip.id;
      _activeMediaId = target.media.id;
      _playerError = null;
    } catch (error) {
      if (_disposed) return;
      _playerError = error.toString();
      _activeClipId = null;
      _activeMediaId = null;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _applyVolume([PreviewClip? target]) async {
    double volume = _muted ? 0 : 1;
    if (!_muted) {
      final clip = target?.clip;
      if (clip != null) {
        volume = (clip.volume * (target?.track.volume ?? 1)).clamp(0.0, 1.0).toDouble();
      }
    }
    try {
      await player.setVolume(volume);
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    if (_ticker.isActive) _ticker.stop(canceled: true);
    _ticker.stop(canceled: true);
    _ticker.dispose();
    unawaited(player.dispose());
    super.dispose();
  }
}
