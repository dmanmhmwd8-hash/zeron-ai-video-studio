import 'dart:math' as math;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/keyframe_eval.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_transitions.dart';

/// Pure timeline operations. Every function takes a [Project] and returns a
/// new [Project]; nothing touches the disk and nothing is mutated.
///
/// Errors are reported as [EngineException] with a stable `code`:
/// `track_not_found`, `clip_not_found`, `track_locked`, `track_not_compatible`,
/// `overlap_not_allowed`, `duplicate_clip_id`, `duplicate_track_id`,
/// `source_out_of_range`, `cannot_split`, `invalid_clip`, `invalid_edit`,
/// `invalid_track`.

const double minClipSpeed = 0.1;
const double maxClipSpeed = 100;
const double maxClipVolume = 2;
const double maxTrackVolume = 2;

/// Where a clip lives inside a project.
class ClipLocation {
  const ClipLocation({
    required this.trackIndex,
    required this.track,
    required this.clipIndex,
    required this.clip,
  });

  final int trackIndex;
  final TimelineTrack track;
  final int clipIndex;
  final TimelineClip clip;
}

/// The first video track is the primary track. It rejects overlaps; every
/// other track allows gaps and overlaps.
bool isPrimaryVideoTrack(Project project, TimelineTrack track) {
  for (final candidate in project.tracks) {
    if (candidate.type == TrackType.video) return candidate.id == track.id;
  }
  return false;
}

TimelineTrack? trackById(Project project, String trackId) {
  for (final track in project.tracks) {
    if (track.id == trackId) return track;
  }
  return null;
}

/// Finds a clip in any track by id.
ClipLocation? findClip(Project project, String clipId) {
  for (var t = 0; t < project.tracks.length; t++) {
    final track = project.tracks[t];
    for (var c = 0; c < track.clips.length; c++) {
      if (track.clips[c].id == clipId) {
        return ClipLocation(
          trackIndex: t,
          track: track,
          clipIndex: c,
          clip: track.clips[c],
        );
      }
    }
  }
  return null;
}

/// Finds a clip only on the track [trackId].
ClipLocation? findClipOnTrack(Project project, String trackId, String clipId) {
  for (var t = 0; t < project.tracks.length; t++) {
    final track = project.tracks[t];
    if (track.id != trackId) continue;
    for (var c = 0; c < track.clips.length; c++) {
      if (track.clips[c].id == clipId) {
        return ClipLocation(
          trackIndex: t,
          track: track,
          clipIndex: c,
          clip: track.clips[c],
        );
      }
    }
  }
  return null;
}

/// Whether [track] accepts [clip]: source type against track type, or the
/// clip's generated content (text, subtitle, effect) against the track type.
bool trackAcceptsClip(Project project, TimelineTrack track, TimelineClip clip) {
  if (track.type == TrackType.effect &&
      clip.sourceRef == null &&
      clip.textStyle == null &&
      clip.subtitleStyle == null) {
    return true;
  }
  final ref = clip.sourceRef;
  if (ref != null) {
    final media = project.mediaById(ref);
    if (media == null) return false;
    return switch (media.type) {
      MediaType.video =>
        track.type == TrackType.video ||
            track.type == TrackType.overlay ||
            track.type == TrackType.pictureInPicture,
      MediaType.image =>
        track.type == TrackType.image ||
            track.type == TrackType.video ||
            track.type == TrackType.overlay ||
            track.type == TrackType.pictureInPicture,
      MediaType.audio => track.type == TrackType.audio,
    };
  }
  if (clip.subtitleStyle != null) {
    return track.type == TrackType.subtitle || track.type == TrackType.text;
  }
  if (clip.textStyle != null || clip.extensions['text'] != null) {
    return track.type == TrackType.text ||
        track.type == TrackType.overlay ||
        track.type == TrackType.subtitle;
  }
  return track.type == TrackType.effect || track.type == TrackType.overlay;
}

/// Text content of a text or subtitle clip, stored in `clip.extensions['text']`.
String clipText(TimelineClip clip) {
  final raw = clip.extensions['text'];
  return raw is String ? raw : '';
}

/// Adds a track at [index] (clamped to the track list).
Project addTrack(Project project, TimelineTrack track, {int? index}) {
  if (track.id.isEmpty) {
    throw const EngineException('invalid_track', 'Track id must not be empty.');
  }
  if (project.tracks.any((t) => t.id == track.id)) {
    throw EngineException(
      'duplicate_track_id',
      'A track with id "${track.id}" already exists.',
    );
  }
  if (track.name.trim().isEmpty) {
    throw const EngineException(
      'invalid_track',
      'Track name must not be empty.',
    );
  }
  if (track.volume < 0 || track.volume > maxTrackVolume) {
    throw const EngineException(
      'invalid_track',
      'Track volume must be between 0 and 2.',
    );
  }
  final tracks = [...project.tracks];
  final at = index == null ? tracks.length : index.clamp(0, tracks.length);
  tracks.insert(at, track);
  return project.copyWith(tracks: tracks);
}

