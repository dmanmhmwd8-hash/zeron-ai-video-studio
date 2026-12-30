import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/editor_labels.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/timeline/timeline_geometry.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/timeline/timeline_painter.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';

import 'support/editor_fakes.dart';

const String _videoId = 'm_video';
const String _audioId = 'm_audio';
const String _imageId = 'm_image';

/// Real file IO and isolates only advance while the test yields to the real
/// event loop (`runAsync`); pump between short real waits.
Future<void> _settle(WidgetTester tester) async {
  var cleanRounds = 0;
  for (var i = 0; i < 300; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      cleanRounds++;
      if (cleanRounds >= 10) {
        for (var extra = 0; extra < 10; extra++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 40));
        }
        return;
      }
    } else {
      cleanRounds = 0;
    }
  }
  fail('The editor did not become idle: a loading spinner is still visible.');
}

Future<void> _pumpEditor(WidgetTester tester, EditorHarness harness, String projectId) async {
  await tester.pumpWidget(
    ZeronAppScope(dependencies: harness.dependencies, initialLocation: AppRoutes.editorWorkspaceFor(projectId)),
  );
  await _settle(tester);
}

TimelinePainter _painter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(find.byKey(const ValueKey('editorTimelineCanvas')));
  return paint.painter! as TimelinePainter;
}

int _readoutMs(WidgetTester tester) {
  final text = tester.widget<Text>(find.byKey(const ValueKey('editorTimeReadout'))).data!;
  final head = text.split(' / ').first;
  final parts = head.split(':');
  final seconds = double.parse(parts[1]);
  return (int.parse(parts[0]) * 60 * 1000 + (seconds * 1000).round());
}

