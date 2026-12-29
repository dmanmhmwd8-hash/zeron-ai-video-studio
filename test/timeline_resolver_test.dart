import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_resolver.dart';

import 'support/timeline_fixtures.dart';

void main() {
  final media = [videoMedia('m_vid', durationMs: 5000), imageMedia('m_img'), audioMedia('m_aud', durationMs: 5000)];

  Project projectWith(List<TimelineTrack> tracks) => buildProject(media: media, tracks: tracks);

  group('resolveTimeline: basic range rules', () {
    final project = projectWith([
      buildTrack('v1', TrackType.video, clips: [buildClip('c1', sourceRef: 'm_vid', timelineStartMs: 1000, durationMs: 2000)]),
    ]);

    test('nothing is active before the clip starts', () {
      final r = resolveTimeline(project, 0);
      expect(r.isEmpty, isTrue);
      expect(r.topVisual, isNull);
      expect(resolveTimeline(project, 999).visibleClips, isEmpty);
    });

    test('the clip is active on its half-open range and maps source time', () {
      final first = resolveTimeline(project, 1000);
      expect(first.visibleClips, hasLength(1));
      expect(first.audibleClips, hasLength(1));
      final resolved = first.topVisual!;
      expect(resolved.clip.id, 'c1');
      expect(resolved.localMs, 0);
      expect(resolved.sourceTimeMs, 0);
      expect(resolved.sourceMs, 0);
      expect(resolved.visible, isTrue);
      expect(resolved.audible, isTrue);
      expect(resolved.effectiveVolume, 1);

      final middle = resolveTimeline(project, 1750).topVisual!;
      expect(middle.localMs, 750);
      expect(middle.sourceTimeMs, 750);
      expect(middle.sourceMs, 750);

      final last = resolveTimeline(project, 2999).topVisual!;
      expect(last.localMs, 1999);
      expect(last.sourceTimeMs, 1999);
    });

    test('the clip is no longer active at its end time (half-open)', () {
      expect(resolveTimeline(project, 3000).isEmpty, isTrue);
      expect(resolveTimeline(project, 999999).isEmpty, isTrue);
    });

    test('source in-point is added to the mapped time', () {
      final offset = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('c1', sourceRef: 'm_vid', timelineStartMs: 0, startInSourceMs: 1250, durationMs: 1000)]),
      ]);
      expect(resolveTimeline(offset, 0).topVisual!.sourceTimeMs, 1250);
      expect(resolveTimeline(offset, 300).topVisual!.sourceTimeMs, 1550);
      expect(resolveTimeline(offset, 1000).isEmpty, isTrue);
    });
  });

  group('resolveTimeline: edge cases', () {
    test('zero-length clips never resolve', () {
      // durationMs / speed rounds to zero.
      expect(buildClip('tiny', durationMs: 10, speed: 100).timelineDurationMs, 0);
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('tiny', sourceRef: 'm_vid', durationMs: 10, speed: 100)]),
        buildTrack('a1', TrackType.audio, clips: [buildClip('zero', sourceRef: 'm_aud', durationMs: 0)]),
      ]);
      for (final t in [0, 1, 5, 100]) {
        expect(resolveTimeline(project, t).isEmpty, isTrue, reason: 't=$t');
      }
      expect(timelineDurationMs(project), 0);
    });

    test('a clip that starts in the future resolves to nothing earlier', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('late', sourceRef: 'm_vid', timelineStartMs: 5000, durationMs: 1000)]),
      ]);
      expect(resolveTimeline(project, 0).isEmpty, isTrue);
      expect(resolveTimeline(project, 4999).isEmpty, isTrue);
      expect(resolveTimeline(project, 5000).visibleClips, hasLength(1));
      expect(resolveTimeline(project, 6000).isEmpty, isTrue);
      expect(resolveTimeline(project, 50000).isEmpty, isTrue);
    });

    test('gaps resolve to nothing', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [
          buildClip('a', sourceRef: 'm_vid', timelineStartMs: 0, durationMs: 1000),
          buildClip('b', sourceRef: 'm_vid', timelineStartMs: 2000, durationMs: 1000),
        ]),
      ]);
      expect(resolveTimeline(project, 0).visibleClips.single.clip.id, 'a');
      expect(resolveTimeline(project, 999).visibleClips.single.clip.id, 'a');
      expect(resolveTimeline(project, 1000).isEmpty, isTrue);
      expect(resolveTimeline(project, 1999).isEmpty, isTrue);
      expect(resolveTimeline(project, 2000).visibleClips.single.clip.id, 'b');
      expect(resolveTimeline(project, 3000).isEmpty, isTrue);
    });

    test('adjacent clips hand over exactly at the cut', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [
          buildClip('a', sourceRef: 'm_vid', timelineStartMs: 0, durationMs: 1000),
          buildClip('b', sourceRef: 'm_vid', timelineStartMs: 1000, durationMs: 1000),
        ]),
      ]);
      expect(resolveTimeline(project, 999).visibleClips.map((r) => r.clip.id), ['a']);
      expect(resolveTimeline(project, 1000).visibleClips.map((r) => r.clip.id), ['b']);
    });
  });

  group('resolveTimeline: speed', () {
    test('faster clips map source time faster and occupy less timeline', () {
      final clip = buildClip('fast', sourceRef: 'm_vid', durationMs: 2000, speed: 2);
      expect(clip.timelineDurationMs, 1000);
      final project = projectWith([buildTrack('v1', TrackType.video, clips: [clip])]);

      expect(resolveTimeline(project, 0).topVisual!.sourceTimeMs, 0);
      expect(resolveTimeline(project, 250).topVisual!.sourceTimeMs, 500);
      expect(resolveTimeline(project, 999).topVisual!.sourceMs, 1998);
      expect(resolveTimeline(project, 1000).isEmpty, isTrue);
    });

    test('slow motion maps source time slower and occupies more timeline', () {
      final clip = buildClip('slow', sourceRef: 'm_vid', durationMs: 1000, speed: 0.5);
      expect(clip.timelineDurationMs, 2000);
      final project = projectWith([buildTrack('v1', TrackType.video, clips: [clip])]);

      expect(resolveTimeline(project, 750).topVisual!.sourceTimeMs, 375);
      expect(resolveTimeline(project, 1999).topVisual!.sourceTimeMs, 999.5);
      expect(resolveTimeline(project, 2000).isEmpty, isTrue);
      // Seeking never asks the decoder for the exact end of the source.
      expect(clipSourceSeekMs(clip, 1999), 999);
      expect(clipSourceSeekMs(clip, 1000), 500);
    });

    test('odd speeds follow round(duration / speed)', () {
      final clip = buildClip('third', sourceRef: 'm_vid', durationMs: 1000, speed: 3);
      expect(clip.timelineDurationMs, 333);
      final project = projectWith([buildTrack('v1', TrackType.video, clips: [clip])]);
      expect(resolveTimeline(project, 332).topVisual!.sourceTimeMs, closeTo(996, 0.001));
      expect(resolveTimeline(project, 333).isEmpty, isTrue);
    });

    test('speed change keeps the timeline position', () {
      final fast = buildClip('fast', sourceRef: 'm_vid', timelineStartMs: 500, startInSourceMs: 100, durationMs: 1000, speed: 4);
      final project = projectWith([buildTrack('v1', TrackType.video, clips: [fast])]);
      expect(timelineDurationMs(project), 750);
      expect(resolveTimeline(project, 500).topVisual!.sourceTimeMs, 100);
      expect(resolveTimeline(project, 510).topVisual!.sourceTimeMs, 140);
      expect(resolveTimeline(project, 749).topVisual!.sourceMs, 1096);
      expect(resolveTimeline(project, 750).isEmpty, isTrue);
    });
  });

  group('resolveTimeline: audibility, tracks and layers', () {
    test('overlapping audio clips on several tracks are all audible in track order', () {
      final project = projectWith([
        buildTrack('a1', TrackType.audio, volume: 0.5, clips: [
          buildClip('music', sourceRef: 'm_aud', timelineStartMs: 0, durationMs: 4000, volume: 0.8),
        ]),
        buildTrack('a2', TrackType.audio, clips: [
          buildClip('voice', sourceRef: 'm_aud', timelineStartMs: 1000, durationMs: 1000, volume: 1.5),
        ]),
      ]);

      final at0 = resolveTimeline(project, 500);
      expect(at0.audibleClips.map((r) => r.clip.id), ['music']);
      expect(at0.audibleClips.single.effectiveVolume, closeTo(0.4, 1e-9));
      expect(at0.visibleClips, isEmpty);

      final overlap = resolveTimeline(project, 1500);
      expect(overlap.audibleClips.map((r) => r.clip.id), ['music', 'voice']);
      expect(overlap.audibleClips[0].track.id, 'a1');
      expect(overlap.audibleClips[1].track.id, 'a2');
      expect(overlap.audibleClips[1].effectiveVolume, 1.5);

      expect(resolveTimeline(project, 2000).audibleClips.map((r) => r.clip.id), ['music']);
      expect(resolveTimeline(project, 4000).isEmpty, isTrue);
    });

    test('video track is both visible and audible; muted video stays visible', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('c', sourceRef: 'm_vid', durationMs: 2000)]),
      ]);
      expect(resolveTimeline(project, 100).audibleClips, hasLength(1));

      final muted = project.copyWith(tracks: [project.tracks.first.copyWith(muted: true)]);
      final r = resolveTimeline(muted, 100);
      expect(r.visibleClips, hasLength(1));
      expect(r.audibleClips, isEmpty);
    });

    test('mute, volume zero, clip disable and opacity zero', () {
      final base = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('c', sourceRef: 'm_vid', durationMs: 2000, volume: 0)]),
      ]);
      // Volume 0: visible, not audible.
      var r = resolveTimeline(base, 100);
      expect(r.visibleClips, hasLength(1));
      expect(r.audibleClips, isEmpty);

      // Opacity 0: not visible, still audible.
      final transparent = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('c', sourceRef: 'm_vid', durationMs: 2000, opacity: 0)]),
      ]);
      r = resolveTimeline(transparent, 100);
      expect(r.visibleClips, isEmpty);
      expect(r.audibleClips, hasLength(1));

      // Disabled clip: neither.
      final disabledClip = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('c', sourceRef: 'm_vid', durationMs: 2000, enabled: false)]),
      ]);
      expect(resolveTimeline(disabledClip, 100).isEmpty, isTrue);

      // Disabled track: neither.
      final disabledTrack = projectWith([
        buildTrack('v1', TrackType.video, enabled: false, clips: [buildClip('c', sourceRef: 'm_vid', durationMs: 2000)]),
      ]);
      expect(resolveTimeline(disabledTrack, 100).isEmpty, isTrue);

      // Track volume 0: not audible, still visible.
      final silentTrack = projectWith([
        buildTrack('v1', TrackType.video, volume: 0, clips: [buildClip('c', sourceRef: 'm_vid', durationMs: 2000)]),
      ]);
      r = resolveTimeline(silentTrack, 100);
      expect(r.visibleClips, hasLength(1));
      expect(r.audibleClips, isEmpty);
    });

    test('solo silences other audio but keeps every picture', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('videoClip', sourceRef: 'm_vid', durationMs: 2000)]),
        buildTrack('a1', TrackType.audio, clips: [buildClip('music', sourceRef: 'm_aud', durationMs: 2000)]),
        buildTrack('a2', TrackType.audio, solo: true, clips: [buildClip('voice', sourceRef: 'm_aud', durationMs: 2000)]),
      ]);
      final r = resolveTimeline(project, 500);
      expect(r.audibleClips.map((c) => c.clip.id), ['voice']);
      expect(r.visibleClips.map((c) => c.clip.id), ['videoClip']);
    });

    test('a solo on a track that is also muted is still silent', () {
      final project = projectWith([
        buildTrack('a1', TrackType.audio, clips: [buildClip('music', sourceRef: 'm_aud', durationMs: 2000)]),
        buildTrack('a2', TrackType.audio, solo: true, muted: true, clips: [buildClip('voice', sourceRef: 'm_aud', durationMs: 2000)]),
      ]);
      expect(resolveTimeline(project, 500).audibleClips, isEmpty);
    });

    test('locked tracks still resolve; lock is reported for the editor', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, locked: true, clips: [buildClip('locked', sourceRef: 'm_vid', durationMs: 2000)]),
      ]);
      final r = resolveTimeline(project, 100);
      expect(r.visibleClips, hasLength(1));
      expect(r.audibleClips, hasLength(1));
      expect(r.topVisual!.locked, isTrue);
    });

    test('layers are ordered bottom to top by track order, gaps in tracks allowed', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('base', sourceRef: 'm_vid', durationMs: 4000)]),
        buildTrack('ov', TrackType.overlay, clips: [
          buildClip('img', sourceRef: 'm_img', timelineStartMs: 1000, durationMs: 2000),
        ]),
        buildTrack('t1', TrackType.text, clips: [textClip('title', timelineStartMs: 2000, durationMs: 1000)]),
        buildTrack('s1', TrackType.subtitle, clips: [subtitleClip('cap', timelineStartMs: 2500, durationMs: 1000)]),
      ]);

      expect(resolveTimeline(project, 500).visibleClips.map((c) => c.clip.id), ['base']);
      expect(resolveTimeline(project, 1500).visibleClips.map((c) => c.clip.id), ['base', 'img']);
      expect(resolveTimeline(project, 2000).visibleClips.map((c) => c.clip.id), ['base', 'img', 'title']);
      final r = resolveTimeline(project, 2600);
      expect(r.visibleClips.map((c) => c.clip.id), ['base', 'img', 'title', 'cap']);
      expect(r.topVisual!.clip.id, 'cap');
      // Generated clips (text, subtitle, image) never produce sound.
      expect(r.audibleClips.map((c) => c.clip.id), ['base']);
      // The list is newest-last, layerIndex grows with the track order.
      expect(r.visibleClips.map((c) => c.layerIndex), [0, 1, 2, 3]);
      expect(r.visibleClips.map((c) => c.track.id), ['v1', 'ov', 't1', 's1']);
    });

    test('effect tracks and picture-in-picture/overlay rules', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('base', sourceRef: 'm_vid', durationMs: 2000)]),
        buildTrack('fx', TrackType.effect, clips: [buildClip('fxClip', label: 'blur', durationMs: 2000)]),
        buildTrack('pip', TrackType.pictureInPicture, clips: [buildClip('pipClip', sourceRef: 'm_vid', durationMs: 2000)]),
      ]);
      final r = resolveTimeline(project, 100);
      expect(r.visibleClips.map((c) => c.clip.id), ['base', 'pipClip']);
      // PiP tracks are visual-only in this phase; effect tracks never resolve.
      expect(r.audibleClips.map((c) => c.clip.id), ['base']);
    });

    test('images on an image track are visible but never audible', () {
      final project = projectWith([
        buildTrack('i1', TrackType.image, clips: [buildClip('still', sourceRef: 'm_img', durationMs: 3000)]),
      ]);
      final r = resolveTimeline(project, 1500);
      expect(r.visibleClips.single.clip.id, 'still');
      expect(r.visibleClips.single.sourceTimeMs, 1500 * 1.0);
      expect(r.audibleClips, isEmpty);
    });

    test('overlapping clips on one track are all returned, ordered by start then clip order', () {
      final project = projectWith([
        buildTrack('ov', TrackType.overlay, clips: [
          buildClip('second', sourceRef: 'm_img', timelineStartMs: 500, durationMs: 2000),
          buildClip('first', sourceRef: 'm_img', timelineStartMs: 0, durationMs: 2000),
          buildClip('third', sourceRef: 'm_img', timelineStartMs: 500, durationMs: 1000),
        ]),
      ]);
      // Track list order is start 0 then start 500; equal starts keep their
      // order inside the track list (second before third).
      final r = resolveTimeline(project, 800);
      expect(r.visibleClips.map((c) => c.clip.id), ['first', 'second', 'third']);
      expect(r.visibleOnTrack('ov'), hasLength(3));
      expect(r.topVisual!.clip.id, 'third');
      expect(r.visibleClips.map((c) => c.sourceTimeMs), [800, 300, 300]);
    });

    test('per-track helpers filter the resolution', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('base', sourceRef: 'm_vid', durationMs: 4000)]),
        buildTrack('a1', TrackType.audio, clips: [buildClip('music', sourceRef: 'm_aud', timelineStartMs: 1000, durationMs: 1000)]),
      ]);
      final r = resolveTimeline(project, 1500);
      expect(r.visibleOnTrack('a1'), isEmpty);
      expect(r.audibleOnTrack('a1').single.clip.id, 'music');
      expect(r.audibleOnTrack('v1').single.clip.id, 'base');
      expect(r.audibleOnTrack('missing'), isEmpty);
    });
  });

  group('durations', () {
    test('timeline duration is the end of the last clip on any track', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('a', sourceRef: 'm_vid', timelineStartMs: 1000, durationMs: 2000)]),
        buildTrack('a1', TrackType.audio, clips: [buildClip('b', sourceRef: 'm_aud', timelineStartMs: 0, durationMs: 5000)]),
        buildTrack('t1', TrackType.text, clips: [textClip('c', timelineStartMs: 100, durationMs: 1000)]),
      ]);
      expect(timelineDurationMs(project), 5000);
      expect(trackDurationMs(project.tracks[0]), 3000);
      expect(trackDurationMs(project.tracks[1]), 5000);
      expect(trackDurationMs(project.tracks[2]), 1100);
    });

    test('duration accounts for speed', () {
      final project = projectWith([
        buildTrack('v1', TrackType.video, clips: [buildClip('fast', sourceRef: 'm_vid', timelineStartMs: 0, durationMs: 4000, speed: 2)]),
        buildTrack('v2', TrackType.video, clips: [buildClip('slow', sourceRef: 'm_vid', timelineStartMs: 1000, durationMs: 2000, speed: 0.5)]),
      ]);
      expect(trackDurationMs(project.tracks[0]), 2000);
      expect(trackDurationMs(project.tracks[1]), 5000);
      expect(timelineDurationMs(project), 5000);
    });

    test('empty project has duration zero', () {
      expect(timelineDurationMs(buildProject()), 0);
      expect(trackDurationMs(buildTrack('v1', TrackType.video)), 0);
    });

    test('frame helpers', () {
      expect(frameDurationMs(30), 33);
      expect(frameDurationMs(25), 40);
      expect(frameDurationMs(0), 0);
      expect(snapToFrame(1010, 25), 1000);
      expect(snapToFrame(1030, 25), 1040);
      expect(snapToFrame(-40, 25), 0);
      expect(snapToFrame(500, 0), 500);
      expect(floorToFrame(1039, 25), 1000);
      expect(clipSourceTimeAt(buildClip('x', durationMs: 1000), 500), 500.0);
      expect(clipSourceTimeAt(buildClip('x', durationMs: 1000, timelineStartMs: 100), 50), isNull);
    });
  });

  group('source time helpers', () {
    test('clipSourceSeekMs clamps into the clip source range', () {
      final clip = buildClip('c', startInSourceMs: 500, durationMs: 1000, timelineStartMs: 200);
      expect(clipSourceSeekMs(clip, 200), 500);
      expect(clipSourceSeekMs(clip, 700), 1000);
      expect(clipSourceSeekMs(clip, 1200), 1499);
      // Outside the clip it clamps to the nearest edge.
      expect(clipSourceSeekMs(clip, 0), 500);
      expect(clipSourceSeekMs(clip, 5000), 1499);
    });

    test('media type helper sanity', () {
      expect(MediaType.values, hasLength(3));
      expect(isVisualTrackType(TrackType.video), isTrue);
      expect(isVisualTrackType(TrackType.audio), isFalse);
      expect(isVisualTrackType(TrackType.effect), isFalse);
      expect(isAudioTrackType(TrackType.video), isTrue);
      expect(isAudioTrackType(TrackType.image), isFalse);
    });
  });
}