/// Removes a track together with its clips. Locked tracks are protected.
Project removeTrack(Project project, String trackId) {
  final index = project.tracks.indexWhere((t) => t.id == trackId);
  if (index < 0) {
      throw EngineException(
        'track_not_found',
        'Track "$trackId" does not exist.',
      );
  }
  _ensureTrackUnlocked(project.tracks[index]);
  final tracks = [...project.tracks]..removeAt(index);
  return project.copyWith(tracks: tracks);
}

/// Moves the track at [fromIndex] to [toIndex]. The first video track stays the
/// primary track only while it remains the first video track in the list.
Project reorderTracks(
  Project project, {
  required int fromIndex,
  required int toIndex,
}) {
  if (fromIndex < 0 || fromIndex >= project.tracks.length) {
    throw EngineException(
      'track_not_found',
      'Track index $fromIndex is out of range.',
    );
  }
  final tracks = [...project.tracks];
  final track = tracks.removeAt(fromIndex);
  final target = toIndex.clamp(0, tracks.length);
  tracks.insert(target, track);
  return project.copyWith(tracks: tracks);
}

/// Replaces the editable metadata of a track (name, flags, volume, height).
/// Clips, effects, transitions and keyframes on the track are kept.
Project updateTrack(Project project, TimelineTrack track) {
  final index = project.tracks.indexWhere((t) => t.id == track.id);
  if (index < 0) {
      throw EngineException(
        'track_not_found',
        'Track "${track.id}" does not exist.',
      );
  }
  if (track.name.trim().isEmpty) {
    throw const EngineException(
      'invalid_track',
      'Track name must not be empty.',
    );
  }
  if (track.volume < 0 || track.volume > maxTrackVolume) {
    throw const EngineException(
      'invalid_track',
      'Track volume must be between 0 and 2.',
    );
  }
  final existing = project.tracks[index];
  final updated = existing.copyWith(
    name: track.name,
    enabled: track.enabled,
    locked: track.locked,
    muted: track.muted,
    solo: track.solo,
    volume: track.volume,
    height: track.height,
    clearHeight: track.height == null,
    extensions: track.extensions,
  );
  return _replaceTrackAt(project, index, updated);
}

/// Sets mute / solo / lock / enabled flags. Allowed on a locked track so that
/// it can be unlocked again.
Project setTrackFlags(
  Project project,
  String trackId, {
  bool? muted,
  bool? solo,
  bool? locked,
  bool? enabled,
}) {
  final index = project.tracks.indexWhere((t) => t.id == trackId);
  if (index < 0) {
      throw EngineException(
        'track_not_found',
        'Track "$trackId" does not exist.',
      );
  }
  final track = project.tracks[index];
  final updated = track.copyWith(
    muted: muted,
    solo: solo,
    locked: locked,
    enabled: enabled,
  );
  return _replaceTrackAt(project, index, updated);
}

/// Adds [clip] to [trackId]. Sorted into the track by start time. The primary
/// video track rejects overlaps with other clips.
Project addClip(Project project, String trackId, TimelineClip clip) {
  final index = project.tracks.indexWhere((t) => t.id == trackId);
  if (index < 0) {
      throw EngineException(
        'track_not_found',
        'Track "$trackId" does not exist.',
      );
  }
  final track = project.tracks[index];
  _ensureTrackUnlocked(track);
  _validateClip(project, clip);
  if (!trackAcceptsClip(project, track, clip)) {
    throw EngineException(
      'track_not_compatible',
      'Track "${track.name}" does not accept this clip.',
    );
  }
  if (project.allClips.any((c) => c.id == clip.id)) {
    throw EngineException(
      'duplicate_clip_id',
      'A clip with id "${clip.id}" already exists.',
    );
  }
  _ensureNoOverlap(project, track, clip, ignoreClipId: null);
  final updated = track.copyWith(clips: _sortedClips([...track.clips, clip]));
  return _replaceTrackAt(project, index, updated);
}

