import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_validation.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

import 'support/timeline_fixtures.dart';

void main() {
  Project initialProject() => buildProject(
    media: [videoMedia('m_vid', durationMs: 10000), imageMedia('m_img'), audioMedia('m_aud', durationMs: 10000)],
    tracks: [buildTrack('v1', TrackType.video), buildTrack('a1', TrackType.audio)],
  );

  TimelineClip videoClip(String id, {int start = 0, int durationMs = 1000, double speed = 1}) {
    return buildClip(id, sourceRef: 'm_vid', timelineStartMs: start, durationMs: durationMs, speed: speed);
  }

  group('TimelineHistory basics', () {
    test('starts empty and reports labels', () {
      final history = TimelineHistory(initialProject());
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);
      expect(history.undoLabelKey, isNull);
      expect(history.redoLabelKey, isNull);
      expect(history.undo(), history.project);
      expect(history.redo(), history.project);
    });

    test('execute, undo and redo move between exact project states', () {
      final initial = initialProject();
      final history = TimelineHistory(initial);
      final afterAdd = history.execute(AddClipCommand(trackId: 'v1', clip: videoClip('c1', durationMs: 2000)));

      expect(projectJsonFingerprint(afterAdd), isNot(projectJsonFingerprint(initial)));
      expect(history.canUndo, isTrue);
      expect(history.canRedo, isFalse);
      expect(history.undoLabelKey, 'editAddClip');
      expect(history.undoCount, 1);
      expect(history.project.tracks.first.clips, hasLength(1));

      history.undo();
      expect(projectJsonFingerprint(history.project), projectJsonFingerprint(initial));
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isTrue);
      expect(history.redoLabelKey, 'editAddClip');

      history.redo();
      expect(projectJsonFingerprint(history.project), projectJsonFingerprint(afterAdd));
      expect(history.canUndo, isTrue);
      expect(history.canRedo, isFalse);
    });

    test('a new command clears the redo stack', () {
      final history = TimelineHistory(initialProject());
      history.execute(AddClipCommand(trackId: 'v1', clip: videoClip('c1', durationMs: 2000)));
      history.execute(SetClipVolumeCommand(clipId: 'c1', volume: 0.5));
      history.undo();
      expect(history.canRedo, isTrue);

      history.execute(SetClipOpacityCommand(clipId: 'c1', opacity: 0.5));
      expect(history.canRedo, isFalse);
      expect(history.undoCount, 2);
      expect(history.project.tracks.first.clips.single.volume, 1);
      expect(history.project.tracks.first.clips.single.opacity, 0.5);

      history.undo();
      expect(history.project.tracks.first.clips.single.volume, 1);
      history.undo();
      expect(history.project.tracks.first.clips, isEmpty);
    });

    test('a rejected command throws and leaves the history untouched', () {
      final history = TimelineHistory(initialProject());
      history.execute(AddClipCommand(trackId: 'v1', clip: videoClip('c1', durationMs: 2000)));
      final before = projectJsonFingerprint(history.project);
      final undoBefore = history.undoCount;

      expect(
        () => history.execute(const SetClipVolumeCommand(clipId: 'c1', volume: 9)),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'invalid_clip')),
      );
      expect(
        () => history.execute(AddClipCommand(trackId: 'v1', clip: videoClip('c2', start: 1000))),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'overlap_not_allowed')),
      );
      expect(
        () => history.execute(const RemoveClipCommand(clipId: 'missing')),
        throwsA(isA<EngineException>()),
      );

      expect(projectJsonFingerprint(history.project), before);
      expect(history.undoCount, undoBefore);
      expect(history.canRedo, isFalse);
      history.undo();
      expect(history.project.tracks.first.clips, isEmpty);
    });

    test('the history is bounded to maxEntries steps', () {
      final history = TimelineHistory(initialProject());
      history.execute(AddClipCommand(trackId: 'v1', clip: videoClip('c1', durationMs: 2000)));
      for (var i = 1; i <= TimelineHistory.maxEntries + 10; i++) {
        history.execute(SetClipVolumeCommand(clipId: 'c1', volume: (i % 20) / 10));
      }
      expect(history.undoCount, TimelineHistory.maxEntries);
      expect(history.project.tracks.first.clips.single.volume, closeTo(((TimelineHistory.maxEntries + 10) % 20) / 10, 1e-9));

      var undone = 0;
      while (history.canUndo) {
        history.undo();
        undone++;
      }
      expect(undone, TimelineHistory.maxEntries);
      // The oldest step (adding the clip) fell out of the bounded stack.
      expect(history.project.tracks.first.clips, hasLength(1));
      expect(history.project.tracks.first.clips.single.volume, 1);
    });

    test('reset replaces the project and can keep or clear the stacks', () {
      final history = TimelineHistory(initialProject());
      history.execute(AddClipCommand(trackId: 'v1', clip: videoClip('c1', durationMs: 2000)));
      final other = history.project.copyWith(name: 'Renamed elsewhere');

      history.reset(other);
      expect(history.project.name, 'Renamed elsewhere');
      expect(history.canUndo, isTrue);

      history.reset(initialProject(), clearStacks: true);
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);
    });
  });

  group('command round trip', () {
    test('every command type undoes and redoes exactly, in one long edit session', () {
      final initial = initialProject();
      final history = TimelineHistory(initial);
      final ids = <String>['splitV', 'splitT', 'dup'].iterator;
      String nextId() {
        ids.moveNext();
        return ids.current;
      }

      final labels = <String>[];
      void run(TimelineCommand command) {
        history.execute(command);
        labels.add(command.labelKey);
      }

      run(AddClipCommand(trackId: 'v1', clip: videoClip('c1', start: 0, durationMs: 2000)));
      run(AddClipCommand(trackId: 'v1', clip: videoClip('c2', start: 4000, durationMs: 2000)));
      run(AddTrackCommand(track: buildTrack('t1', TrackType.text)));
      run(AddClipCommand(trackId: 't1', clip: textClip('txt', text: 'Title', timelineStartMs: 500, durationMs: 3000)));
      run(const MoveClipCommand(clipId: 'c2', toTrackId: 'v1', timelineStartMs: 3000));
      run(const TrimClipCommand(clipId: 'c1', newTimelineEndMs: 1800));
      run(const SetClipSpeedCommand(clipId: 'c2', speed: 2));
      run(const SetClipVolumeCommand(clipId: 'c1', volume: 0.5));
      run(const SetClipOpacityCommand(clipId: 'c1', opacity: 0.8));
      run(SplitAtCommand(atTimelineMs: 1000, newId: nextId));
      run(const SetClipTextCommand(clipId: 'txt', text: 'New title'));
      run(const SetClipEnabledCommand(clipId: 'c1', enabled: false));
      run(DuplicateClipCommand(clipId: 'c1', newId: 'dup', timelineStartMs: 6000));
      run(AddClipCommand(trackId: 'a1', clip: buildClip('a1c', sourceRef: 'm_aud', durationMs: 3000)));
      run(const SetTrackFlagsCommand(trackId: 'a1', muted: true, solo: false));
      run(const ReorderTracksCommand(fromIndex: 1, toIndex: 0));
      run(const RemoveClipCommand(clipId: 'dup'));
      run(const RemoveTrackCommand(trackId: 't1'));
      run(const RippleDeleteCommand(clipId: 'c2'));
      run(const SetTrackFlagsCommand(trackId: 'v1', locked: true));

      final finalProject = history.project;
      final finalFingerprint = projectJsonFingerprint(finalProject);
      expect(history.undoCount, labels.length);
      expect(history.canRedo, isFalse);

      // The final state is a valid project document.
      expect(validateProject(finalProject), isEmpty, reason: validateProject(finalProject).join('; '));
      expect(finalProject.tracks.map((t) => t.id), ['a1', 'v1']);
      expect(finalProject.tracks[0].muted, isTrue);
      expect(finalProject.tracks[1].locked, isTrue);
      final v1Clips = finalProject.tracks[1].clips;
      // c2 was ripple-deleted; c1 (disabled), the split right part and the
      // split text-free part remain... text track is gone, so only v1 clips:
      expect(v1Clips.map((c) => c.id).toSet(), {'c1', 'splitV'});
      final left = findClip(finalProject, 'c1')!.clip;
      final right = findClip(finalProject, 'splitV')!.clip;
      expect(left.durationMs, 1000);
      expect(left.enabled, isFalse);
      expect(left.volume, 0.5);
      expect(left.opacity, 0.8);
      expect(right.timelineStartMs, 1000);
      expect(right.durationMs, 800);
      expect(history.undoLabelKey, 'editTrackFlags');

      // Undo everything, one step at a time.
      final seenLabels = <String>[];
      while (history.canUndo) {
        seenLabels.add(history.undoLabelKey!);
        history.undo();
      }
      expect(seenLabels, labels.reversed.toList());
      expect(projectJsonFingerprint(history.project), projectJsonFingerprint(initial));
      expect(history.canRedo, isTrue);

      // Redo everything.
      while (history.canRedo) {
        history.redo();
      }
      expect(projectJsonFingerprint(history.project), finalFingerprint);
      expect(history.canUndo, isTrue);
      expect(history.canRedo, isFalse);
    });

    test('each command exposes a label key that the UI can localize', () {
      final project = initialProject();
      final withClip = addClip(project, 'v1', videoClip('c1', durationMs: 2000));
      final commands = <TimelineCommand>[
        AddClipCommand(trackId: 'v1', clip: videoClip('x', start: 5000, durationMs: 500)),
        const RemoveClipCommand(clipId: 'c1'),
        const RippleDeleteCommand(clipId: 'c1'),
        const MoveClipCommand(clipId: 'c1', toTrackId: 'v1', timelineStartMs: 0),
        const TrimClipCommand(clipId: 'c1', newTimelineEndMs: 1500),
        SplitAtCommand(atTimelineMs: 1000, newId: () => 'n'),
        const SetClipSpeedCommand(clipId: 'c1', speed: 2),
        const SetClipVolumeCommand(clipId: 'c1', volume: 0.5),
        const SetClipOpacityCommand(clipId: 'c1', opacity: 0.5),
        const SetClipEnabledCommand(clipId: 'c1', enabled: false),
        const SetClipTextCommand(clipId: 'c1', text: 'hi'),
        AddTrackCommand(track: buildTrack('t1', TrackType.text)),
        const RemoveTrackCommand(trackId: 'a1'),
        const ReorderTracksCommand(fromIndex: 0, toIndex: 1),
        const SetTrackFlagsCommand(trackId: 'a1', muted: true),
        DuplicateClipCommand(clipId: 'c1', newId: 'copy', timelineStartMs: 0),
      ];
      expect(commands.map((c) => c.labelKey).toSet(), hasLength(16));
      expect(commands.every((c) => c.labelKey.startsWith('edit')), isTrue);
      expect(withClip.tracks.first.clips, hasLength(1));
    });
  });
}
