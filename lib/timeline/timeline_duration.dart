import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Time helpers shared by the timeline engine, the editor and the tests.
///
/// All times are whole milliseconds on the timeline. A clip occupies the
/// half-open range `[timelineStartMs, timelineEndMs)`.

/// Length of one frame at [fps], rounded to whole milliseconds.
int frameDurationMs(int fps) => fps <= 0 ? 0 : (1000 / fps).round();

/// Total length of the timeline: the end of the last clip on any track.
int timelineDurationMs(Project project) {
  var result = 0;
  for (final track in project.tracks) {
    final end = trackDurationMs(track);
    if (end > result) result = end;
  }
  return result;
}

/// End of the last clip on [track], in milliseconds.
int trackDurationMs(TimelineTrack track) {
  var result = 0;
  for (final clip in track.clips) {
    final end = clip.timelineEndMs;
    if (end > result) result = end;
  }
  return result;
}

/// Time a clip occupies on the timeline (`durationMs / speed`, rounded).
int clipTimelineDurationMs(TimelineClip clip) => clip.timelineDurationMs;

/// Rounds [timeMs] to the nearest frame boundary for [fps].
int snapToFrame(int timeMs, int fps) {
  if (fps <= 0) return math.max(0, timeMs);
  final frame = 1000 / fps;
  final snapped = (timeMs / frame).round() * frame;
  return math.max(0, snapped.round());
}

/// Rounds [timeMs] down to the start of its frame for [fps].
int floorToFrame(int timeMs, int fps) {
  if (fps <= 0) return math.max(0, timeMs);
  final frame = 1000 / fps;
  return math.max(0, ((timeMs + 1e-6) / frame).floor() * frame).round();
}

/// Source time (ms) a clip plays at timeline time [timelineMs].
///
/// Returns null when the clip does not cover [timelineMs].
double? clipSourceTimeAt(TimelineClip clip, int timelineMs) {
  final duration = clip.timelineDurationMs;
  if (duration <= 0) return null;
  if (timelineMs < clip.timelineStartMs || timelineMs >= clip.timelineEndMs) {
      return null;
  }
  final local = timelineMs - clip.timelineStartMs;
  return clip.startInSourceMs + local * clip.speed;
}

/// Source time clamped to the clip's own source range, for decoder seeks.
///
/// A seek to the exact last millisecond of a source can return no frame, so
/// the value stops one millisecond before the clip's source end.
int clipSourceSeekMs(TimelineClip clip, int timelineMs) {
  final duration = clip.timelineDurationMs;
  if (duration <= 0) return clip.startInSourceMs;
  final local = (timelineMs - clip.timelineStartMs).clamp(0, duration - 1);
  final raw = clip.startInSourceMs + (local * clip.speed).round();
  final last = clip.startInSourceMs + math.max(0, clip.durationMs - 1);
  return raw.clamp(clip.startInSourceMs, last).toInt();
}