/// Replaces an existing clip on [trackId] with [clip]. Used for property edits
/// that keep the clip on the same track.
Project updateClip(Project project, String trackId, TimelineClip clip) {
  final location = findClipOnTrack(project, trackId, clip.id);
  if (location == null) {
      throw EngineException(
        'clip_not_found',
        'Clip "${clip.id}" is not on track "$trackId".',
      );
  }
  final track = location.track;
  _ensureTrackUnlocked(track);
  _validateClip(project, clip);
  if (!trackAcceptsClip(project, track, clip)) {
    throw EngineException(
      'track_not_compatible',
      'Track "${track.name}" does not accept this clip.',
    );
  }
  _ensureNoOverlap(project, track, clip, ignoreClipId: clip.id);
  final clips = [for (final c in track.clips) c.id == clip.id ? clip : c];
  return _replaceTrackAt(
    project,
    location.trackIndex,
    track.copyWith(clips: _sortedClips(clips)),
  );
}

/// Removes a clip and the transitions attached to it.
Project removeClip(Project project, String trackId, String clipId) {
  final location = findClipOnTrack(project, trackId, clipId);
  if (location == null) {
      throw EngineException(
        'clip_not_found',
        'Clip "$clipId" is not on track "$trackId".',
      );
  }
  final track = location.track;
  _ensureTrackUnlocked(track);
  final clips = [
    for (final c in track.clips)
      if (c.id != clipId) c,
  ];
  final transitions = [
    for (final t in track.transitions)
      if (t.fromClipId != clipId && t.toClipId != clipId) t,
  ];
  return _replaceTrackAt(
    project,
    location.trackIndex,
    track.copyWith(clips: clips, transitions: transitions),
  );
}

/// Removes a clip by id from whichever track holds it.
Project removeClipById(Project project, String clipId) {
  final location = findClip(project, clipId);
  if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
  }
  return removeClip(project, location.track.id, clipId);
}

/// Moves [clipId] to [toTrackId] at [timelineStartMs]. The clip keeps its
/// source range and speed. The target track must accept the clip.
Project moveClip(
  Project project,
  String clipId, {
  required String toTrackId,
  required int timelineStartMs,
}) {
  final location = findClip(project, clipId);
  if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
  }
  final targetIndex = project.tracks.indexWhere((t) => t.id == toTrackId);
  if (targetIndex < 0) {
      throw EngineException(
        'track_not_found',
        'Track "$toTrackId" does not exist.',
      );
  }
  final source = location.track;
  final target = project.tracks[targetIndex];
  _ensureTrackUnlocked(source);
  _ensureTrackUnlocked(target);
  if (targetIndex != location.trackIndex &&
      !trackAcceptsClip(project, target, location.clip)) {
    throw EngineException(
      'track_not_compatible',
      'Track "${target.name}" does not accept this clip.',
    );
  }
  final moved = location.clip.copyWith(
    timelineStartMs: math.max(0, timelineStartMs),
  );
  _validateClip(project, moved);
  _ensureNoOverlap(project, target, moved, ignoreClipId: clipId);

  final tracks = [...project.tracks];
  if (targetIndex == location.trackIndex) {
    final clips = [for (final c in target.clips) c.id == clipId ? moved : c];
    tracks[targetIndex] = target.copyWith(clips: _sortedClips(clips));
  } else {
    tracks[location.trackIndex] = source.copyWith(
      clips: [
        for (final c in source.clips)
          if (c.id != clipId) c,
      ],
      transitions: [
        for (final t in source.transitions)
          if (t.fromClipId != clipId && t.toClipId != clipId) t,
      ],
    );
    tracks[targetIndex] = target.copyWith(
      clips: _sortedClips([...target.clips, moved]),
    );
  }
  return project.copyWith(tracks: tracks);
}

