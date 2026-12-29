import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

/// One reversible timeline edit.
///
/// A command is a small value object: [apply] takes the current project and
/// returns the edited project. Commands never mutate their input and never
/// touch the disk. Undo and redo are handled by [TimelineHistory], which keeps
/// the project before and after each command.
abstract class TimelineCommand {
  const TimelineCommand();

  /// ARB key describing the edit, used for undo/redo tooltips and messages.
  String get labelKey;

  /// Returns the project after this edit. Throws [EngineException] on an
  /// invalid edit; the history then stays unchanged.
  Project apply(Project project);
}

/// Adds a clip to a track.
class AddClipCommand extends TimelineCommand {
  const AddClipCommand({required this.trackId, required this.clip});

  final String trackId;
  final TimelineClip clip;

  @override
  String get labelKey => 'editAddClip';

  @override
  Project apply(Project project) => addClip(project, trackId, clip);
}

/// Removes a clip by id.
class RemoveClipCommand extends TimelineCommand {
  const RemoveClipCommand({required this.clipId});

  final String clipId;

  @override
  String get labelKey => 'editRemoveClip';

  @override
  Project apply(Project project) => removeClipById(project, clipId);
}

/// Deletes a clip and closes the gap it leaves on its track.
class RippleDeleteCommand extends TimelineCommand {
  const RippleDeleteCommand({required this.clipId});

  final String clipId;

  @override
  String get labelKey => 'editRippleDelete';

  @override
  Project apply(Project project) => rippleDeleteClip(project, clipId);
}

/// Moves a clip on its track or to another track.
class MoveClipCommand extends TimelineCommand {
  const MoveClipCommand({
    required this.clipId,
    required this.toTrackId,
    required this.timelineStartMs,
  });

  final String clipId;
  final String toTrackId;
  final int timelineStartMs;

  @override
  String get labelKey => 'editMoveClip';

  @override
  Project apply(Project project) => moveClip(
    project,
    clipId,
    toTrackId: toTrackId,
    timelineStartMs: timelineStartMs,
  );
}

/// Trims the head and/or tail of a clip.
class TrimClipCommand extends TimelineCommand {
  const TrimClipCommand({
    required this.clipId,
    this.newTimelineStartMs,
    this.newTimelineEndMs,
  });

  final String clipId;
  final int? newTimelineStartMs;
  final int? newTimelineEndMs;

  @override
  String get labelKey => 'editTrimClip';

  @override
  Project apply(Project project) => trimClip(
    project,
    clipId,
    newTimelineStartMs: newTimelineStartMs,
    newTimelineEndMs: newTimelineEndMs,
  );
}

/// Splits every clip that covers [atTimelineMs] on unlocked tracks (or only on
/// [trackIds]). New clip ids come from [newId].
class SplitAtCommand extends TimelineCommand {
  const SplitAtCommand({
    required this.atTimelineMs,
    required this.newId,
    this.trackIds,
  });

  final int atTimelineMs;
  final String Function() newId;
  final Set<String>? trackIds;

  @override
  String get labelKey => 'editSplit';

  @override
  Project apply(Project project) => splitAt(
    project,
    atTimelineMs: atTimelineMs,
    newId: newId,
    trackIds: trackIds,
  );
}

/// Sets the speed of one clip.
class SetClipSpeedCommand extends TimelineCommand {
  const SetClipSpeedCommand({required this.clipId, required this.speed});

  final String clipId;
  final double speed;

  @override
  String get labelKey => 'editSpeed';

  @override
  Project apply(Project project) => setClipSpeed(project, clipId, speed);
}

/// Sets the volume of one clip.
class SetClipVolumeCommand extends TimelineCommand {
  const SetClipVolumeCommand({required this.clipId, required this.volume});

  final String clipId;
  final double volume;

  @override
  String get labelKey => 'editVolume';

  @override
  Project apply(Project project) => setClipVolume(project, clipId, volume);
}

/// Sets the opacity of one clip.
class SetClipOpacityCommand extends TimelineCommand {
  const SetClipOpacityCommand({required this.clipId, required this.opacity});

  final String clipId;
  final double opacity;

  @override
  String get labelKey => 'editOpacity';

  @override
  Project apply(Project project) => setClipOpacity(project, clipId, opacity);
}

/// Enables or disables one clip.
class SetClipEnabledCommand extends TimelineCommand {
  const SetClipEnabledCommand({required this.clipId, required this.enabled});

  final String clipId;
  final bool enabled;

