import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';

/// What a snapped time was aligned to.
enum SnapKind {
  /// The playhead position.
  playhead,

  /// The start or end of a clip.
  clipEdge,

  /// The start of the timeline (time zero).
  zero,

  /// The nearest frame boundary. Used when no stronger target is in range.
  frameGrid,
}

/// One time a drag can snap to.
class SnapCandidate {
  const SnapCandidate({
    required this.timeMs,
    required this.kind,
    this.trackId,
    this.clipId,
  });

  final int timeMs;
  final SnapKind kind;
  final String? trackId;
  final String? clipId;

  @override
  String toString() => 'SnapCandidate($timeMs, ${kind.name})';
}

/// Result of a snap operation.
class SnapResult {
  const SnapResult({
    required this.rawMs,
    required this.timeMs,
    required this.kind,
    this.clipId,
  });

  final int rawMs;
  final int timeMs;
  final SnapKind kind;

  /// Clip whose edge was used, when [kind] is [SnapKind.clipEdge].
  final String? clipId;

  bool get snapped => kind != SnapKind.frameGrid || rawMs == timeMs;
}

/// Snapping context for one project: the target list plus the rules.
///
/// [snap] works in fixed priority: the nearest of playhead, clip edges and
/// time zero wins when it is within [thresholdMs]; otherwise the time snaps to
/// the nearest frame boundary. Results never go below zero.
class TimelineSnapContext {
  TimelineSnapContext({required this.fps, required this.candidates});

  /// Builds the target list for [project]: the playhead (when given), time zero
  /// and the start and end of every clip that is not excluded.
  factory TimelineSnapContext.forProject(
    Project project, {
    int? playheadMs,
    Set<String> excludeClipIds = const {},
    bool includeZero = true,
  }) {
    final candidates = <SnapCandidate>[];
    if (includeZero) {
      candidates.add(const SnapCandidate(timeMs: 0, kind: SnapKind.zero));
    }
    if (playheadMs != null && playheadMs >= 0) {
      candidates.add(
        SnapCandidate(timeMs: playheadMs, kind: SnapKind.playhead),
      );
    }
    for (final track in project.tracks) {
      for (final clip in track.clips) {
        if (excludeClipIds.contains(clip.id)) continue;
        if (clip.timelineDurationMs <= 0) continue;
        candidates.add(
          SnapCandidate(
            timeMs: clip.timelineStartMs,
            kind: SnapKind.clipEdge,
            trackId: track.id,
            clipId: clip.id,
          ),
        );
        candidates.add(
          SnapCandidate(
            timeMs: clip.timelineEndMs,
            kind: SnapKind.clipEdge,
            trackId: track.id,
            clipId: clip.id,
          ),
        );
      }
    }
    return TimelineSnapContext(
      fps: project.settings.fps,
      candidates: candidates,
    );
  }

  final int fps;
  final List<SnapCandidate> candidates;

  /// Snaps one time value.
  SnapResult snap(int rawMs, {int thresholdMs = 120}) {
    SnapCandidate? best;
    var bestDistance = double.infinity;
    for (final candidate in candidates) {
      final distance = (candidate.timeMs - rawMs).abs().toDouble();
      if (distance > thresholdMs) continue;
      if (distance < bestDistance ||
          (distance == bestDistance &&
              best != null &&
              _priority(candidate) < _priority(best))) {
        best = candidate;
        bestDistance = distance;
      }
    }
    if (best != null) {
      return SnapResult(
        rawMs: rawMs,
        timeMs: best.timeMs < 0 ? 0 : best.timeMs,
        kind: best.kind,
        clipId: best.clipId,
      );
    }
    final frameSnapped = snapToFrame(rawMs, fps);
    return SnapResult(
      rawMs: rawMs,
      timeMs: frameSnapped,
      kind: SnapKind.frameGrid,
    );
  }