/// Trims the head and/or tail of [clipId] on the timeline.
///
/// [newTimelineStartMs] moves the in-point: the source in-point and the source
/// duration move by `delta * speed`, so the frame under the edge stays the
/// same while the edge moves. [newTimelineEndMs] moves the out-point and
/// rescales the source duration the same way. A trim never goes outside the
/// source media and never produces a clip shorter than one millisecond.
Project trimClip(
  Project project,
  String clipId, {
  int? newTimelineStartMs,
  int? newTimelineEndMs,
}) {
  final location = findClip(project, clipId);
  if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
  }
  final track = location.track;
  _ensureTrackUnlocked(track);
  final clip = location.clip;
  final speed = clip.speed;
  final media = clip.sourceRef == null
      ? null
      : project.mediaById(clip.sourceRef!);
  final mediaDuration = media?.durationMs;

  var start = clip.timelineStartMs;
  var sourceIn = clip.startInSourceMs;
  var sourceDuration = clip.durationMs;

  if (newTimelineStartMs != null) {
    final newStart = math.max(0, newTimelineStartMs);
    if (newStart >= clip.timelineEndMs) {
      throw const EngineException(
        'invalid_edit',
        'The clip must keep a positive duration.',
      );
    }
    final delta = newStart - clip.timelineStartMs;
    final sourceDelta = (delta * speed).round();
    final newSourceIn = clip.startInSourceMs + sourceDelta;
    final newSourceDuration = clip.durationMs - sourceDelta;
    if (newSourceIn < 0) {
      throw const EngineException(
        'source_out_of_range',
        'The in-point cannot move before the start of the source.',
      );
    }
    if (newSourceDuration < 1) {
      throw const EngineException(
        'invalid_edit',
        'The trimmed clip is too short.',
      );
    }
    start = newStart;
    sourceIn = newSourceIn;
    sourceDuration = newSourceDuration;
  }

  if (newTimelineEndMs != null) {
    final currentEnd =
        start + (clip.speed <= 0 ? 0 : (sourceDuration / speed).round());
    final newEnd = math.max(start + 1, newTimelineEndMs);
    final timelineDuration = newEnd - start;
    final newSourceDuration = (timelineDuration * speed).round();
    if (newSourceDuration < 1) {
      throw const EngineException(
        'invalid_edit',
        'The trimmed clip is too short.',
      );
    }
    if (mediaDuration != null && sourceIn + newSourceDuration > mediaDuration) {
      throw const EngineException(
        'source_out_of_range',
        'The out-point cannot move past the end of the source.',
      );
    }
    if (newEnd < currentEnd &&
        newSourceDuration >= sourceDuration &&
        timelineDuration >= (sourceDuration / speed).round()) {
      throw const EngineException(
        'invalid_edit',
        'The trimmed clip is too short.',
      );
    }
    sourceDuration = newSourceDuration;
  }

  final updated = clip.copyWith(
    timelineStartMs: start,
    startInSourceMs: sourceIn,
    durationMs: sourceDuration,
  );
  _validateClip(project, updated);
  _ensureNoOverlap(project, track, updated, ignoreClipId: clip.id);
  final clips = [for (final c in track.clips) c.id == clipId ? updated : c];
  return _replaceTrackAt(
    project,
    location.trackIndex,
    track.copyWith(clips: _sortedClips(clips)),
  );
}

/// Splits the clip at [atTimelineMs] into two adjacent clips. The original clip
/// keeps its id for the left part; the right part gets an id from [newId].
/// Effects, styles and transform are copied to both parts; keyframes are split
/// at the cut and the right keyframes are shifted to the new clip start.
Project splitClip(
  Project project,
  String clipId, {
  required int atTimelineMs,
  required String Function() newId,
}) {
  final location = findClip(project, clipId);
  if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
  }
  final track = location.track;
  _ensureTrackUnlocked(track);
  final clip = location.clip;
  final start = clip.timelineStartMs;
  final end = clip.timelineEndMs;
  if (atTimelineMs <= start || atTimelineMs >= end) {
    throw const EngineException(
      'cannot_split',
      'The split point must be strictly inside the clip.',
    );
  }
  final localMs = atTimelineMs - start;
  final leftSource = (localMs * clip.speed).round();
  final rightSource = clip.durationMs - leftSource;
  if (leftSource < 1 || rightSource < 1) {
    throw const EngineException(
      'cannot_split',
      'The split point is too close to a clip edge.',
    );
  }
  final rightId = _allocateClipId(project, newId);

  final left = clip.copyWith(
    durationMs: leftSource,
    keyframes: [
      for (final k in clip.keyframes)
        if (k.timeMs < localMs) k,
    ],
  );
  final right = TimelineClip(
    id: rightId,
    sourceRef: clip.sourceRef,
    label: clip.label,
    startInSourceMs: clip.startInSourceMs + leftSource,
    timelineStartMs: atTimelineMs,
    durationMs: rightSource,
    speed: clip.speed,
    volume: clip.volume,
    opacity: clip.opacity,
    enabled: clip.enabled,
    transform: clip.transform,
    keyframes: [
      for (final k in clip.keyframes)
        if (k.timeMs >= localMs) k.copyWith(timeMs: k.timeMs - localMs),
    ],
    effects: clip.effects,
    color: clip.color,
    textStyle: clip.textStyle,
    subtitleStyle: clip.subtitleStyle,
    extensions: clip.extensions,
  );
  _validateClip(project, left);
  _validateClip(project, right);

  final trackClips = [
    for (final c in track.clips)
      if (c.id != clipId) c,
    left,
    right,
  ];
  // The two halves are adjacent; on the primary track no other clip can have
  // been inside the original clip's range, so the track stays valid.
  return _replaceTrackAt(
    project,
    location.trackIndex,
    track.copyWith(clips: _sortedClips(trackClips)),
  );
}