  @override
  String get labelKey => 'editToggleClip';

  @override
  Project apply(Project project) => setClipEnabled(project, clipId, enabled);
}

/// Changes the text of a text or subtitle clip.
class SetClipTextCommand extends TimelineCommand {
  const SetClipTextCommand({required this.clipId, required this.text});

  final String clipId;
  final String text;

  @override
  String get labelKey => 'editText';

  @override
  Project apply(Project project) => setClipText(project, clipId, text);
}

/// Adds a track, optionally at [index].
class AddTrackCommand extends TimelineCommand {
  const AddTrackCommand({required this.track, this.index});

  final TimelineTrack track;
  final int? index;

  @override
  String get labelKey => 'editAddTrack';

  @override
  Project apply(Project project) => addTrack(project, track, index: index);
}

/// Removes a track with its clips.
class RemoveTrackCommand extends TimelineCommand {
  const RemoveTrackCommand({required this.trackId});

  final String trackId;

  @override
  String get labelKey => 'editRemoveTrack';

  @override
  Project apply(Project project) => removeTrack(project, trackId);
}

/// Moves a track to a new position in the layer list.
class ReorderTracksCommand extends TimelineCommand {
  const ReorderTracksCommand({required this.fromIndex, required this.toIndex});

  final int fromIndex;
  final int toIndex;

  @override
  String get labelKey => 'editReorderTracks';

  @override
  Project apply(Project project) =>
      reorderTracks(project, fromIndex: fromIndex, toIndex: toIndex);
}

/// Sets any combination of the mute, solo, lock and enabled flags of a track.
class SetTrackFlagsCommand extends TimelineCommand {
  const SetTrackFlagsCommand({
    required this.trackId,
    this.muted,
    this.solo,
    this.locked,
    this.enabled,
  });

  final String trackId;
  final bool? muted;
  final bool? solo;
  final bool? locked;
  final bool? enabled;

  @override
  String get labelKey => 'editTrackFlags';

  @override
  Project apply(Project project) => setTrackFlags(
    project,
    trackId,
    muted: muted,
    solo: solo,
    locked: locked,
    enabled: enabled,
  );
}

/// Copies a clip on its own track.
class DuplicateClipCommand extends TimelineCommand {
  const DuplicateClipCommand({
    required this.clipId,
    required this.newId,
    this.timelineStartMs,
  });

  final String clipId;
  final String newId;
  final int? timelineStartMs;

  @override
  String get labelKey => 'editDuplicateClip';

  @override
  Project apply(Project project) => duplicateClip(
    project,
    clipId,
    newId: newId,
    timelineStartMs: timelineStartMs,
  );
}

/// Runs several commands as one undoable step. Each child command is applied
/// in order; if any child throws, the whole step is rejected and the history
/// stays unchanged because the applied project is only stored on success.
class CompositeCommand extends TimelineCommand {
  CompositeCommand({required this.commands, required this.labelKey})
    : assert(commands.isNotEmpty);

  final List<TimelineCommand> commands;

  @override
  final String labelKey;

  @override
  Project apply(Project project) {
    var current = project;
    for (final command in commands) {
      current = command.apply(current);
    }
    return current;
  }
}

class _HistoryEntry {
  const _HistoryEntry({
    required this.command,
    required this.before,
    required this.after,
  });

  final TimelineCommand command;
  final Project before;
  final Project after;
}

/// Undo/redo stack over the immutable [Project] value.
///
/// Every command stores the project before and after the edit, so undo and
/// redo are exact and never re-run an edit. A failed command leaves the
/// history untouched. The stack is bounded to [maxEntries] steps.
class TimelineHistory {
  TimelineHistory(Project initial) : _project = initial;

  static const int maxEntries = 100;

  Project _project;
  final List<_HistoryEntry> _undo = [];
  final List<_HistoryEntry> _redo = [];

  Project get project => _project;

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  int get undoCount => _undo.length;
  int get redoCount => _redo.length;

  /// ARB key of the edit that [undo] would revert, or null.
  String? get undoLabelKey => canUndo ? _undo.last.command.labelKey : null;

  /// ARB key of the edit that [redo] would re-apply, or null.
  String? get redoLabelKey => canRedo ? _redo.last.command.labelKey : null;

  /// Applies [command] and records it for undo. Throws when the command is
  /// rejected; the history stays unchanged in that case.
  Project execute(TimelineCommand command) {
    final next = command.apply(_project);
    _undo.add(_HistoryEntry(command: command, before: _project, after: next));
    if (_undo.length > maxEntries) _undo.removeAt(0);
    _redo.clear();
    _project = next;
    return next;
  }