Project _bareProject(String id, {required List<MediaSource> media}) {
  final now = DateTime(2026, 1, 1);
  final base = Project.fromDraft(
    id: id,
    draft: const ProjectDraft(
      name: 'Editor demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: now,
  );
  return base.copyWith(mediaSources: media, tracks: const []);
}

List<MediaSource> _media({required bool bigVideo}) {
  final now = DateTime(2026, 1, 1);
  return [
    MediaSource(
      id: _videoId,
      name: 'clip.mp4',
      type: MediaType.video,
      storageMode: MediaStorageMode.copy,
      relativePath: 'media/clip.mp4',
      sizeBytes: 8,
      importedAt: now,
      durationMs: 8000,
      width: bigVideo ? 3840 : 1280,
      height: bigVideo ? 2160 : 720,
      fps: 30,
      hasAudio: true,
    ),
    MediaSource(
      id: _audioId,
      name: 'song.m4a',
      type: MediaType.audio,
      storageMode: MediaStorageMode.copy,
      relativePath: 'media/song.m4a',
      sizeBytes: 8,
      importedAt: now,
      durationMs: 9000,
      hasAudio: true,
    ),
    MediaSource(
      id: _imageId,
      name: 'photo.jpg',
      type: MediaType.image,
      storageMode: MediaStorageMode.copy,
      relativePath: 'media/photo.jpg',
      sizeBytes: 8,
      importedAt: now,
      width: 800,
      height: 600,
    ),
  ];
}

const List<TimelineTrack> _tracks = [
  TimelineTrack(
    id: 't_video',
    type: TrackType.video,
    name: 'Video 1',
    clips: [TimelineClip(id: 'c_video', sourceRef: _videoId, timelineStartMs: 0, durationMs: 6000)],
  ),
  TimelineTrack(
    id: 't_audio',
    type: TrackType.audio,
    name: 'Audio 1',
    clips: [TimelineClip(id: 'c_audio', sourceRef: _audioId, timelineStartMs: 0, durationMs: 6000)],
  ),
  TimelineTrack(
    id: 't_text',
    type: TrackType.text,
    name: 'Text 1',
    clips: [TimelineClip(id: 'c_text', label: 'Hello', timelineStartMs: 1500, durationMs: 2000)],
  ),
];

/// Writes the media files and saves the project with [tracks] on it.
Future<Project> _seed(
  EditorHarness harness, {
  bool bigVideo = false,
  List<TimelineTrack> tracks = const [],
}) async {
  final project = _bareProject('p_demo', media: _media(bigVideo: bigVideo));
  await harness.storage.ensureProjectLayout(project.id);
  final mediaDir = harness.storage.mediaDirectory(project.id);
  await mediaDir.create(recursive: true);
  for (final name in ['clip.mp4', 'song.m4a', 'photo.jpg']) {
    await File(p.join(mediaDir.path, name)).writeAsBytes(const [0, 0, 0, 0, 0, 0, 0, 0]);
  }
  return harness.repository.save(project.copyWith(tracks: tracks));
}

void main() {
  group('TimelineGeometry', () {
    TimelineGeometry geoFor(Project project, {double pps = 70, int scrollMs = 0, double width = 800}) => TimelineGeometry(
      project: project,
      pixelsPerMs: pps / 1000,
      scrollMs: scrollMs,
      viewportWidth: width,
      viewportHeight: 300,
      headerWidth: TimelineGeometry.headerWidthFor(width),
    );

    test('places clip blocks, handles and the playhead in pixels', () {
      final project = _bareProject('p', media: _media(bigVideo: false)).copyWith(tracks: _tracks);
      final geo = geoFor(project);
      expect(geo.lanes.length, 3);
      expect(geo.headerWidth, 148);
      expect(TimelineGeometry.headerWidthFor(360), 112);

      final videoLane = geo.lanes[0];
      final clip = videoLane.track.clips.first;
      final rect = geo.clipRectFor(videoLane, clip);
      expect(rect.left, closeTo(148, 0.001));
      expect(rect.width, closeTo(6000 * 0.07, 0.001));
      expect(rect.top, closeTo(TimelineGeometry.clipVerticalInset, 0.001));

      // Playhead at 2000 ms sits 140 px right of the header.
      expect(geo.playheadX(2000), closeTo(148 + 140, 0.001));
      expect(geo.timeForX(148 + 140), 2000);

      // A clip body hit vs the trim handles.
      final body = geo.hitClip(Offset(rect.left + rect.width / 2, rect.center.dy));
      expect(body, isNotNull);
      expect(body!.clip.id, 'c_video');
      expect(body.part, ClipHitPart.body);
      final startHit = geo.hitClip(Offset(rect.left + 2, rect.center.dy));
      expect(startHit!.part, ClipHitPart.startHandle);
      final endHit = geo.hitClip(Offset(rect.right - 2, rect.center.dy));
      expect(endHit!.part, ClipHitPart.endHandle);

      // Scrolling shifts everything by the scroll offset.
      final scrolled = geoFor(project, scrollMs: 1000);
      expect(scrolled.clipRectFor(scrolled.lanes[0], clip).left, closeTo(148 - 70, 0.001));
    });
  });

  testWidgets('workspace mounts, paints the clips and opens the base video at the playhead', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness()))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness, tracks: _tracks)))!;

    await _pumpEditor(tester, harness, project.id);

    expect(find.byKey(const ValueKey('editorTimelineCanvas')), findsOneWidget);
    expect(find.byKey(const ValueKey('editorTimelineRuler')), findsOneWidget);
    expect(find.byKey(const ValueKey('editorTimelineLanes')), findsOneWidget);
    expect(find.byKey(const ValueKey('editorPlayPause')), findsOneWidget);

    // The timeline painter holds the project with all three tracks and clips.
    final painter = _painter(tester);
    expect(painter.project.tracks.map((t) => t.id).toList(), ['t_video', 't_audio', 't_text']);
    expect(painter.project.tracks[0].clips.single.id, 'c_video');
    expect(painter.playheadMs, 0);
    expect(painter.viewportWidth, greaterThan(0));

    // Clip blocks are drawn where the geometry says: inside the visible area.
    final geo = TimelineGeometry(
      project: painter.project,
      pixelsPerMs: painter.pixelsPerMs,
      scrollMs: painter.scrollMs,
      viewportWidth: painter.viewportWidth,
      viewportHeight: 300,
      headerWidth: painter.headerWidth,
    );
    final rect = geo.clipRectFor(geo.lanes[0], geo.lanes[0].track.clips.first);
    expect(rect.left, greaterThanOrEqualTo(painter.headerWidth));
    expect(rect.right, lessThanOrEqualTo(painter.viewportWidth));
    expect(rect.width, greaterThan(100));

    // The real preview player adapter was opened with the video file under the
    // playhead, and the readout shows the timeline time.
    expect(harness.players, isNotEmpty);
    expect(harness.players.first.currentPath, endsWith(p.join('media', 'clip.mp4')));
    expect(find.byKey(const ValueKey('fakePlayerView')), findsOneWidget);
    final readout = tester.widget<Text>(find.byKey(const ValueKey('editorTimeReadout'))).data!;
    expect(readout, '${formatEditorTime(0)} / ${formatEditorTime(6000)}');
  });

  testWidgets('dragging the ruler scrubs the playhead and updates the time readout', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness()))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness, tracks: _tracks)))!;

    await _pumpEditor(tester, harness, project.id);
    final painter = _painter(tester);
    expect(_readoutMs(tester), 0);

    final ruler = tester.getRect(find.byKey(const ValueKey('editorTimelineRuler')));
    // 70 px per second: moving 140 px right of second 1 lands on second 3.
    final start = Offset(ruler.left + painter.headerWidth + 70, ruler.center.dy);
    final gesture = await tester.startGesture(start);
    await tester.pump();
    await gesture.moveBy(const Offset(140, 0));
    await tester.pump();
    await gesture.up();
    await _settle(tester);

    final ms = _readoutMs(tester);
    expect((ms - 3000).abs(), lessThan(200), reason: 'playhead should be near 3.0 s, readout was $ms ms');
    expect(_painter(tester).playheadMs, closeTo(ms, 200));
  });

  testWidgets('dragging a clip moves it, the end handle trims it, pinch zooms', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness()))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness, tracks: _tracks)))!;

    await _pumpEditor(tester, harness, project.id);
    final lanes = tester.getRect(find.byKey(const ValueKey('editorTimelineLanes')));
    final before = _painter(tester);

    // The timeline canvas is the lanes area; its top-left is the geometry origin.
    Rect clipGlobalRect() {
      final p = _painter(tester);
      final geo = TimelineGeometry(
        project: p.project,
        pixelsPerMs: p.pixelsPerMs,
        scrollMs: p.scrollMs,
        viewportWidth: p.viewportWidth,
        viewportHeight: lanes.height,
        headerWidth: p.headerWidth,
      );
      final rect = geo.clipRectFor(geo.lanes[0], geo.lanes[0].track.clips.first);
      return rect.shift(lanes.topLeft);
    }

    final startRect = clipGlobalRect();
    expect(startRect.width, closeTo(6000 * before.pixelsPerMs, 1));

    // Move: drag the clip body 70 px right = 1000 ms at the default zoom.
    final body = Offset(startRect.left + startRect.width / 2, startRect.center.dy);
    final move = await tester.startGesture(body);
    await tester.pump();
    for (var i = 0; i < 7; i++) {
      await move.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await move.up();
    await _settle(tester);
    var clip = _painter(tester).project.tracks[0].clips.first;
    expect(clip.timelineStartMs, closeTo(1000, 80), reason: 'clip should have moved to ~1000 ms');

    // Trim: drag the end handle 70 px left (1000 ms shorter, snapped to the
    // audio clip's 6000 ms end).
    final movedRect = clipGlobalRect();
    final handle = Offset(movedRect.right - 4, movedRect.center.dy);
    final trim = await tester.startGesture(handle);
    await tester.pump();
    for (var i = 0; i < 7; i++) {
      await trim.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await trim.up();
    await _settle(tester);
    clip = _painter(tester).project.tracks[0].clips.first;
    expect(clip.timelineStartMs, closeTo(1000, 80));
    expect(clip.durationMs, closeTo(5000, 120), reason: 'clip should now end near 6000 ms');

    // Pinch out with two fingers zooms in (more pixels per second).
    final ppmBefore = _painter(tester).pixelsPerMs;
    final center = Offset(lanes.center.dx, lanes.top + 30);
    final f1 = await tester.startGesture(center - const Offset(20, 0), pointer: 1);
    final f2 = await tester.startGesture(center + const Offset(20, 0), pointer: 2);
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await f1.moveBy(const Offset(-12, 0));
      await f2.moveBy(const Offset(12, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await f1.up();
    await f2.up();
    await _settle(tester);
    expect(_painter(tester).pixelsPerMs, greaterThan(ppmBefore * 1.2));
  });

  testWidgets('play/pause, frame step and fullscreen drive the preview', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness()))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness, tracks: _tracks)))!;

    await _pumpEditor(tester, harness, project.id);
    final player = harness.players.first;
    expect(player.isPlaying, isFalse);

    // Frame step: one frame at 30 fps is 33 ms.
    await tester.tap(find.byKey(const ValueKey('editorStepForward')));
    await _settle(tester);
    expect(_painter(tester).playheadMs, 33);
    await tester.tap(find.byKey(const ValueKey('editorStepBack')));
    await _settle(tester);
    expect(_painter(tester).playheadMs, 0);

    // Play advances the timeline clock and the player; pause stops both.
    await tester.tap(find.byKey(const ValueKey('editorPlayPause')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(player.isPlaying, isTrue);
    final moved = _painter(tester).playheadMs;
    expect(moved, greaterThan(200));
    await tester.tap(find.byKey(const ValueKey('editorPlayPause')));
    await tester.pump();
    expect(player.isPlaying, isFalse);

    // Mute pauses the sound without stopping playback.
    await tester.tap(find.byKey(const ValueKey('editorMute')));
    await tester.pump();
    expect(player.appliedVolume, 0);

    // Fullscreen swaps to the fullscreen player and exits back.
    await tester.tap(find.byKey(const ValueKey('editorFullscreen')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('editorExitFullscreenButton')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('editorExitFullscreenButton')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('editorFullscreen')), findsOneWidget);
  });

  testWidgets('adding media from the project, undo/redo and autosave round-trip', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness()))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness)))!;

    await _pumpEditor(tester, harness, project.id);
    expect(_painter(tester).project.tracks, isEmpty);

    // Add the video source from the project's media through the sheet.
    await tester.tap(find.byKey(const ValueKey('editorAddMediaButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.byKey(const ValueKey('editorAddMedia-$_videoId')), findsOneWidget);
    expect(find.byKey(const ValueKey('editorAddMedia-$_audioId')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('editorAddMedia-$_videoId')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await _settle(tester);

    var painter = _painter(tester);
    expect(painter.project.tracks.length, 1);
    expect(painter.project.tracks.single.type, TrackType.video);
    final clip = painter.project.tracks.single.clips.single;
    expect(clip.sourceRef, _videoId);
    expect(clip.durationMs, 8000);

    // Undo removes the clip (and the track it created); redo restores both.
    await tester.tap(find.byKey(const ValueKey('editorUndo')));
    await _settle(tester);
    expect(_painter(tester).project.tracks, isEmpty);

    await tester.tap(find.byKey(const ValueKey('editorRedo')));
    await _settle(tester);
    painter = _painter(tester);
    expect(painter.project.tracks.single.clips.single.sourceRef, _videoId);

    // Autosave: wait for the debounce to fire and the real file write to finish.
    // Poll the repository instead of a single fixed sleep so a slow CI disk
    // cannot make this flaky.
    await tester.pump(const Duration(milliseconds: 800));
    Project? saved;
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
      saved = await tester.runAsync(() => harness.repository.load(project.id));
      if (saved != null && saved.tracks.length == 1) break;
    }
    saved ??= await tester.runAsync(() => harness.repository.load(project.id));
    expect(saved!.tracks.length, 1);
    expect(saved.tracks.single.clips.single.sourceRef, _videoId);

    // Reopen the workspace: the same timeline is loaded back.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpEditor(tester, harness, project.id);
    expect(_painter(tester).project.tracks.single.clips.single.sourceRef, _videoId);
  });

  testWidgets('adding a text clip creates a text track; undo and redo revert it', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness()))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness)))!;

    await _pumpEditor(tester, harness, project.id);

    await tester.tap(find.byKey(const ValueKey('editorAddTextButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.enterText(find.byKey(const ValueKey('editorAddTextField')), 'Title card');
    await tester.tap(find.byKey(const ValueKey('editorAddTextConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await _settle(tester);

    var tracks = _painter(tester).project.tracks;
    expect(tracks.length, 1);
    expect(tracks.single.type, TrackType.text);
    expect(tracks.single.clips.single.label, 'Title card');
    expect(tracks.single.clips.single.durationMs, 3000);

    await tester.tap(find.byKey(const ValueKey('editorUndo')));
    await _settle(tester);
    expect(_painter(tester).project.tracks, isEmpty);

    await tester.tap(find.byKey(const ValueKey('editorRedo')));
    await _settle(tester);
    expect(_painter(tester).project.tracks.single.clips.single.label, 'Title card');
  });

  testWidgets('a heavy video gets a cached proxy, plays from it and shows the proxy badge', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness()))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness, bigVideo: true, tracks: _tracks)))!;

    await _pumpEditor(tester, harness, project.id);

    expect(harness.processing.transcodeRequests, hasLength(1));
    final request = harness.processing.transcodeRequests.single;
    expect(request.inputPath, endsWith(p.join('media', 'clip.mp4')));
    expect(request.maxEdge, 960);
    expect(request.videoBitrateKbps, 1600);
    final proxyPath = p.join(harness.storage.proxiesDirectory(project.id).path, '$_videoId.mp4');
    expect(request.outputPath, proxyPath);
    expect(File(proxyPath).existsSync(), isTrue);

    // The preview player opened the proxy; the badge says the preview is a proxy.
    expect(harness.players.first.currentPath, proxyPath);
    expect(find.byKey(const ValueKey('editorProxyBadge')), findsOneWidget);
    expect(find.byKey(const ValueKey('editorProxyPendingBadge')), findsNothing);

    // Reopen: the proxy on disk is reused, not regenerated.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpEditor(tester, harness, project.id);
    expect(harness.processing.transcodeRequests, hasLength(1));
    expect(find.byKey(const ValueKey('editorProxyBadge')), findsOneWidget);
  });

  testWidgets('a light video plays from the original file with no proxy', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness()))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness, tracks: _tracks)))!;

    await _pumpEditor(tester, harness, project.id);

    expect(harness.processing.transcodeRequests, isEmpty);
    expect(harness.players.first.currentPath, endsWith(p.join('media', 'clip.mp4')));
    expect(find.byKey(const ValueKey('editorProxyBadge')), findsNothing);
  });

  testWidgets('Arabic locale: chrome is RTL, the timeline canvas stays left-to-right', (tester) async {
    final harness = (await tester.runAsync(
      () => buildEditorHarness(settings: const AppSettings(language: AppLanguage.ar, onboardingSeen: true)),
    ))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness, tracks: _tracks)))!;

    await _pumpEditor(tester, harness, project.id);

    // Timeline canvas (ruler and lanes) is pinned to LTR so time runs left to right.
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('editorTimelineRuler')))), TextDirection.ltr);
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('editorTimelineLanes')))), TextDirection.ltr);
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('editorTimelineCanvas')))), TextDirection.ltr);
    // Player transport and toolbar follow the app locale.
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('editorPlayPause')))), TextDirection.rtl);
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('editorAddMediaButton')))), TextDirection.rtl);
  });

  testWidgets('the editor is reachable from the project overview', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness()))!;
    addTearDown(harness.dispose);
    final project = (await tester.runAsync(() => _seed(harness, tracks: _tracks)))!;

    await tester.pumpWidget(
      ZeronAppScope(dependencies: harness.dependencies, initialLocation: '/projects/${project.id}'),
    );
    await _settle(tester);

    final openButton = find.byKey(const ValueKey('projectOpenEditor'));
    expect(openButton, findsOneWidget);
    await tester.ensureVisible(openButton);
    await tester.tap(openButton);
    await _settle(tester);

    expect(find.byKey(const ValueKey('editorTimelineCanvas')), findsOneWidget);
    expect(find.byKey(const ValueKey('editorPlayPause')), findsOneWidget);
    expect(_painter(tester).project.tracks.length, 3);
  });
}