/// Splits every clip that strictly covers [atTimelineMs] on every unlocked
/// track (or only on [trackIds]).
Project splitAt(
  Project project, {
  required int atTimelineMs,
  required String Function() newId,
  Set<String>? trackIds,
}) {
  final snapshot = <(String trackId, String clipId)>[];
  for (final track in project.tracks) {
    if (trackIds != null && !trackIds.contains(track.id)) continue;
    if (track.locked) continue;
    for (final clip in track.clips) {
      if (atTimelineMs > clip.timelineStartMs &&
          atTimelineMs < clip.timelineEndMs) {
        snapshot.add((track.id, clip.id));
      }
    }
  }
  var result = project;
  for (final (trackId, clipId) in snapshot) {
    final location = findClipOnTrack(result, trackId, clipId);
    if (location == null) continue;
    if (atTimelineMs <= location.clip.timelineStartMs ||
        atTimelineMs >= location.clip.timelineEndMs) {
        continue;
    }
    result = splitClip(
      result,
      clipId,
      atTimelineMs: atTimelineMs,
      newId: newId,
    );
  }
  return result;
}

/// Deletes a clip and closes the gap it leaves on its own track: later clips
/// on that track move left by the removed clip's timeline duration. Gaps that
/// existed before stay where they are. Locked tracks are protected.
Project rippleDeleteClip(Project project, String clipId) {
  final location = findClip(project, clipId);
  if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
  }
  final track = location.track;
  _ensureTrackUnlocked(track);
  final removed = location.clip;
  final removedStart = removed.timelineStartMs;
  final removedDuration = removed.timelineDurationMs;
  final clips = <TimelineClip>[];
  for (final clip in track.clips) {
    if (clip.id == removed.id) continue;
    if (clip.timelineStartMs >= removedStart && removedDuration > 0) {
      final newStart = math.max(
        removedStart,
        clip.timelineStartMs - removedDuration,
      );
      clips.add(clip.copyWith(timelineStartMs: newStart));
    } else {
      clips.add(clip);
    }
  }
  final transitions = [
    for (final t in track.transitions)
      if (t.fromClipId != clipId && t.toClipId != clipId) t,
  ];
  return _replaceTrackAt(
    project,
    location.trackIndex,
    track.copyWith(clips: _sortedClips(clips), transitions: transitions),
  );
}

/// Copies a clip on its own track. The copy gets [newId] and starts at
/// [timelineStartMs] (default: right after the original clip ends).
Project duplicateClip(
  Project project,
  String clipId, {
  required String newId,
  int? timelineStartMs,
}) {
  final location = findClip(project, clipId);
  if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
  }
  final track = location.track;
  _ensureTrackUnlocked(track);
  if (project.allClips.any((c) => c.id == newId)) {
    throw EngineException(
      'duplicate_clip_id',
      'A clip with id "$newId" already exists.',
    );
  }
  final source = location.clip;
  final copy = TimelineClip(
    id: newId,
    sourceRef: source.sourceRef,
    label: source.label,
    startInSourceMs: source.startInSourceMs,
    timelineStartMs: timelineStartMs ?? source.timelineEndMs,
    durationMs: source.durationMs,
    speed: source.speed,
    volume: source.volume,
    opacity: source.opacity,
    enabled: source.enabled,
    transform: source.transform,
    color: source.color,
    textStyle: source.textStyle,
    subtitleStyle: source.subtitleStyle,
    extensions: source.extensions,
  );
  return addClip(project, track.id, copy);
}

/// Changes the playback speed of a clip. Its place on the timeline stays; its
/// timeline duration becomes `round(durationMs / speed)`. The primary track
/// rejects a speed change that would make the clip overlap its neighbour.
Project setClipSpeed(Project project, String clipId, double speed) {
  if (!speed.isFinite || speed < minClipSpeed || speed > maxClipSpeed) {
    throw const EngineException(
      'invalid_clip',
      'Clip speed must be between 0.1 and 100.',
    );
  }
  return _editClip(project, clipId, (clip) {
    final updated = clip.copyWith(speed: speed);
    if (updated.timelineDurationMs < 1) {
      throw const EngineException(
        'invalid_edit',
        'The clip would be shorter than one millisecond.',
      );
    }
    return updated;
  });
}

/// Sets a clip's own gain (`0 .. 2`).
Project setClipVolume(Project project, String clipId, double volume) {
  if (!volume.isFinite || volume < 0 || volume > maxClipVolume) {
    throw const EngineException(
      'invalid_clip',
      'Clip volume must be between 0 and 2.',
    );
  }
  return _editClip(project, clipId, (clip) => clip.copyWith(volume: volume));
}

