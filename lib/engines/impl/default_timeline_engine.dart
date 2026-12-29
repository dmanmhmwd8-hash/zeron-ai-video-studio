import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/timeline_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_validation.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart' as ops;
import 'package:zeron_ai_video_studio/timeline/timeline_resolver.dart';

/// The Phase 2 [TimelineEngine]: pure Dart over the project value. Every
/// method returns a new project; the caller saves it through the repository.
class DefaultTimelineEngine implements TimelineEngine {
  DefaultTimelineEngine({IdGenerator? idGenerator}) : _ids = idGenerator ?? IdGenerator();

  final IdGenerator _ids;

  @override
  TimelineEditResult addTrack(Project project, TimelineTrack track, {int? index}) {
    final next = ops.addTrack(project, track, index: index);
    return TimelineEditResult(project: next, affectedTrackIds: [track.id]);
  }

  @override
  TimelineEditResult removeTrack(Project project, String trackId) {
    final next = ops.removeTrack(project, trackId);
    return TimelineEditResult(project: next, affectedTrackIds: [trackId]);
  }

  @override
  TimelineEditResult updateTrack(Project project, TimelineTrack track) {
    final next = ops.updateTrack(project, track);
    return TimelineEditResult(project: next, affectedTrackIds: [track.id]);
  }

  @override
  TimelineEditResult addClip(Project project, String trackId, TimelineClip clip) {
    final next = ops.addClip(project, trackId, clip);
    return TimelineEditResult(project: next, affectedTrackIds: [trackId], affectedClipIds: [clip.id]);
  }

  @override
  TimelineEditResult updateClip(Project project, String trackId, TimelineClip clip) {
    final next = ops.updateClip(project, trackId, clip);
    return TimelineEditResult(project: next, affectedTrackIds: [trackId], affectedClipIds: [clip.id]);
  }

  @override
  TimelineEditResult removeClip(Project project, String trackId, String clipId) {
    final next = ops.removeClip(project, trackId, clipId);
    return TimelineEditResult(project: next, affectedTrackIds: [trackId], affectedClipIds: [clipId]);
  }

  @override
  TimelineEditResult moveClip(
    Project project,
    String clipId, {
    required String toTrackId,
    required int timelineStartMs,
  }) {
    final from = ops.findClip(project, clipId);
    final next = ops.moveClip(project, clipId, toTrackId: toTrackId, timelineStartMs: timelineStartMs);
    return TimelineEditResult(
      project: next,
      affectedTrackIds: [if (from != null && from.track.id != toTrackId) from.track.id, toTrackId],
      affectedClipIds: [clipId],
    );
  }

  @override
  TimelineEditResult splitClip(Project project, String clipId, {required int atTimelineMs}) {
    final before = ops.findClip(project, clipId);
    if (before == null) throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
    final existingIds = {for (final clip in project.allClips) clip.id};
    final next = ops.splitClip(project, clipId, atTimelineMs: atTimelineMs, newId: () => _ids.next('c'));
    final created = [
      for (final clip in next.allClips)
        if (!existingIds.contains(clip.id)) clip.id,
    ];
    return TimelineEditResult(
      project: next,
      affectedTrackIds: [before.track.id],
      affectedClipIds: [clipId, ...created],
    );
  }

  @override
  TimelineEditResult setTransition(Project project, String trackId, TransitionInstance transition) {
    final index = project.tracks.indexWhere((t) => t.id == trackId);
    if (index < 0) throw EngineException('track_not_found', 'Track "$trackId" does not exist.');
    final track = project.tracks[index];
    if (track.locked) throw EngineException('track_locked', 'Track "${track.name}" is locked.');
    if (transition.durationMs <= 0) {
      throw const EngineException('invalid_edit', 'Transition duration must be greater than zero.');
    }
    final clipIds = {for (final clip in track.clips) clip.id};
    if (!clipIds.contains(transition.fromClipId) || !clipIds.contains(transition.toClipId)) {
      throw const EngineException('invalid_edit', 'A transition needs two clips on the same track.');
    }
    final existing = track.transitions.indexWhere((t) => t.id == transition.id);
    final transitions = [...track.transitions];
    if (existing >= 0) {
      transitions[existing] = transition;
    } else {
      transitions.add(transition);
    }
    final tracks = [...project.tracks];
    tracks[index] = track.copyWith(transitions: transitions);
    return TimelineEditResult(project: project.copyWith(tracks: tracks), affectedTrackIds: [trackId]);
  }

  @override
  TimelineEditResult removeTransition(Project project, String trackId, String transitionId) {
    final index = project.tracks.indexWhere((t) => t.id == trackId);
    if (index < 0) throw EngineException('track_not_found', 'Track "$trackId" does not exist.');
    final track = project.tracks[index];
    if (track.locked) throw EngineException('track_locked', 'Track "${track.name}" is locked.');
    final tracks = [...project.tracks];
    tracks[index] = track.copyWith(
      transitions: [for (final t in track.transitions) if (t.id != transitionId) t],
    );
    return TimelineEditResult(project: project.copyWith(tracks: tracks), affectedTrackIds: [trackId]);
  }

  @override
  List<TimelineClip> clipsAt(Project project, int timelineMs) =>
      [for (final resolved in resolveTimeline(project, timelineMs).visibleClips) resolved.clip];

  @override
  int durationMs(Project project) => timelineDurationMs(project);

  @override
  List<ProjectValidationIssue> validate(Project project) => validateProject(project);
}
