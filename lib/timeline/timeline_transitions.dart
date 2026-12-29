import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Transition kinds supported by the preview and the export.
enum TransitionKind { crossDissolve, fadeToBlack, slide, wipe, zoom }

/// Shortest transition the editor allows.
const int minTransitionMs = 100;

/// Longest transition the editor allows.
const int maxTransitionMs = 5000;

/// Identifier stored in [TransitionInstance.transitionType].
String transitionKindId(TransitionKind kind) => switch (kind) {
  TransitionKind.crossDissolve => 'crossDissolve',
  TransitionKind.fadeToBlack => 'fadeToBlack',
  TransitionKind.slide => 'slide',
  TransitionKind.wipe => 'wipe',
  TransitionKind.zoom => 'zoom',
};

/// Parses the stored identifier. Returns null for unknown identifiers.
TransitionKind? transitionKindFromId(String id) => switch (id) {
  'crossDissolve' => TransitionKind.crossDissolve,
  'fadeToBlack' => TransitionKind.fadeToBlack,
  'slide' => TransitionKind.slide,
  'wipe' => TransitionKind.wipe,
  'zoom' => TransitionKind.zoom,
  _ => null,
};

/// FFmpeg `xfade` transition name for [kind].
String xfadeTransitionName(TransitionKind kind) => switch (kind) {
  TransitionKind.crossDissolve => 'fade',
  TransitionKind.fadeToBlack => 'fadeblack',
  TransitionKind.slide => 'slideleft',
  TransitionKind.wipe => 'wipeleft',
  TransitionKind.zoom => 'zoomin',
};

/// A transition that is valid for its pair of clips.
class ResolvedTransition {
  const ResolvedTransition({
    required this.trackId,
    required this.from,
    required this.to,
    required this.kind,
    required this.durationMs,
  });

  final String trackId;
  final TimelineClip from;
  final TimelineClip to;
  final TransitionKind kind;

  /// Effective duration after clamping to both clips.
  final int durationMs;

  /// Timeline time where the cut sits (`to.timelineStartMs`).
  int get cutMs => to.timelineStartMs;

  /// The transition window: `[cutMs, cutMs + durationMs)`. The "from" clip is
  /// held (last frame cloned) for this window; the "to" clip fades or slides
  /// in over it. No clip moves.
  int get startMs => cutMs;
  int get endMs => cutMs + durationMs;

  /// Progress through the transition at [timelineMs]: 0 before the window,
  /// 0..1 inside, 1 after.
  double progressAt(int timelineMs) {
    if (timelineMs <= startMs) return 0;
    if (timelineMs >= endMs) return 1;
    return (timelineMs - startMs) / durationMs;
  }

  /// True when [timelineMs] lies inside the window.
  bool contains(int timelineMs) => timelineMs >= startMs && timelineMs < endMs;
}

/// Effective duration of a transition between [from] and [to]: clamped to the
/// range [minTransitionMs, maxTransitionMs] and to the shorter of the two
/// clips. Returns 0 when the pair cannot carry a transition.
int effectiveTransitionDurationMs(
  TimelineClip from,
  TimelineClip to,
  int requestedMs,
) {
  final maxByClips = math.min(from.timelineDurationMs, to.timelineDurationMs);
  if (maxByClips < minTransitionMs) return 0;
  final upper = math.min(maxTransitionMs, maxByClips);
  final lower = math.min(minTransitionMs, upper);
  return requestedMs.clamp(lower, upper);
}

/// True when [from] ends exactly where [to] starts.
bool clipsAreAdjacent(TimelineClip from, TimelineClip to) =>
    from.timelineStartMs < to.timelineStartMs &&
    from.timelineDurationMs > 0 &&
    to.timelineDurationMs > 0 &&
    from.timelineEndMs == to.timelineStartMs;

/// Resolves the transitions stored on [track] into effective windows. Entries
/// whose clips are missing, not adjacent or whose kind is unknown are ignored.
List<ResolvedTransition> resolvedTransitions(TimelineTrack track) {
  if (track.transitions.isEmpty) return const [];
  final byId = <String, TimelineClip>{for (final c in track.clips) c.id: c};
  final result = <ResolvedTransition>[];
  for (final t in track.transitions) {
    final from = byId[t.fromClipId];
    final to = byId[t.toClipId];
    if (from == null || to == null) continue;
    final kind = transitionKindFromId(t.transitionType);
    if (kind == null) continue;
    if (!clipsAreAdjacent(from, to)) continue;
    final duration = effectiveTransitionDurationMs(from, to, t.durationMs);
    if (duration <= 0) continue;
    result.add(
      ResolvedTransition(
        trackId: track.id,
        from: from,
        to: to,
        kind: kind,
        durationMs: duration,
      ),
    );
  }
  result.sort((a, b) => a.startMs.compareTo(b.startMs));
  return result;
}

/// The transition whose window covers [timelineMs] on [track], or null.
ResolvedTransition? transitionAt(TimelineTrack track, int timelineMs) {
  for (final t in resolvedTransitions(track)) {
    if (t.contains(timelineMs)) return t;
  }
  return null;
}
