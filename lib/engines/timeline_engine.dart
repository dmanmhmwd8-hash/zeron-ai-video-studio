import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_validation.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Result of a timeline edit: the new immutable project plus what changed.
class TimelineEditResult {
  const TimelineEditResult({
    required this.project,
    this.affectedTrackIds = const [],
    this.affectedClipIds = const [],
  });

  final Project project;
  final List<String> affectedTrackIds;
  final List<String> affectedClipIds;
}

/// The timeline model operations: adding, moving, trimming and splitting
/// clips and tracks, and attaching transitions.
///
/// The engine is pure: every method takes a [Project] and returns a new one.
/// It never touches the disk; the caller hands the result to the repository.
/// Phase 1 defines the contract only. The timeline editor uses it in Phase 2.
abstract interface class TimelineEngine {
  TimelineEditResult addTrack(Project project, TimelineTrack track, {int? index});

  TimelineEditResult removeTrack(Project project, String trackId);

  TimelineEditResult updateTrack(Project project, TimelineTrack track);

  TimelineEditResult addClip(Project project, String trackId, TimelineClip clip);

  TimelineEditResult updateClip(Project project, String trackId, TimelineClip clip);

  /// Removes a clip. Transitions attached to it are removed as well.
  TimelineEditResult removeClip(Project project, String trackId, String clipId);

  /// Moves [clipId] to [toTrackId] at [timelineStartMs]. The target track type
  /// must accept the clip, otherwise the engine throws an [EngineException].
  TimelineEditResult moveClip(
    Project project,
    String clipId, {
    required String toTrackId,
    required int timelineStartMs,
  });

  /// Splits the clip that covers [atTimelineMs] into two clips that share the
  /// source range, keeping effects, keyframes and style.
  TimelineEditResult splitClip(Project project, String clipId, {required int atTimelineMs});

  TimelineEditResult setTransition(Project project, String trackId, TransitionInstance transition);

  TimelineEditResult removeTransition(Project project, String trackId, String transitionId);

  /// Clips that are visible at [timelineMs], bottom layer first.
  List<TimelineClip> clipsAt(Project project, int timelineMs);

  /// Total timeline length in milliseconds.
  int durationMs(Project project);

  /// Same rules as `validateProject`, exposed on the engine for editors that
  /// want to preview problems before saving.
  List<ProjectValidationIssue> validate(Project project);
}
