import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_snapping.dart';

import 'support/timeline_fixtures.dart';

void main() {
  // 30 fps: one frame is 33.33 ms. Clip edges: 0, 1000, 3000, 5000, 7000.
  Project snappingProject({int fps = 30}) => buildProject(
    fps: fps,
    media: [videoMedia('m_vid'), imageMedia('m_img')],
    tracks: [
      buildTrack('v1', TrackType.video, clips: [
        buildClip('a', sourceRef: 'm_vid', timelineStartMs: 1000, durationMs: 2000),
        buildClip('b', sourceRef: 'm_vid', timelineStartMs: 5000, durationMs: 2000),
      ]),
      buildTrack('ov', TrackType.overlay, clips: [
        buildClip('o', sourceRef: 'm_img', timelineStartMs: 1000, durationMs: 1500),
      ]),
    ],
  );

  group('snapToFrame (frame grid)', () {
    test('rounds to the nearest frame boundary', () {
      expect(snapToFrame(0, 30), 0);
      expect(snapToFrame(10, 30), 0);
      expect(snapToFrame(20, 30), 33);
      expect(snapToFrame(1000, 25), 1000);
      expect(snapToFrame(1010, 25), 1000);
      expect(snapToFrame(1030, 25), 1040);
      expect(snapToFrame(2499, 24), 2500);
    });

    test('never returns a negative time and tolerates a zero frame rate', () {
      expect(snapToFrame(-100, 25), 0);
      expect(snapToFrame(1234, 0), 1234);
      expect(snapToFrame(-50, 0), 0);
    });

    test('is idempotent on frame boundaries', () {
      for (final fps in [24, 25, 30, 50, 60]) {
        for (var frame = 0; frame < 20; frame++) {
          final t = (frame * 1000 / fps).round();
          expect(snapToFrame(t, fps), snapToFrame(snapToFrame(t, fps), fps), reason: 'fps=$fps frame=$frame');
        }
      }
    });
  });

  group('TimelineSnapContext', () {
    test('collects playhead, zero and every clip edge', () {
      final project = snappingProject();
      final context = TimelineSnapContext.forProject(project, playheadMs: 4000);
      final times = context.candidates.map((c) => c.timeMs).toList();
      expect(times.toSet(), {0, 1000, 3000, 5000, 7000, 4000, 2500});
      // The overlay clip [1000, 2500) contributes 1000 and 2500.
      expect(context.candidates.where((c) => c.kind == SnapKind.playhead).single.timeMs, 4000);
      expect(context.candidates.where((c) => c.kind == SnapKind.zero).single.timeMs, 0);
      expect(context.candidates.where((c) => c.kind == SnapKind.clipEdge && c.clipId == 'o'), hasLength(2));
    });

    test('snaps to the playhead within the threshold', () {
      final context = TimelineSnapContext.forProject(snappingProject(), playheadMs: 4000);
      final result = context.snap(3980);
      expect(result.timeMs, 4000);
      expect(result.kind, SnapKind.playhead);
      expect(result.snapped, isTrue);
      expect(result.rawMs, 3980);
    });

    test('snaps to clip edges within the threshold', () {
      final context = TimelineSnapContext.forProject(snappingProject());
      final nearStart = context.snap(960);
      expect(nearStart.timeMs, 1000);
      expect(nearStart.kind, SnapKind.clipEdge);
      expect(nearStart.clipId, 'a');

      final nearEnd = context.snap(3040);
      expect(nearEnd.timeMs, 3000);
      expect(nearEnd.kind, SnapKind.clipEdge);
      expect(nearEnd.clipId, 'a');

      final nearB = context.snap(4980);
      expect(nearB.timeMs, 5000);
      expect(nearB.clipId, 'b');
    });

    test('snaps to zero', () {
      final context = TimelineSnapContext.forProject(snappingProject());
      final result = context.snap(60);
      expect(result.timeMs, 0);
      expect(result.kind, SnapKind.zero);
      expect(context.snap(-30).timeMs, 0);
    });

    test('falls back to the frame grid when nothing is in range', () {
      final context = TimelineSnapContext.forProject(snappingProject());
      // 2500 is a clip edge (overlay end) -> use 2600... it is within 120 of
      // 2500, so pick a point far from every edge: 4100.
      final result = context.snap(4100);
      expect(result.kind, SnapKind.frameGrid);
      expect(result.timeMs, snapToFrame(4100, 30));
      expect(result.snapped, isTrue);

      final offGrid = context.snap(4115);
      expect(offGrid.kind, SnapKind.frameGrid);
      expect(offGrid.timeMs, snapToFrame(4115, 30));
    });

    test('threshold edge: a target just outside the threshold is ignored', () {
      final context = TimelineSnapContext.forProject(snappingProject(), playheadMs: 6000);
      final inside = context.snap(5881, thresholdMs: 120);
      expect(inside.kind, SnapKind.playhead);
      expect(inside.timeMs, 6000);

      final outside = context.snap(5879, thresholdMs: 120);
      expect(outside.kind, SnapKind.frameGrid);
      expect(outside.timeMs, snapToFrame(5879, 30));
    });

    test('ties prefer the playhead, then clip edges, then zero', () {
      // Clip starts at 1000 and the playhead is 1000 too.
      final project = buildProject(
        media: [videoMedia('m_vid')],
        tracks: [
          buildTrack('v1', TrackType.video, clips: [buildClip('a', sourceRef: 'm_vid', timelineStartMs: 1000, durationMs: 1000)]),
        ],
      );
      final context = TimelineSnapContext.forProject(project, playheadMs: 1000);
      final result = context.snap(990);
      expect(result.timeMs, 1000);
      expect(result.kind, SnapKind.playhead);

      // Two clips share an edge at 1000; the first one in track order wins.
      final shared = buildProject(
        media: [videoMedia('m_vid')],
        tracks: [
          buildTrack('v1', TrackType.video, clips: [buildClip('a', sourceRef: 'm_vid', timelineStartMs: 0, durationMs: 1000)]),
          buildTrack('ov', TrackType.overlay, clips: [buildClip('o', sourceRef: 'm_vid', timelineStartMs: 1000, durationMs: 1000)]),
        ],
      );
      final noPlayhead = TimelineSnapContext.forProject(shared);
      final tie = noPlayhead.snap(1010);
      expect(tie.timeMs, 1000);
      expect(tie.clipId, 'a');
    });

    test('excluded clips and the zero option change the target list', () {
      final project = snappingProject();
      final context = TimelineSnapContext.forProject(project, excludeClipIds: {'a'}, includeZero: false);
      final times = context.candidates.map((c) => c.timeMs).toSet();
      expect(times.contains(3000), isFalse);
      expect(times.contains(0), isFalse);
      expect(times.contains(5000), isTrue);

      // 60 ms no longer snaps to zero; it falls on the frame grid.
      final result = context.snap(60);
      expect(result.kind, SnapKind.frameGrid);
      expect(result.timeMs, snapToFrame(60, 30));
    });

    test('fps comes from the project', () {
      final context = TimelineSnapContext.forProject(snappingProject(fps: 25));
      expect(context.fps, 25);
      final result = context.snap(4110);
      expect(result.kind, SnapKind.frameGrid);
      expect(result.timeMs, snapToFrame(4110, 25));
    });
  });

  group('snapClipMove', () {
    final context = TimelineSnapContext.forProject(snappingProject(), playheadMs: 6000);

    test('snaps the start edge when it is closer to a target', () {
      // rawStart 960 -> start edge 40 from clip "a" start (1000); end 1960 is
      // far from every target.
      final result = context.snapClipMove(rawStartMs: 960, durationMs: 1000);
      expect(result.timeMs, 1000);
      expect(result.kind, SnapKind.clipEdge);
    });

    test('snaps the end edge when it is closer to a target', () {
      // rawStart 1480, duration 1000 -> end 2480 is 20 from overlay clip end 2500.
      final result = context.snapClipMove(rawStartMs: 1480, durationMs: 1000);
      expect(result.timeMs, 1500);
      expect(result.kind, SnapKind.clipEdge);
      expect(result.clipId, 'o');
      // start is 480 from 1000 (too far) and 1480 from 2500? no target for the start.
      expect(result.rawMs, 1480);
    });

    test('the closer of the two edges wins', () {
      // rawStart 2990 (10 from 3000), duration 2000 -> end 4990 (10 from 5000).
      // Equal distance: the start edge wins.
      final result = context.snapClipMove(rawStartMs: 2990, durationMs: 2000);
      expect(result.timeMs, 3000);
      expect(result.clipId, 'a');

      // rawStart 2900 (100 from 3000), duration 2000 -> end 5900? playhead 6000 is 100 away too...
      // Use duration 2050 so the end is 4950: 50 from 5000, start 100 from 3000.
      final endWins = context.snapClipMove(rawStartMs: 2900, durationMs: 2050);
      expect(endWins.timeMs, 2950);
      expect(endWins.clipId, 'b');
    });

    test('a snap that would push the start below zero clamps to zero', () {
      final project = buildProject(
        media: [videoMedia('m_vid')],
        tracks: [
          buildTrack('v1', TrackType.video, clips: [buildClip('a', sourceRef: 'm_vid', timelineStartMs: 0, durationMs: 1000)]),
        ],
      );
      // Only candidate is zero (start and end of clip a). Moving a 1000 ms clip
      // with rawStart -80 -> start snaps to 0; rawStart -1306 is out of range...
      final zeroContext = TimelineSnapContext.forProject(project, playheadMs: 500);
      final result = zeroContext.snapClipMove(rawStartMs: -60, durationMs: 1000);
      // Clip edges win ties over the implicit zero target, so this is clip a's
      // start edge at 0 (same time, higher priority).
      expect(result.kind, SnapKind.clipEdge);
      expect(result.clipId, 'a');
      expect(result.timeMs, 0);

      // End-edge snap: rawStart -520, duration 1000 -> end 480 is 20 from playhead 500
      // -> candidate start = 500 - 1000 = -500 -> clamped to zero.
      final clamped = zeroContext.snapClipMove(rawStartMs: -520, durationMs: 1000);
      expect(clamped.timeMs, 0);
      expect(clamped.kind, SnapKind.zero);
    });

    test('without a target in range the start snaps to the frame grid', () {
      final result = context.snapClipMove(rawStartMs: 1190, durationMs: 700);
      // start 1190 is 190 from 1000; end 1890 is 610 from 2500 -> grid.
      expect(result.kind, SnapKind.frameGrid);
      expect(result.timeMs, snapToFrame(1190, 30));
    });
  });

  group('snapTrimEdge', () {
    final project = snappingProject();

    test('snaps a trim edge to other clips and the playhead, never to itself', () {
      // Trimming clip "a"'s end; its own edges (1000, 3000) are excluded.
      final result = snapTrimEdge(project, rawEdgeMs: 2960, trimmedClipId: 'a', playheadMs: 6000, maxMs: 5000);
      // 3000 belongs to "a" only (overlay ends at 2500), so it is excluded.
      // Next target is the overlay end 2500 (too far) or playhead 6000 (too far).
      expect(result.kind, SnapKind.frameGrid);

      final toOverlay = snapTrimEdge(project, rawEdgeMs: 2530, trimmedClipId: 'a', maxMs: 5000);
      expect(toOverlay.timeMs, 2500);
      expect(toOverlay.kind, SnapKind.clipEdge);
      expect(toOverlay.clipId, 'o');

      final toPlayhead = snapTrimEdge(project, rawEdgeMs: 5960, trimmedClipId: 'a', playheadMs: 6000, maxMs: 7000);
      expect(toPlayhead.timeMs, 6000);
      expect(toPlayhead.kind, SnapKind.playhead);
    });

    test('min and max bounds clamp the result', () {
      final result = snapTrimEdge(project, rawEdgeMs: 500, trimmedClipId: 'a', minMs: 1200, maxMs: 2600);
      expect(result.timeMs, 1200);
      final high = snapTrimEdge(project, rawEdgeMs: 9000, trimmedClipId: 'a', minMs: 1200, maxMs: 2600);
      expect(high.timeMs, 2600);
    });

    test('time zero is not a trim target', () {
      final result = snapTrimEdge(project, rawEdgeMs: 40, trimmedClipId: 'a');
      expect(result.kind, SnapKind.frameGrid);
      expect(result.timeMs, snapToFrame(40, 30));
    });
  });

  group('clipEdgeTimes', () {
    test('returns sorted unique edges including zero', () {
      expect(clipEdgeTimes(snappingProject()), [0, 1000, 2500, 3000, 5000, 7000]);
      expect(clipEdgeTimes(snappingProject(), excludeClipIds: {'a', 'b'}), [0, 1000, 2500]);
    });

    test('ignores zero-length clips', () {
      final project = buildProject(
        media: [videoMedia('m_vid')],
        tracks: [
          buildTrack('v1', TrackType.video, clips: [
            buildClip('tiny', sourceRef: 'm_vid', timelineStartMs: 4000, durationMs: 10, speed: 100),
            buildClip('ok', sourceRef: 'm_vid', timelineStartMs: 0, durationMs: 1000),
          ]),
        ],
      );
      expect(clipEdgeTimes(project), [0, 1000]);
    });
  });

  group('frame helpers', () {
    test('frameAlignedDurationMs rounds a clip timeline duration to the grid', () {
      final clip = buildClip('c', durationMs: 1000, speed: 3); // 333 ms
      expect(clip.timelineDurationMs, 333);
      expect(frameAlignedDurationMs(clip, 30), 333);
      final slow = buildClip('s', durationMs: 1000, speed: 0.34); // 2941 ms
      expect(frameAlignedDurationMs(slow, 30), snapToFrame(2941, 30));
      expect(slow.timelineEndMs, 2941);
    });

    test('snapping helpers do not mutate the project', () {
      final project = snappingProject();
      final before = projectJsonFingerprint(project);
      TimelineSnapContext.forProject(project, playheadMs: 3000).snap(2990);
      snapTrimEdge(project, rawEdgeMs: 990, trimmedClipId: 'a');
      expect(projectJsonFingerprint(project), before);
    });
  });
}