  /// Restores the project before the last command.
  Project undo() {
    if (_undo.isEmpty) return _project;
    final entry = _undo.removeLast();
    _redo.add(entry);
    _project = entry.before;
    return _project;
  }

  /// Re-applies the command that was undone last.
  Project redo() {
    if (_redo.isEmpty) return _project;
    final entry = _redo.removeLast();
    _undo.add(entry);
    _project = entry.after;
    return _project;
  }

  /// Replaces the current project without recording a step (for example after
  /// the editor reloads the project from disk or a preview proxy is ready).
  /// Pass [clearStacks] to drop all undo/redo history too.
  void reset(Project project, {bool clearStacks = false}) {
    _project = project;
    if (clearStacks) {
      _undo.clear();
      _redo.clear();
    }
  }
}

/// Applies a whole transform (position, scale, rotation, crop) to one clip.
class SetClipTransformCommand extends TimelineCommand {
  const SetClipTransformCommand({
    required this.clipId,
    required this.transform,
  });

  final String clipId;
  final ClipTransform transform;

  @override
  String get labelKey => 'editTransform';

  @override
  Project apply(Project project) =>
      setClipTransform(project, clipId, transform);
}

/// Sets the colour adjustments of one clip (null resets to neutral).
class SetClipColorCommand extends TimelineCommand {
  const SetClipColorCommand({required this.clipId, required this.color});

  final String clipId;
  final ColorAdjustments? color;

  @override
  String get labelKey => 'editColor';

  @override
  Project apply(Project project) => setClipColor(project, clipId, color);
}

/// Replaces the keyframes of one clip.
class SetClipKeyframesCommand extends TimelineCommand {
  const SetClipKeyframesCommand({
    required this.clipId,
    required this.keyframes,
  });

  final String clipId;
  final List<Keyframe> keyframes;

  @override
  String get labelKey => 'editKeyframes';

  @override
  Project apply(Project project) =>
      setClipKeyframes(project, clipId, keyframes);
}

/// Sets the pitch handling of a clip's speed change.
class SetClipPitchCommand extends TimelineCommand {
  const SetClipPitchCommand({required this.clipId, required this.pitchMode});

  final String clipId;
  final String pitchMode;

  @override
  String get labelKey => 'editSpeed';

  @override
  Project apply(Project project) =>
      setClipPitchMode(project, clipId, pitchMode);
}

/// Splits every clip covering the playhead on every unlocked track.
class SplitAllAtCommand extends TimelineCommand {
  const SplitAllAtCommand({required this.atTimelineMs, required this.newId});

  final int atTimelineMs;
  final String Function() newId;

  @override
  String get labelKey => 'editSplitAll';

  @override
  Project apply(Project project) =>
      splitAllAt(project, atTimelineMs: atTimelineMs, newId: newId);
}

/// Deletes a clip without moving the others (lift delete).
class LiftDeleteCommand extends TimelineCommand {
  const LiftDeleteCommand({required this.clipId});

  final String clipId;

  @override
  String get labelKey => 'editLiftDelete';

  @override
  Project apply(Project project) => liftDeleteClip(project, clipId);
}

/// Sets the transition between two adjacent clips of one track.
class SetTransitionCommand extends TimelineCommand {
  const SetTransitionCommand({
    required this.trackId,
    required this.fromClipId,
    required this.toClipId,
    required this.transitionId,
    required this.durationMs,
  });

  final String trackId;
  final String fromClipId;
  final String toClipId;
  final String transitionId;
  final int durationMs;

  @override
  String get labelKey => 'editTransition';

  @override
  Project apply(Project project) => setTransition(
    project,
    trackId: trackId,
    fromClipId: fromClipId,
    toClipId: toClipId,
    transitionId: transitionId,
    durationMs: durationMs,
  );
}

/// Removes the transition between two clips of one track.
class RemoveTransitionCommand extends TimelineCommand {
  const RemoveTransitionCommand({
    required this.trackId,
    required this.fromClipId,
    required this.toClipId,
  });

  final String trackId;
  final String fromClipId;
  final String toClipId;

  @override
  String get labelKey => 'editTransition';

  @override
  Project apply(Project project) => removeTransition(
    project,
    trackId: trackId,
    fromClipId: fromClipId,
    toClipId: toClipId,
  );
}