/// Sets a clip's opacity (`0 .. 1`).
Project setClipOpacity(Project project, String clipId, double opacity) {
  if (!opacity.isFinite || opacity < 0 || opacity > 1) {
    throw const EngineException(
      'invalid_clip',
      'Clip opacity must be between 0 and 1.',
    );
  }
  return _editClip(project, clipId, (clip) => clip.copyWith(opacity: opacity));
}

/// Enables or disables a clip without deleting it.
Project setClipEnabled(Project project, String clipId, bool enabled) {
  return _editClip(project, clipId, (clip) => clip.copyWith(enabled: enabled));
}

/// Changes the text of a text or subtitle clip.
Project setClipText(Project project, String clipId, String text) {
  return _editClip(project, clipId, (clip) {
    final extensions = {...clip.extensions, 'text': text};
    return clip.copyWith(extensions: extensions);
  });
}

Project _editClip(
  Project project,
  String clipId,
  TimelineClip Function(TimelineClip clip) edit,
) {
  final location = findClip(project, clipId);
  if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
  }
  final track = location.track;
  _ensureTrackUnlocked(track);
  final updated = edit(location.clip);
  _validateClip(project, updated);
  _ensureNoOverlap(project, track, updated, ignoreClipId: clipId);
  final clips = [for (final c in track.clips) c.id == clipId ? updated : c];
  return _replaceTrackAt(
    project,
    location.trackIndex,
    track.copyWith(clips: _sortedClips(clips)),
  );
}

void _ensureTrackUnlocked(TimelineTrack track) {
  if (track.locked) {
    throw EngineException('track_locked', 'Track "${track.name}" is locked.');
  }
}

void _ensureNoOverlap(
  Project project,
  TimelineTrack track,
  TimelineClip clip, {
  String? ignoreClipId,
}) {
  if (!isPrimaryVideoTrack(project, track)) return;
  final clipDuration = clip.timelineDurationMs;
  if (clipDuration <= 0) return;
  final clipEnd = clip.timelineStartMs + clipDuration;
  for (final other in track.clips) {
    if (other.id == ignoreClipId) continue;
    final otherDuration = other.timelineDurationMs;
    if (otherDuration <= 0) continue;
    final otherEnd = other.timelineStartMs + otherDuration;
    if (clip.timelineStartMs < otherEnd && other.timelineStartMs < clipEnd) {
      throw EngineException(
        'overlap_not_allowed',
        'The clip would overlap "${other.label ?? other.id}" on the primary track.',
      );
    }
  }
}

void _validateClip(Project project, TimelineClip clip) {
  if (clip.id.isEmpty) {
    throw const EngineException('invalid_clip', 'Clip id must not be empty.');
  }
  if (clip.durationMs < 1) {
    throw const EngineException(
      'invalid_clip',
      'Clip duration must be greater than zero.',
    );
  }
  if (clip.timelineStartMs < 0) {
    throw const EngineException(
      'invalid_clip',
      'Clip start on the timeline must not be negative.',
    );
  }
  if (clip.startInSourceMs < 0) {
    throw const EngineException(
      'invalid_clip',
      'Clip in-point must not be negative.',
    );
  }
  if (!clip.speed.isFinite || clip.speed <= 0 || clip.speed > maxClipSpeed) {
    throw const EngineException(
      'invalid_clip',
      'Clip speed must be greater than 0 and at most 100.',
    );
  }
  if (!clip.volume.isFinite || clip.volume < 0 || clip.volume > maxClipVolume) {
    throw const EngineException(
      'invalid_clip',
      'Clip volume must be between 0 and 2.',
    );
  }
  if (!clip.opacity.isFinite || clip.opacity < 0 || clip.opacity > 1) {
    throw const EngineException(
      'invalid_clip',
      'Clip opacity must be between 0 and 1.',
    );
  }
  if (clip.timelineDurationMs < 1) {
    throw const EngineException(
      'invalid_clip',
      'Clip is shorter than one millisecond on the timeline.',
    );
  }
  final ref = clip.sourceRef;
  if (ref != null) {
    final media = project.mediaById(ref);
    if (media == null) {
      throw EngineException(
        'invalid_clip',
        'Clip refers to unknown media "$ref".',
      );
    }
    final mediaDuration = media.durationMs;
    if (mediaDuration != null &&
        clip.startInSourceMs + clip.durationMs > mediaDuration) {
      throw const EngineException(
        'source_out_of_range',
        'The clip range is outside the source media.',
      );
    }
  }
}