  /// Snaps a clip move. Both edges of the moving clip ([rawStartMs] and
  /// `rawStartMs + durationMs`) compete for the nearest target; the closer edge
  /// wins. Without a target in range the start snaps to the frame grid.
  SnapResult snapClipMove({
    required int rawStartMs,
    required int durationMs,
    int thresholdMs = 120,
  }) {
    final startSnap = _nearestCandidate(rawStartMs, thresholdMs);
    final endSnap = _nearestCandidate(rawStartMs + durationMs, thresholdMs);

    final startDistance = startSnap == null
        ? double.infinity
        : (startSnap.timeMs - rawStartMs).abs().toDouble();
    final endDistance = endSnap == null
        ? double.infinity
        : (endSnap.timeMs - (rawStartMs + durationMs)).abs().toDouble();

    if (startSnap == null && endSnap == null) {
      return SnapResult(
        rawMs: rawStartMs,
        timeMs: snapToFrame(rawStartMs, fps),
        kind: SnapKind.frameGrid,
      );
    }
    if (startSnap != null && startDistance <= endDistance) {
      return SnapResult(
        rawMs: rawStartMs,
        timeMs: startSnap.timeMs < 0 ? 0 : startSnap.timeMs,
        kind: startSnap.kind,
        clipId: startSnap.clipId,
      );
    }
    final snapped = endSnap!.timeMs - durationMs;
    if (snapped < 0) {
      return SnapResult(rawMs: rawStartMs, timeMs: 0, kind: SnapKind.zero);
    }
    return SnapResult(
      rawMs: rawStartMs,
      timeMs: snapped,
      kind: endSnap.kind,
      clipId: endSnap.clipId,
    );
  }

  SnapCandidate? _nearestCandidate(int timeMs, int thresholdMs) {
    SnapCandidate? best;
    var bestDistance = double.infinity;
    for (final candidate in candidates) {
      final distance = (candidate.timeMs - timeMs).abs().toDouble();
      if (distance > thresholdMs) continue;
      if (distance < bestDistance ||
          (distance == bestDistance &&
              best != null &&
              _priority(candidate) < _priority(best))) {
        best = candidate;
        bestDistance = distance;
      }
    }
    return best;
  }

  static int _priority(SnapCandidate candidate) => switch (candidate.kind) {
    SnapKind.playhead => 0,
    SnapKind.clipEdge => 1,
    SnapKind.zero => 2,
    SnapKind.frameGrid => 3,
  };
}

/// Snaps a clip's head or tail edge while trimming. [rawEdgeMs] is the moving
/// edge; only clip edges (not the clip being trimmed) and the playhead compete.
SnapResult snapTrimEdge(
  Project project, {
  required int rawEdgeMs,
  required String trimmedClipId,
  int? playheadMs,
  int thresholdMs = 120,
  int? minMs,
  int? maxMs,
}) {
  final context = TimelineSnapContext.forProject(
    project,
    playheadMs: playheadMs,
    excludeClipIds: {trimmedClipId},
    includeZero: false,
  );
  var result = context.snap(rawEdgeMs, thresholdMs: thresholdMs);
  if (minMs != null && result.timeMs < minMs) {
    result = SnapResult(
      rawMs: rawEdgeMs,
      timeMs: minMs,
      kind: SnapKind.clipEdge,
    );
  }
  if (maxMs != null && result.timeMs > maxMs) {
    result = SnapResult(
      rawMs: rawEdgeMs,
      timeMs: maxMs,
      kind: SnapKind.clipEdge,
    );
  }
  return result;
}

/// Convenience: the clip edges of [project] as plain times, optionally
/// excluding some clips.
List<int> clipEdgeTimes(
  Project project, {
  Set<String> excludeClipIds = const {},
}) {
  final times = <int>{0};
  for (final track in project.tracks) {
    for (final clip in track.clips) {
      if (excludeClipIds.contains(clip.id)) continue;
      if (clip.timelineDurationMs <= 0) continue;
      times
        ..add(clip.timelineStartMs)
        ..add(clip.timelineEndMs);
    }
  }
  return times.toList()..sort();
}

/// Makes sure clip start/end times used by the editor stay on frame boundaries.
int frameAlignedDurationMs(TimelineClip clip, int fps) =>
    snapToFrame(clip.timelineDurationMs, fps);
