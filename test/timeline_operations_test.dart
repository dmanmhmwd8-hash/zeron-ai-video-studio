import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

import 'support/timeline_fixtures.dart';

Matcher throwsEngine(String code) =>
    throwsA(isA<EngineException>().having((e) => e.code, 'code', code));

void main() {
  Project base({List<TimelineTrack>? tracks}) {
    return buildProject(
      media: [videoMedia('m_vid', durationMs: 10000), imageMedia('m_img'), audioMedia('m_aud', durationMs: 10000)],
      tracks: tracks ??
          [
            buildTrack('v1', TrackType.video),
            buildTrack('a1', TrackType.audio),
            buildTrack('ov', TrackType.overlay),
          ],
    );
  }

  TimelineClip videoClip(String id, {int start = 0, int durationMs = 1000, int startInSource = 0, double speed = 1}) {
    return buildClip(
      id,
      sourceRef: 'm_vid',
      timelineStartMs: start,
      startInSourceMs: startInSource,
      durationMs: durationMs,
      speed: speed,
    );
  }

  TimelineTrack trackOf(Project project, String id) => trackById(project, id)!;
  TimelineClip clipOf(Project project, String id) => findClip(project, id)!.clip;

  group('addClip', () {
    test('adds the clip and keeps clips ordered by start', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c2', start: 2000));
      project = addClip(project, 'v1', videoClip('c1', start: 0));
      project = addClip(project, 'v1', videoClip('c3', start: 4000));
      expect(trackOf(project, 'v1').clips.map((c) => c.id), ['c1', 'c2', 'c3']);
      expect(findClip(project, 'c2')!.track.id, 'v1');
    });

    test('gaps are allowed on the primary video track', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c1', start: 0));
      project = addClip(project, 'v1', videoClip('c2', start: 5000));
      expect(trackOf(project, 'v1').clips, hasLength(2));
      expect(timelineDurationMs(project), 6000);
    });

    test('overlap is rejected on the primary video track', () {
      final project = addClip(base(), 'v1', videoClip('c1', start: 1000, durationMs: 2000));
      expect(() => addClip(project, 'v1', videoClip('c2', start: 2500)), throwsEngine('overlap_not_allowed'));
      // Touching edges are not an overlap.
      expect(addClip(project, 'v1', videoClip('c2', start: 3000)), isA<Project>());
      expect(addClip(project, 'v1', videoClip('c2', start: 0, durationMs: 1000)), isA<Project>());
    });

    test('overlap is allowed on non-primary tracks', () {
      var project = base();
      project = addClip(project, 'ov', buildClip('o1', sourceRef: 'm_img', timelineStartMs: 0, durationMs: 2000));
      project = addClip(project, 'ov', buildClip('o2', sourceRef: 'm_img', timelineStartMs: 500, durationMs: 2000));
      project = addClip(project, 'a1', buildClip('a1c', sourceRef: 'm_aud', durationMs: 3000));
      project = addClip(project, 'a1', buildClip('a2c', sourceRef: 'm_aud', timelineStartMs: 1000, durationMs: 3000));
      expect(trackOf(project, 'ov').clips, hasLength(2));
      expect(trackOf(project, 'a1').clips, hasLength(2));
    });

    test('a second video track is not primary and takes overlaps', () {
      var project = base(tracks: [buildTrack('v1', TrackType.video), buildTrack('v2', TrackType.video)]);
      project = addClip(project, 'v2', videoClip('a', start: 0, durationMs: 2000));
      project = addClip(project, 'v2', videoClip('b', start: 1000, durationMs: 2000));
      expect(trackOf(project, 'v2').clips, hasLength(2));
      expect(isPrimaryVideoTrack(project, trackOf(project, 'v1')), isTrue);
      expect(isPrimaryVideoTrack(project, trackOf(project, 'v2')), isFalse);
    });

    test('unknown track and locked track are rejected', () {
      expect(() => addClip(base(), 'nope', videoClip('c')), throwsEngine('track_not_found'));
      final locked = base(tracks: [buildTrack('v1', TrackType.video, locked: true)]);
      expect(() => addClip(locked, 'v1', videoClip('c')), throwsEngine('track_locked'));
    });

    test('clip type must match the track type', () {
      final project = base();
      expect(() => addClip(project, 'v1', buildClip('a', sourceRef: 'm_aud')), throwsEngine('track_not_compatible'));
      expect(() => addClip(project, 'a1', videoClip('c')), throwsEngine('track_not_compatible'));
      expect(() => addClip(project, 'a1', buildClip('i', sourceRef: 'm_img')), throwsEngine('track_not_compatible'));
      expect(() => addClip(project, 'v1', textClip('t')), throwsEngine('track_not_compatible'));
      expect(() => addClip(project, 'ov', textClip('t')), returnsNormally);
      // Images may fill a video track or an overlay.
      expect(addClip(project, 'v1', buildClip('i', sourceRef: 'm_img')).tracks.first.clips, hasLength(1));
      // A video clip may sit on the overlay track (PiP style).
      expect(addClip(project, 'ov', videoClip('v')).tracks[2].clips, hasLength(1));
    });

    test('duplicate clip ids and invalid clips are rejected', () {
      final project = addClip(base(), 'v1', videoClip('c1'));
      expect(() => addClip(project, 'ov', videoClip('c1')), throwsEngine('duplicate_clip_id'));
      expect(() => addClip(project, 'v1', videoClip('x', start: 5000, durationMs: 0)), throwsEngine('invalid_clip'));
      expect(() => addClip(project, 'v1', videoClip('x', start: -5)), throwsEngine('invalid_clip'));
      expect(() => addClip(project, 'v1', videoClip('x', start: 5000, speed: 0)), throwsEngine('invalid_clip'));
      expect(
        () => addClip(project, 'v1', buildClip('x', sourceRef: 'm_missing', durationMs: 100)),
        throwsEngine('invalid_clip'),
      );
      expect(
        () => addClip(project, 'v1', videoClip('x', start: 5000, durationMs: 500, startInSource: 9800)),
        throwsEngine('source_out_of_range'),
      );
    });
  });

  group('moveClip', () {
    Project withTwo() {
      var project = base();
      project = addClip(project, 'v1', videoClip('c1', start: 0, durationMs: 1000));
      project = addClip(project, 'v1', videoClip('c2', start: 2000, durationMs: 1000));
      return project;
    }

    test('moves a clip to a free spot on the same track', () {
      final project = moveClip(withTwo(), 'c1', toTrackId: 'v1', timelineStartMs: 1000);
      expect(trackOf(project, 'v1').clips.map((c) => c.id), ['c1', 'c2']);
      expect(clipOf(project, 'c1').timelineStartMs, 1000);
      expect(clipOf(project, 'c2').timelineStartMs, 2000);
    });

    test('moving over another clip on the primary track is rejected', () {
      expect(() => moveClip(withTwo(), 'c1', toTrackId: 'v1', timelineStartMs: 1500), throwsEngine('overlap_not_allowed'));
    });

    test('moves a clip to another track and keeps its source range', () {
      final source = addClip(withTwo(), 'v1', videoClip('c3', start: 4000, durationMs: 800, startInSource: 1200, speed: 2));
      final project = moveClip(source, 'c3', toTrackId: 'ov', timelineStartMs: 500);
      expect(findClip(project, 'c3')!.track.id, 'ov');
      expect(trackOf(project, 'v1').clips.map((c) => c.id), ['c1', 'c2']);
      final moved = clipOf(project, 'c3');
      expect(moved.timelineStartMs, 500);
      expect(moved.startInSourceMs, 1200);
      expect(moved.durationMs, 800);
      expect(moved.speed, 2);
      expect(moved.timelineDurationMs, 400);
    });

    test('rejects incompatible target tracks and unknown clips or tracks', () {
      final project = withTwo();
      expect(() => moveClip(project, 'c1', toTrackId: 'a1', timelineStartMs: 0), throwsEngine('track_not_compatible'));
      expect(() => moveClip(project, 'missing', toTrackId: 'v1', timelineStartMs: 0), throwsEngine('clip_not_found'));
      expect(() => moveClip(project, 'c1', toTrackId: 'missing', timelineStartMs: 0), throwsEngine('track_not_found'));
    });

    test('locked source and locked target both block the move', () {
      final project = withTwo();
      final lockedSource = setTrackFlags(project, 'v1', locked: true);
      expect(() => moveClip(lockedSource, 'c1', toTrackId: 'ov', timelineStartMs: 0), throwsEngine('track_locked'));
      final lockedTarget = setTrackFlags(project, 'ov', locked: true);
      expect(() => moveClip(lockedTarget, 'c1', toTrackId: 'ov', timelineStartMs: 0), throwsEngine('track_locked'));
      // Moving inside a locked track is blocked too.
      expect(() => moveClip(lockedSource, 'c1', toTrackId: 'v1', timelineStartMs: 3000), throwsEngine('track_locked'));
    });

    test('negative positions clamp to zero and moving to another track drops its transitions', () {
      var project = base();
      project = addClip(project, 'ov', videoClip('a', start: 0, durationMs: 1000));
      project = addClip(project, 'ov', videoClip('b', start: 1000, durationMs: 1000));
      final withTransition = project.copyWith(
        tracks: [
          for (final t in project.tracks)
            if (t.id == 'ov')
              t.copyWith(
                transitions: const [
                  TransitionInstance(id: 'tr1', transitionType: 'crossDissolve', fromClipId: 'a', toClipId: 'b', durationMs: 300),
                ],
              )
            else
              t,
        ],
      );
      final moved = moveClip(withTransition, 'a', toTrackId: 'v1', timelineStartMs: -50);
      expect(clipOf(moved, 'a').timelineStartMs, 0);
      expect(trackOf(moved, 'ov').transitions, isEmpty);
      expect(trackOf(moved, 'v1').clips.single.id, 'a');
    });
  });

  group('trimClip', () {
    test('head trim moves the in-point and keeps the out-point', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 1000, startInSource: 0, durationMs: 2000));
      final trimmed = trimClip(project, 'c', newTimelineStartMs: 1500);
      final clip = clipOf(trimmed, 'c');
      expect(clip.timelineStartMs, 1500);
      expect(clip.startInSourceMs, 500);
      expect(clip.durationMs, 1500);
      expect(clip.timelineEndMs, 3000);
    });

    test('head trim can extend backwards while the source allows it', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 1000, startInSource: 1000, durationMs: 2000));
      final extended = trimClip(project, 'c', newTimelineStartMs: 500);
      final clip = clipOf(extended, 'c');
      expect(clip.timelineStartMs, 500);
      expect(clip.startInSourceMs, 500);
      expect(clip.durationMs, 2500);
      expect(clip.timelineEndMs, 3000);
    });

    test('head trim cannot go before the source start or past the clip end', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 1000, startInSource: 0, durationMs: 2000));
      expect(() => trimClip(project, 'c', newTimelineStartMs: 900), throwsEngine('source_out_of_range'));
      expect(() => trimClip(project, 'c', newTimelineStartMs: 3000), throwsEngine('invalid_edit'));
      expect(() => trimClip(project, 'c', newTimelineStartMs: 5000), throwsEngine('invalid_edit'));
    });

    test('head trim with speed 2 moves the source by two milliseconds per millisecond', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, startInSource: 0, durationMs: 2000, speed: 2));
      expect(clipOf(project, 'c').timelineDurationMs, 1000);
      final trimmed = trimClip(project, 'c', newTimelineStartMs: 100);
      final clip = clipOf(trimmed, 'c');
      expect(clip.startInSourceMs, 200);
      expect(clip.durationMs, 1800);
      expect(clip.timelineStartMs, 100);
      expect(clip.timelineDurationMs, 900);
      expect(clip.timelineEndMs, 1000);
    });

    test('tail trim shortens the clip', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, startInSource: 0, durationMs: 2000));
      final trimmed = trimClip(project, 'c', newTimelineEndMs: 1200);
      final clip = clipOf(trimmed, 'c');
      expect(clip.timelineStartMs, 0);
      expect(clip.startInSourceMs, 0);
      expect(clip.durationMs, 1200);
    });

    test('tail trim can extend up to the media duration but not past it', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, startInSource: 0, durationMs: 5000));
      final extended = trimClip(project, 'c', newTimelineEndMs: 9000);
      expect(clipOf(extended, 'c').durationMs, 9000);
      expect(clipOf(extended, 'c').durationMs <= 10000, isTrue);
      expect(() => trimClip(extended, 'c', newTimelineEndMs: 12000), throwsEngine('source_out_of_range'));
    });

    test('tail trim with slow motion rescales the source duration', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, startInSource: 0, durationMs: 1000, speed: 0.5));
      expect(clipOf(project, 'c').timelineDurationMs, 2000);
      final trimmed = trimClip(project, 'c', newTimelineEndMs: 1500);
      expect(clipOf(trimmed, 'c').durationMs, 750);
      expect(clipOf(trimmed, 'c').timelineEndMs, 1500);
    });

    test('tail trim never produces a zero-length clip', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 500, durationMs: 2000));
      final tiny = trimClip(project, 'c', newTimelineEndMs: 0);
      final clip = clipOf(tiny, 'c');
      expect(clip.timelineStartMs, 500);
      expect(clip.durationMs, 1);
      expect(clip.timelineDurationMs, 1);
    });

    test('head and tail can be trimmed in one call', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 1000, startInSource: 1000, durationMs: 3000));
      final trimmed = trimClip(project, 'c', newTimelineStartMs: 1500, newTimelineEndMs: 3000);
      final clip = clipOf(trimmed, 'c');
      expect(clip.timelineStartMs, 1500);
      expect(clip.startInSourceMs, 1500);
      expect(clip.durationMs, 1500);
      expect(clip.timelineEndMs, 3000);
    });

    test('trimming into a neighbour on the primary track is rejected', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c1', start: 0, durationMs: 1000));
      project = addClip(project, 'v1', videoClip('c2', start: 1500, startInSource: 1000, durationMs: 1000));
      expect(() => trimClip(project, 'c1', newTimelineEndMs: 1600), throwsEngine('overlap_not_allowed'));
      expect(() => trimClip(project, 'c2', newTimelineStartMs: 900), throwsEngine('overlap_not_allowed'));
    });

    test('trimming on a locked track is rejected; unknown clip too', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, durationMs: 1000));
      final locked = setTrackFlags(project, 'v1', locked: true);
      expect(() => trimClip(locked, 'c', newTimelineEndMs: 500), throwsEngine('track_locked'));
      expect(() => trimClip(project, 'missing', newTimelineEndMs: 500), throwsEngine('clip_not_found'));
    });
  });

  group('splitClip and splitAt', () {
    test('splits a clip into two adjacent clips that share the source range', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, startInSource: 100, durationMs: 1000));
      final split = splitClip(project, 'c', atTimelineMs: 400, newId: () => 'c_right');
      final clips = trackOf(split, 'v1').clips;
      expect(clips.map((c) => c.id), ['c', 'c_right']);
      final left = clipOf(split, 'c');
      final right = clipOf(split, 'c_right');
      expect(left.timelineStartMs, 0);
      expect(left.startInSourceMs, 100);
      expect(left.durationMs, 400);
      expect(left.timelineEndMs, 400);
      expect(right.timelineStartMs, 400);
      expect(right.startInSourceMs, 500);
      expect(right.durationMs, 600);
      expect(right.timelineEndMs, 1000);
      expect(timelineDurationMs(split), 1000);
    });

    test('split with speed 2 maps the cut through the speed', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, startInSource: 0, durationMs: 2000, speed: 2));
      final split = splitClip(project, 'c', atTimelineMs: 300, newId: () => 'r');
      final left = clipOf(split, 'c');
      final right = clipOf(split, 'r');
      expect(left.durationMs, 600);
      expect(left.timelineDurationMs, 300);
      expect(right.timelineStartMs, 300);
      expect(right.startInSourceMs, 600);
      expect(right.durationMs, 1400);
      expect(right.timelineEndMs, 1000);
    });

    test('split point must be strictly inside the clip', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 1000, durationMs: 1000));
      expect(() => splitClip(project, 'c', atTimelineMs: 1000, newId: () => 'r'), throwsEngine('cannot_split'));
      expect(() => splitClip(project, 'c', atTimelineMs: 2000, newId: () => 'r'), throwsEngine('cannot_split'));
      expect(() => splitClip(project, 'c', atTimelineMs: 500, newId: () => 'r'), throwsEngine('cannot_split'));
      // One millisecond inside a very slow clip rounds to a zero-length half.
      var slow = base();
      slow = addClip(slow, 'ov', videoClip('f', start: 0, startInSource: 0, durationMs: 1000, speed: 0.1));
      expect(() => splitClip(slow, 'f', atTimelineMs: 1, newId: () => 'r'), throwsEngine('cannot_split'));
    });

    test('split is rejected on a locked track', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, durationMs: 1000));
      final locked = setTrackFlags(project, 'v1', locked: true);
      expect(() => splitClip(locked, 'c', atTimelineMs: 500, newId: () => 'r'), throwsEngine('track_locked'));
    });

    test('split copies style, effects and splits keyframes at the cut', () {
      final styled = buildClip(
        't',
        label: 'Title',
        durationMs: 4000,
        textStyle: TextStyleSpec.standard,
        extensions: const {'text': 'Hello world'},
        effects: const [
          EffectInstance(id: 'fx1', effectType: 'blur', params: {'amount': 2}),
        ],
        keyframes: const [
          Keyframe(id: 'k1', timeMs: 500, property: 'opacity', value: 0.2),
          Keyframe(id: 'k2', timeMs: 3000, property: 'opacity', value: 1.0),
        ],
      );
      var project = base();
      project = addClip(project, 'ov', styled);
      final split = splitClip(project, 't', atTimelineMs: 1000, newId: () => 't2');
      final left = clipOf(split, 't');
      final right = clipOf(split, 't2');
      expect(left.textStyle, isNotNull);
      expect(right.textStyle, isNotNull);
      expect(clipText(left), 'Hello world');
      expect(clipText(right), 'Hello world');
      expect(left.effects.single.id, 'fx1');
      expect(right.effects.single.id, 'fx1');
      expect(left.keyframes.map((k) => k.id), ['k1']);
      expect(right.keyframes.map((k) => k.id), ['k2']);
      expect(right.keyframes.single.timeMs, 2000);
    });

    test('a colliding new id is replaced by the next generated one', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, durationMs: 1000));
      project = addClip(project, 'v1', videoClip('taken', start: 2000, durationMs: 1000));
      final ids = ['taken', 'fresh'].iterator;
      final split = splitClip(project, 'c', atTimelineMs: 500, newId: () {
        ids.moveNext();
        return ids.current;
      });
      expect(trackOf(split, 'v1').clips.map((c) => c.id), ['c', 'fresh', 'taken']);
    });

    test('splitAt splits every covering clip on unlocked tracks only', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('v', start: 0, durationMs: 2000));
      project = addClip(project, 'ov', buildClip('o', sourceRef: 'm_img', timelineStartMs: 500, durationMs: 2000));
      project = addClip(project, 'a1', buildClip('a', sourceRef: 'm_aud', timelineStartMs: 0, durationMs: 2000));
      final lockedAudio = setTrackFlags(project, 'a1', locked: true);

      var counter = 0;
      String nextId() => 'n${++counter}';
      final split = splitAt(lockedAudio, atTimelineMs: 1000, newId: nextId);

      expect(trackOf(split, 'v1').clips.map((c) => c.id), ['v', 'n1']);
      expect(trackOf(split, 'ov').clips.map((c) => c.id), ['o', 'n2']);
      expect(trackOf(split, 'a1').clips.map((c) => c.id), ['a'], reason: 'locked track must not be split');
      expect(clipOf(split, 'n1').timelineStartMs, 1000);
      expect(clipOf(split, 'n2').timelineStartMs, 1000);
    });

    test('splitAt in a gap or exactly on a clip edge changes nothing', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('v', start: 0, durationMs: 1000));
      project = addClip(project, 'v1', videoClip('w', start: 2000, durationMs: 1000));
      var calls = 0;
      final atGap = splitAt(project, atTimelineMs: 1500, newId: () => 'n${++calls}');
      final atEdge = splitAt(project, atTimelineMs: 1000, newId: () => 'n${++calls}');
      expect(projectJsonFingerprint(atGap), projectJsonFingerprint(project));
      expect(projectJsonFingerprint(atEdge), projectJsonFingerprint(project));
      expect(calls, 0);
    });

    test('splitAt honours a track filter', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('v', start: 0, durationMs: 2000));
      project = addClip(project, 'ov', buildClip('o', sourceRef: 'm_img', timelineStartMs: 0, durationMs: 2000));
      var counter = 0;
      final split = splitAt(project, atTimelineMs: 1000, newId: () => 'n${++counter}', trackIds: {'ov'});
      expect(trackOf(split, 'v1').clips, hasLength(1));
      expect(trackOf(split, 'ov').clips, hasLength(2));
    });
  });

  group('rippleDeleteClip', () {
    test('removes the clip and closes its gap on the same track only', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('a', start: 0, durationMs: 1000));
      project = addClip(project, 'v1', videoClip('b', start: 1500, durationMs: 1000));
      project = addClip(project, 'v1', videoClip('c', start: 3000, durationMs: 1000));
      project = addClip(project, 'ov', buildClip('o', sourceRef: 'm_img', timelineStartMs: 4000, durationMs: 1000));

      final result = rippleDeleteClip(project, 'b');
      expect(findClip(result, 'b'), isNull);
      expect(trackOf(result, 'v1').clips.map((c) => c.id), ['a', 'c']);
      expect(clipOf(result, 'a').timelineStartMs, 0);
      // c moved left by b's duration (1000). The gap before b (500) stays.
      expect(clipOf(result, 'c').timelineStartMs, 2000);
      expect(clipOf(result, 'o').timelineStartMs, 4000);
      expect(timelineDurationMs(result), 5000);
    });

    test('removing the first clip moves everything after it to zero', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('a', start: 0, durationMs: 1000));
      project = addClip(project, 'v1', videoClip('b', start: 1000, durationMs: 500));
      final result = rippleDeleteClip(project, 'a');
      expect(clipOf(result, 'b').timelineStartMs, 0);
      expect(trackOf(result, 'v1').clips, hasLength(1));
    });

    test('removing the last clip shifts nothing', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('a', start: 0, durationMs: 1000));
      project = addClip(project, 'v1', videoClip('b', start: 1500, durationMs: 1000));
      final result = rippleDeleteClip(project, 'b');
      expect(clipOf(result, 'a').timelineStartMs, 0);
      expect(timelineDurationMs(result), 1000);
    });

    test('the shift is the clip timeline duration, including speed', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('a', start: 1000, durationMs: 4000, speed: 2)); // occupies 2000
      project = addClip(project, 'v1', videoClip('b', start: 3000, durationMs: 1000));
      final result = rippleDeleteClip(project, 'a');
      expect(clipOf(result, 'b').timelineStartMs, 1000);
    });

    test('overlapping clips on a non-primary track shift but never before the removed start', () {
      var project = base();
      project = addClip(project, 'ov', buildClip('x', sourceRef: 'm_img', timelineStartMs: 1000, durationMs: 1000));
      project = addClip(project, 'ov', buildClip('y', sourceRef: 'm_img', timelineStartMs: 1200, durationMs: 800));
      project = addClip(project, 'ov', buildClip('z', sourceRef: 'm_img', timelineStartMs: 400, durationMs: 400));
      final result = rippleDeleteClip(project, 'x');
      expect(clipOf(result, 'y').timelineStartMs, 1000);
      expect(clipOf(result, 'z').timelineStartMs, 400);
      expect(trackOf(result, 'ov').clips.map((c) => c.id), ['z', 'y']);
    });

    test('locked track and unknown clip are rejected; transitions on the removed clip are dropped', () {
      var project = addClip(base(), 'ov', videoClip('a', start: 0, durationMs: 1000));
      project = addClip(project, 'ov', videoClip('b', start: 1000, durationMs: 1000));
      final withTransition = project.copyWith(
        tracks: [
          for (final t in project.tracks)
            if (t.id == 'ov')
              t.copyWith(
                transitions: const [
                  TransitionInstance(id: 'tr', transitionType: 'crossDissolve', fromClipId: 'a', toClipId: 'b', durationMs: 200),
                ],
              )
            else
              t,
        ],
      );
      final result = rippleDeleteClip(withTransition, 'b');
      expect(trackOf(result, 'ov').transitions, isEmpty);
      expect(() => rippleDeleteClip(setTrackFlags(project, 'ov', locked: true), 'a'), throwsEngine('track_locked'));
      expect(() => rippleDeleteClip(project, 'missing'), throwsEngine('clip_not_found'));
    });
  });

  group('clip property edits', () {
    test('speed, volume, opacity and enabled edits update only the clip', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, durationMs: 2000));
      project = addClip(project, 'v1', videoClip('next', start: 2000, durationMs: 1000));

      final faster = setClipSpeed(project, 'c', 2);
      expect(clipOf(faster, 'c').speed, 2);
      expect(clipOf(faster, 'c').timelineDurationMs, 1000);
      expect(clipOf(faster, 'c').timelineEndMs, 1000);
      expect(timelineDurationMs(faster), 3000);

      // Slower than 0.5 would overlap "next" at 2000 -> rejected.
      expect(() => setClipSpeed(project, 'c', 0.5), throwsEngine('overlap_not_allowed'));

      final louder = setClipVolume(project, 'c', 1.5);
      expect(clipOf(louder, 'c').volume, 1.5);
      expect(clipOf(louder, 'next').volume, 1);

      final faded = setClipOpacity(project, 'c', 0.25);
      expect(clipOf(faded, 'c').opacity, 0.25);

      final off = setClipEnabled(project, 'c', false);
      expect(clipOf(off, 'c').enabled, isFalse);
    });

    test('speed can be raised on a clip followed by another one', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, durationMs: 4000));
      project = addClip(project, 'v1', videoClip('next', start: 4000, durationMs: 1000));
      final faster = setClipSpeed(project, 'c', 2);
      expect(clipOf(faster, 'c').timelineEndMs, 2000);
      expect(timelineDurationMs(faster), 5000);
    });

    test('out-of-range values and locked tracks are rejected', () {
      final project = addClip(base(), 'v1', videoClip('c', start: 0, durationMs: 2000));
      expect(() => setClipSpeed(project, 'c', 0), throwsEngine('invalid_clip'));
      expect(() => setClipSpeed(project, 'c', 101), throwsEngine('invalid_clip'));
      expect(() => setClipSpeed(project, 'c', double.nan), throwsEngine('invalid_clip'));
      final tiny = addClip(base(), 'v1', videoClip('t', start: 0, durationMs: 40));
      expect(() => setClipSpeed(tiny, 't', 100), throwsEngine('invalid_edit'));
      expect(() => setClipVolume(project, 'c', -0.1), throwsEngine('invalid_clip'));
      expect(() => setClipVolume(project, 'c', 2.5), throwsEngine('invalid_clip'));
      expect(() => setClipOpacity(project, 'c', 1.2), throwsEngine('invalid_clip'));
      expect(() => setClipVolume(project, 'missing', 1), throwsEngine('clip_not_found'));

      final locked = setTrackFlags(project, 'v1', locked: true);
      expect(() => setClipSpeed(locked, 'c', 2), throwsEngine('track_locked'));
      expect(() => setClipVolume(locked, 'c', 0.5), throwsEngine('track_locked'));
      expect(() => setClipOpacity(locked, 'c', 0.5), throwsEngine('track_locked'));
      expect(() => setClipEnabled(locked, 'c', false), throwsEngine('track_locked'));
      expect(() => setClipText(locked, 'c', 'x'), throwsEngine('track_locked'));
    });

    test('setClipText writes the text into clip extensions', () {
      var project = base();
      project = addClip(project, 'ov', textClip('t', text: 'Hello'));
      final edited = setClipText(project, 't', 'مرحبا');
      expect(clipText(clipOf(edited, 't')), 'مرحبا');
      expect(clipOf(edited, 't').textStyle, isNotNull);
      expect(clipText(clipOf(project, 't')), 'Hello');
    });

    test('setClipText keeps other extension keys', () {
      final custom = buildClip('c', sourceRef: null, label: 'x', durationMs: 500, textStyle: TextStyleSpec.standard, extensions: const {'text': 'a', 'font': 'plex'});
      var project = addClip(base(), 'ov', custom);
      project = setClipText(project, 'c', 'b');
      expect(clipOf(project, 'c').extensions['text'], 'b');
      expect(clipOf(project, 'c').extensions['font'], 'plex');
    });
  });

  group('duplicateClip, updateClip, removeClip', () {
    test('duplicateClip appends the copy right after the original', () {
      var project = addClip(base(), 'v1', videoClip('c', start: 0, durationMs: 1000));
      final copy = duplicateClip(project, 'c', newId: 'c2');
      expect(trackOf(copy, 'v1').clips.map((c) => c.id), ['c', 'c2']);
      expect(clipOf(copy, 'c2').timelineStartMs, 1000);
      expect(clipOf(copy, 'c2').durationMs, 1000);
      expect(clipOf(copy, 'c2').startInSourceMs, 0);
      expect(clipOf(copy, 'c').timelineEndMs, 1000);
    });

    test('duplicateClip rejects an existing id and a locked track', () {
      final project = addClip(base(), 'v1', videoClip('c', start: 0, durationMs: 1000));
      expect(() => duplicateClip(project, 'c', newId: 'c'), throwsEngine('duplicate_clip_id'));
      expect(
        () => duplicateClip(setTrackFlags(project, 'v1', locked: true), 'c', newId: 'n'),
        throwsEngine('track_locked'),
      );
    });

    test('updateClip replaces the clip and validates overlap', () {
      var project = base();
      project = addClip(project, 'v1', videoClip('c', start: 0, durationMs: 1000));
      project = addClip(project, 'v1', videoClip('d', start: 2000, durationMs: 1000));
      final clip = clipOf(project, 'c');
      final ok = updateClip(project, 'v1', clip.copyWith(volume: 0.3));
      expect(clipOf(ok, 'c').volume, 0.3);
      expect(() => updateClip(project, 'v1', clip.copyWith(timelineStartMs: 1500)), throwsEngine('overlap_not_allowed'));
      expect(() => updateClip(project, 'a1', clip), throwsEngine('clip_not_found'));
    });

    test('removeClip removes transitions attached to the clip and the clip itself', () {
      var project = addClip(base(), 'ov', videoClip('a', start: 0, durationMs: 1000));
      project = addClip(project, 'ov', videoClip('b', start: 1000, durationMs: 1000));
      project = project.copyWith(
        tracks: [
          for (final t in project.tracks)
            if (t.id == 'ov')
              t.copyWith(
                transitions: const [
                  TransitionInstance(id: 'tr', transitionType: 'crossDissolve', fromClipId: 'a', toClipId: 'b', durationMs: 200),
                ],
              )
            else
              t,
        ],
      );
      final result = removeClip(project, 'ov', 'a');
      expect(trackOf(result, 'ov').clips.map((c) => c.id), ['b']);
      expect(trackOf(result, 'ov').transitions, isEmpty);
      expect(() => removeClip(project, 'ov', 'missing'), throwsEngine('clip_not_found'));
    });
  });

  group('tracks', () {
    test('addTrack inserts at the index or at the end', () {
      var project = base();
      project = addTrack(project, buildTrack('t1', TrackType.text));
      expect(project.tracks.map((t) => t.id), ['v1', 'a1', 'ov', 't1']);
      project = addTrack(project, buildTrack('t0', TrackType.subtitle), index: 0);
      expect(project.tracks.map((t) => t.id), ['t0', 'v1', 'a1', 'ov', 't1']);
      project = addTrack(project, buildTrack('t9', TrackType.audio), index: 99);
      expect(project.tracks.last.id, 't9');
    });

    test('addTrack rejects duplicates, empty names and bad volume', () {
      final project = base();
      expect(() => addTrack(project, buildTrack('v1', TrackType.video)), throwsEngine('duplicate_track_id'));
      expect(() => addTrack(project, buildTrack('x', TrackType.audio, name: '  ')), throwsEngine('invalid_track'));
      expect(() => addTrack(project, buildTrack('x', TrackType.audio, volume: 3)), throwsEngine('invalid_track'));
      expect(() => addTrack(project, buildTrack('', TrackType.audio)), throwsEngine('invalid_track'));
    });

    test('removeTrack removes the track, rejects locked or unknown tracks', () {
      var project = addTrack(base(), buildTrack('t1', TrackType.text));
      project = removeTrack(project, 't1');
      expect(project.tracks.map((t) => t.id), ['v1', 'a1', 'ov']);
      expect(() => removeTrack(project, 't1'), throwsEngine('track_not_found'));
      expect(() => removeTrack(setTrackFlags(project, 'v1', locked: true), 'v1'), throwsEngine('track_locked'));
    });

    test('reorderTracks moves a track and can change which video track is primary', () {
      var project = base(tracks: [buildTrack('v1', TrackType.video), buildTrack('v2', TrackType.video), buildTrack('a1', TrackType.audio)]);
      final reordered = reorderTracks(project, fromIndex: 1, toIndex: 0);
      expect(reordered.tracks.map((t) => t.id), ['v2', 'v1', 'a1']);
      expect(isPrimaryVideoTrack(reordered, trackOf(reordered, 'v2')), isTrue);
      expect(isPrimaryVideoTrack(reordered, trackOf(reordered, 'v1')), isFalse);
      expect(() => reorderTracks(project, fromIndex: 9, toIndex: 0), throwsEngine('track_not_found'));

      // A clip that was rejected on the old primary track follows the new rule.
      var p = addClip(project, 'v1', videoClip('c', start: 0, durationMs: 1000));
      expect(() => addClip(p, 'v1', videoClip('d', start: 0, durationMs: 500)), throwsEngine('overlap_not_allowed'));
      p = reorderTracks(p, fromIndex: 1, toIndex: 0);
      expect(addClip(p, 'v1', videoClip('d', start: 0, durationMs: 500)).tracks[1].clips, hasLength(2));
    });

    test('setTrackFlags toggles mute, solo, lock and enabled, even on a locked track', () {
      var project = base();
      project = setTrackFlags(project, 'v1', muted: true, solo: true, locked: true);
      var track = trackOf(project, 'v1');
      expect(track.muted, isTrue);
      expect(track.solo, isTrue);
      expect(track.locked, isTrue);
      project = setTrackFlags(project, 'v1', locked: false);
      track = trackOf(project, 'v1');
      expect(track.locked, isFalse);
      expect(track.muted, isTrue, reason: 'flags that were not passed stay as they are');
      project = setTrackFlags(project, 'a1', enabled: false);
      expect(trackOf(project, 'a1').enabled, isFalse);
      expect(() => setTrackFlags(project, 'missing', muted: true), throwsEngine('track_not_found'));
    });

    test('updateTrack replaces metadata but keeps clips, effects and transitions', () {
      var project = addClip(base(), 'v1', videoClip('c', start: 0, durationMs: 1000));
      final existing = trackOf(project, 'v1');
      final updated = updateTrack(
        project,
        existing.copyWith(name: 'Main video', volume: 0.7, height: 72, muted: true),
      );
      final track = trackOf(updated, 'v1');
      expect(track.name, 'Main video');
      expect(track.volume, 0.7);
      expect(track.height, 72);
      expect(track.muted, isTrue);
      expect(track.clips.single.id, 'c');
      expect(track.type, TrackType.video);
      expect(() => updateTrack(project, buildTrack('missing', TrackType.audio)), throwsEngine('track_not_found'));
    });
  });
}