String _allocateClipId(Project project, String Function() newId) {
  for (var attempt = 0; attempt < 32; attempt++) {
    final candidate = newId();
    if (candidate.isNotEmpty && !project.allClips.any((c) => c.id == candidate)) {
        return candidate;
    }
  }
  throw const EngineException(
    'invalid_edit',
    'Could not allocate a unique clip id.',
  );
}

List<TimelineClip> _sortedClips(Iterable<TimelineClip> clips) {
  final list = clips.toList();
  list.sort((a, b) {
    final byStart = a.timelineStartMs.compareTo(b.timelineStartMs);
    return byStart != 0 ? byStart : a.id.compareTo(b.id);
  });
  return list;
}

Project _replaceTrackAt(Project project, int index, TimelineTrack track) {
  final tracks = [...project.tracks];
  tracks[index] = track;
  return project.copyWith(tracks: tracks);
}

// ---------------------------------------------------------------------------
// Phase 3 edit tools
// ---------------------------------------------------------------------------

/// Speed range the editor offers (the model allows 0.1..100).
const double editorMinSpeed = 0.25;
const double editorMaxSpeed = 4.0;

/// Pitch handling stored in `clip.extensions['pitchMode']`.
const String pitchModePreserve = 'preserve';
const String pitchModeChange = 'change';

/// Pitch mode of [clip]: `preserve` (default) or `change` (chipmunk / deep).
String clipPitchMode(TimelineClip clip) =>
    clip.extensions['pitchMode'] == pitchModeChange
    ? pitchModeChange
    : pitchModePreserve;

/// Sets whether a speed change preserves pitch or changes it.
Project setClipPitchMode(Project project, String clipId, String mode) {
  if (mode != pitchModePreserve && mode != pitchModeChange) {
    throw const EngineException(
      'invalid_edit',
      'Pitch mode must be preserve or change.',
    );
  }
  return _editClip(
    project,
    clipId,
    (clip) =>
        clip.copyWith(extensions: {...clip.extensions, 'pitchMode': mode}),
  );
}

/// Sets the transform (position, scale, rotation, anchor, crop) of a clip.
///
/// Position is in frame units (`0` centred, `1` one full frame). Scale is
/// limited to 0.05..8 in absolute value; a negative scale mirrors the picture.
Project setClipTransform(
  Project project,
  String clipId,
  ClipTransform transform,
) {
  bool finite(double v) => v.isFinite;
  if (!finite(transform.positionX) ||
      !finite(transform.positionY) ||
      !finite(transform.scaleX) ||
      !finite(transform.scaleY) ||
      !finite(transform.rotationDeg) ||
      !finite(transform.anchorX) ||
      !finite(transform.anchorY)) {
    throw const EngineException(
      'invalid_edit',
      'Transform values must be finite numbers.',
    );
  }
  if (transform.scaleX.abs() < 0.05 ||
      transform.scaleX.abs() > 8 ||
      transform.scaleY.abs() < 0.05 ||
      transform.scaleY.abs() > 8) {
    throw const EngineException(
      'invalid_transform',
      'Scale must stay between 0.05 and 8.',
    );
  }
  final crop = transform.crop;
  if (crop.visibleWidthFraction < 0.05 || crop.visibleHeightFraction < 0.05) {
    throw const EngineException(
      'invalid_transform',
      'The crop leaves no visible picture.',
    );
  }
  return _editClip(
    project,
    clipId,
    (clip) => clip.copyWith(transform: transform),
  );
}

/// Sets the colour adjustments of a clip (null restores neutral).
Project setClipColor(Project project, String clipId, ColorAdjustments? color) {
  if (color != null) {
    final values = [
      color.exposure,
      color.contrast,
      color.saturation,
      color.temperature,
      color.tint,
      color.highlights,
      color.shadows,
      color.vibrance,
      color.fade,
      color.vignette,
      color.sharpen,
    ];
    for (final v in values) {
      if (!v.isFinite || v < -1 || v > 1) {
        throw const EngineException(
          'invalid_color',
          'Colour values must stay between -1 and 1.',
        );
      }
    }
  }
  return _editClip(
    project,
    clipId,
    (clip) => clip.copyWith(color: color, clearColor: color == null),
  );
}

/// Replaces the keyframes of a clip after validating them.
Project setClipKeyframes(
  Project project,
  String clipId,
  List<Keyframe> keyframes,
) {
  final ids = <String>{};
  final sorted = [...keyframes]..sort((a, b) => a.timeMs.compareTo(b.timeMs));
  for (final k in sorted) {
    if (!ids.add(k.id)) {
        throw const EngineException(
          'invalid_keyframe',
          'Keyframe ids must be unique.',
        );
    }
    if (k.timeMs < 0) {
        throw const EngineException(
          'invalid_keyframe',
          'Keyframe time cannot be negative.',
        );
    }
    if (!KeyframeProperties.isKnown(k.property)) {
      throw EngineException(
        'invalid_keyframe',
        'Unknown keyframe property "${k.property}".',
      );
    }
    if (!k.value.isFinite) {
        throw const EngineException(
          'invalid_keyframe',
          'Keyframe value must be finite.',
        );
    }
  }
  return _editClip(project, clipId, (clip) {
    for (final k in sorted) {
      if (k.timeMs > clip.timelineDurationMs) {
        throw const EngineException(
          'invalid_keyframe',
          'Keyframe time is past the end of the clip.',
        );
      }
    }
    return clip.copyWith(keyframes: sorted);
  });
}

/// Splits every clip covering [atTimelineMs] on every unlocked track.
Project splitAllAt(
  Project project, {
  required int atTimelineMs,
  required String Function() newId,
}) => splitAt(project, atTimelineMs: atTimelineMs, newId: newId);

/// Deletes a clip without moving anything else (lift delete). Transitions that
/// pointed at the clip are removed and locked tracks are protected.
Project liftDeleteClip(Project project, String clipId) {
  final location = findClip(project, clipId);
  if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
  }
  _ensureTrackUnlocked(location.track);
  final track = location.track;
  final remaining = track.transitions
      .where((t) => t.fromClipId != clipId && t.toClipId != clipId)
      .toList();
  var result = project;
  if (remaining.length != track.transitions.length) {
    result = _replaceTrackAt(
      project,
      location.trackIndex,
      track.copyWith(transitions: remaining),
    );
  }
  return removeClip(result, track.id, clipId);
}

/// Sets (or replaces) the transition between two adjacent clips of one track.
///
/// [fromClipId] must end exactly where [toClipId] starts. The duration is
/// clamped to the shorter clip and never moves either clip.
Project setTransition(
  Project project, {
  required String trackId,
  required String fromClipId,
  required String toClipId,
  required String transitionId,
  int durationMs = 500,
}) {
  final track = trackById(project, trackId);
  if (track == null) {
      throw EngineException(
        'track_not_found',
        'Track "$trackId" does not exist.',
      );
  }
  _ensureTrackUnlocked(track);
  if (transitionKindFromId(transitionId) == null) {
    throw const EngineException(
      'invalid_transition',
      'Unknown transition type.',
    );
  }
  final fromLoc = findClipOnTrack(project, trackId, fromClipId);
  final toLoc = findClipOnTrack(project, trackId, toClipId);
  if (fromLoc == null || toLoc == null) {
    throw const EngineException(
      'invalid_transition',
      'Both clips must be on the same track.',
    );
  }
  final from = fromLoc.clip;
  final to = toLoc.clip;
  if (!clipsAreAdjacent(from, to)) {
    throw const EngineException(
      'invalid_transition',
      'A transition needs two clips that touch: the first must end where the second starts.',
    );
  }
  final duration = effectiveTransitionDurationMs(from, to, durationMs);
  if (duration <= 0) {
    throw const EngineException(
      'invalid_transition',
      'The clips are too short for a transition.',
    );
  }
  final existing = track.transitions
      .where((t) => t.fromClipId == fromClipId && t.toClipId == toClipId)
      .toList();
  final id = existing.isNotEmpty
      ? existing.first.id
      : 'tr_${fromClipId}_$toClipId';
  final next = [
    for (final t in track.transitions)
      if (!(t.fromClipId == fromClipId && t.toClipId == toClipId)) t,
    TransitionInstance(
      id: id,
      transitionType: transitionId,
      fromClipId: fromClipId,
      toClipId: toClipId,
      durationMs: duration,
    ),
  ];
  return _replaceTrackAt(
    project,
    project.tracks.indexOf(track),
    track.copyWith(transitions: next),
  );
}

/// Removes the transition between two clips of one track.
Project removeTransition(
  Project project, {
  required String trackId,
  required String fromClipId,
  required String toClipId,
}) {
  final index = project.tracks.indexWhere((t) => t.id == trackId);
  if (index < 0) {
      throw EngineException(
        'track_not_found',
        'Track "$trackId" does not exist.',
      );
  }
  final track = project.tracks[index];
  _ensureTrackUnlocked(track);
  final next = track.transitions
      .where((t) => !(t.fromClipId == fromClipId && t.toClipId == toClipId))
      .toList();
  return _replaceTrackAt(project, index, track.copyWith(transitions: next));
}
