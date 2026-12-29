import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/desktop/application/dropped_media.dart';
import 'package:zeron_ai_video_studio/features/desktop/application/editor_shortcuts.dart';
import 'package:zeron_ai_video_studio/features/desktop/presentation/desktop_menu_bar.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/timeline/timeline_painter.dart';
import 'package:zeron_ai_video_studio/features/media/domain/media_file_types.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';

import 'support/editor_fakes.dart';

const String _videoId = 'm_video';

Project _bareProject(String id, {required List<MediaSource> media}) {
  final base = Project.fromDraft(
    id: id,
    draft: const ProjectDraft(
      name: 'Editor demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(mediaSources: media, tracks: const []);
}

List<MediaSource> _media() {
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
      durationMs: 6000,
      width: 1280,
      height: 720,
      fps: 30,
      hasAudio: true,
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
];

Future<Project> _seed(EditorHarness harness) async {
  final project = _bareProject('p_desktop', media: _media());
  await harness.storage.ensureProjectLayout(project.id);
  final mediaDir = harness.storage.mediaDirectory(project.id);
  await mediaDir.create(recursive: true);
  await File(p.join(mediaDir.path, 'clip.mp4')).writeAsBytes(const [0, 0, 0, 0, 0, 0, 0, 0]);
  return harness.repository.save(project.copyWith(tracks: _tracks));
}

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

TimelinePainter _painter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(find.byKey(const ValueKey('editorTimelineCanvas')));
  return paint.painter! as TimelinePainter;
}

Future<void> _pressWithCtrl(WidgetTester tester, LogicalKeyboardKey key, {bool shift = false}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
}

class _FakeExportRunner implements FfmpegRunner {
  final List<List<String>> calls = [];

  @override
  Future<FfmpegResult> probe(List<String> args) async => const FfmpegResult(
    exitCode: 0,
    output: '{"format":{"duration":"2.0","size":"2048"},"streams":[{"codec_type":"video","codec_name":"h264","width":640,"height":360}]}',
  );

  @override
  FfmpegJob start(List<String> args, {void Function(FfmpegProgress progress)? onProgress, void Function(String line)? onLog}) {
    calls.add(args);
    final completer = Completer<FfmpegResult>();
    final output = File(args.last);
    output.parent.createSync(recursive: true);
    output.writeAsBytesSync(List<int>.filled(2048, 7));
    scheduleMicrotask(() => completer.complete(const FfmpegResult(exitCode: 0, output: '')));
    return FfmpegJob(result: completer.future, onCancel: () {});
  }
}

Project _exportProject() {
  final base = Project.fromDraft(
    id: 'p_export_path',
    draft: const ProjectDraft(
      name: 'Desktop export',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(
    mediaSources: [
      MediaSource(
        id: _videoId,
        name: 'clip.mp4',
        type: MediaType.video,
        storageMode: MediaStorageMode.copy,
        relativePath: 'media/clip.mp4',
        sizeBytes: 8,
        importedAt: DateTime(2026, 1, 1),
        durationMs: 2000,
        width: 1280,
        height: 720,
        fps: 30,
        hasAudio: false,
      ),
    ],
    tracks: const [
      TimelineTrack(
        id: 't_video',
        type: TrackType.video,
        name: 'Video 1',
        clips: [TimelineClip(id: 'c1', sourceRef: _videoId, timelineStartMs: 0, durationMs: 2000)],
      ),
    ],
  );
}

void main() {
  group('Desktop helpers', () {
    test('window title carries the project name, or the app name when empty', () {
      expect(desktopWindowTitle('  '), 'ZERON AI Video Studio');
      expect(desktopWindowTitle('Demo'), 'Demo — ZERON AI Video Studio');
      expect(desktopWindowTitle('Demo'), contains('Demo'));
    });

    test('bundled ffmpeg lookup: ffmpeg folder first, then exe folder, then fallback', () {
      // Paths are built with p.join so separators match the host OS.
      final exe = p.join('/Apps', 'Zeron', 'zeron_ai_video_studio.exe');
      final ffmpegCandidate = p.join(p.dirname(exe), 'ffmpeg', 'ffmpeg.exe');
      final ffprobeCandidate = p.join(p.dirname(exe), 'ffprobe.exe');
      String? found;
      expect(
        resolveDesktopTool('ffmpeg', executablePath: exe, fallback: 'ffmpeg', exists: (path) {
          found = path;
          return path == ffmpegCandidate;
        }),
        ffmpegCandidate,
      );
      expect(found, ffmpegCandidate);
      expect(
        resolveDesktopTool('ffprobe', executablePath: exe, fallback: 'ffprobe', exists: (path) => path == ffprobeCandidate),
        ffprobeCandidate,
      );
      expect(
        resolveDesktopTool('ffmpeg', executablePath: exe, fallback: 'ffmpeg', exists: (_) => false),
        'ffmpeg',
      );
      // Non-Windows hosts look for plain names, not .exe.
      final unixExe = p.join('/opt', 'zeron', 'zeron');
      final unixCandidate = p.join(p.dirname(unixExe), 'ffmpeg');
      expect(
        resolveDesktopTool('ffmpeg', executablePath: unixExe, fallback: 'ffmpeg', windows: false, exists: (path) => path == unixCandidate),
        unixCandidate,
      );
    });

    test('shortcut map covers undo, redo, split, delete, play, zoom', () {
      expect(editorShortcutFor(LogicalKeyboardKey.keyZ, control: true), EditorShortcutAction.undo);
      expect(editorShortcutFor(LogicalKeyboardKey.keyZ, control: true, shift: true), EditorShortcutAction.redo);
      expect(editorShortcutFor(LogicalKeyboardKey.keyY, control: true), EditorShortcutAction.redo);
      expect(editorShortcutFor(LogicalKeyboardKey.keyK, control: true), EditorShortcutAction.split);
      expect(editorShortcutFor(LogicalKeyboardKey.keyK, control: true, shift: true), EditorShortcutAction.splitAll);
      expect(editorShortcutFor(LogicalKeyboardKey.keyD, control: true), EditorShortcutAction.duplicate);
      expect(editorShortcutFor(LogicalKeyboardKey.delete), EditorShortcutAction.deleteRipple);
      expect(editorShortcutFor(LogicalKeyboardKey.delete, shift: true), EditorShortcutAction.deleteLift);
      expect(editorShortcutFor(LogicalKeyboardKey.space), EditorShortcutAction.togglePlay);
      expect(editorShortcutFor(LogicalKeyboardKey.equal, control: true), EditorShortcutAction.zoomIn);
      expect(editorShortcutFor(LogicalKeyboardKey.minus, control: true), EditorShortcutAction.zoomOut);
      expect(editorShortcutFor(LogicalKeyboardKey.digit0, control: true), EditorShortcutAction.zoomReset);
      expect(editorShortcutFor(LogicalKeyboardKey.keyE, control: true), EditorShortcutAction.export);
      expect(editorShortcutFor(LogicalKeyboardKey.f11), EditorShortcutAction.fullscreen);
      expect(editorShortcutFor(LogicalKeyboardKey.keyQ, alt: true), isNull);

      final activators = editorShortcutActivators();
      expect(activators.values.toSet(), EditorShortcutAction.values.toSet());
      expect(editorShortcutLabel(EditorShortcutAction.undo), 'Ctrl+Z');
      expect(editorShortcutLabel(EditorShortcutAction.redo), 'Ctrl+Shift+Z');
      expect(editorShortcutLabel(EditorShortcutAction.split), 'Ctrl+K');
    });

    test('dropped file paths map to a media type by extension', () {
      expect(mediaTypeForPath(r'C:\Users\me\clip.MP4', MediaFileTypes.allowedExtensions), MediaType.video);
      expect(mediaTypeForPath('/home/me/song.m4a', MediaFileTypes.allowedExtensions), MediaType.audio);
      expect(mediaTypeForPath('/home/me/photo.png', MediaFileTypes.allowedExtensions), MediaType.image);
      expect(mediaTypeForPath('/home/me/notes.txt', MediaFileTypes.allowedExtensions), isNull);
      expect(mediaTypeForPath('/home/me/noext', MediaFileTypes.allowedExtensions), isNull);
    });
  });

  group('DesktopMenuBar', () {
    testWidgets('File menu exports, Edit menu respects undo state', (tester) async {
      var exports = 0;
      var undos = 0;
      final actions = DesktopMenuActions(
        onImport: () {},
        onExport: () => exports++,
        onUndo: () => undos++,
        onRedo: () {},
        canUndo: false,
        canRedo: false,
        onSplit: () {},
        onSplitAll: () {},
        onDuplicate: () {},
        onDelete: () {},
        onLiftDelete: () {},
        onLiftDeleteEnabled: false,
        hasSelection: false,
        hasClips: true,
        onTogglePlay: () {},
        onZoomIn: () {},
        onZoomOut: () {},
        onZoomReset: () {},
        onFullscreen: () {},
        onTools: () {},
        canTools: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: DesktopMenuBar(actions: actions)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('desktopMenu-file')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktopMenu-edit')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktopMenu-view')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('desktopMenu-file')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktopMenu-export')));
      await tester.pumpAndSettle();
      expect(exports, 1);

      await tester.tap(find.byKey(const ValueKey('desktopMenu-edit')));
      await tester.pumpAndSettle();
      final undo = tester.widget<MenuItemButton>(find.byKey(const ValueKey('desktopMenu-undo')));
      expect(undo.onPressed, isNull, reason: 'Undo must be disabled when nothing can be undone');
      await tester.tap(find.byKey(const ValueKey('desktopMenu-undo')), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(undos, 0);
    });
  });

  group('Desktop editor shell', () {
    tearDown(() => desktopUiOverride = false);

    testWidgets('menu bar, resizable panels, context menu and zoom shortcuts', (tester) async {
      desktopUiOverride = true;
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final harness = (await tester.runAsync(() => buildEditorHarness()))!;
      addTearDown(harness.dispose);
      final project = (await tester.runAsync(() => _seed(harness)))!;

      await tester.pumpWidget(
        ZeronAppScope(dependencies: harness.dependencies, initialLocation: AppRoutes.editorWorkspaceFor(project.id)),
      );
      await _settle(tester);
      await tester.pump();

      // Menu bar and resizable split.
      expect(find.byKey(const ValueKey('desktopMenu-file')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktopMenu-edit')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktopMenu-view')), findsOneWidget);
      final resizer = find.byKey(const ValueKey('editorPanelResizer'));
      expect(resizer, findsOneWidget);
      final before = tester.getCenter(resizer).dx;
      await tester.drag(resizer, const Offset(80, 0));
      await tester.pump();
      final after = tester.getCenter(resizer).dx;
      expect(after, greaterThan(before + 40));
      expect(find.byKey(const ValueKey('editorTimelineCanvas')), findsOneWidget);

      // Right-click on the timeline opens the context menu.
      final timeline = find.byKey(const ValueKey('editorTimelineContextTarget'));
      expect(timeline, findsOneWidget);
      await tester.tapAt(tester.getCenter(timeline), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('timelineContext-split')), findsOneWidget);
      expect(find.byKey(const ValueKey('timelineContext-delete')), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('timelineContext-split')), findsNothing);

      // Keyboard zoom shortcuts change the timeline scale.
      final zoomBefore = _painter(tester).pixelsPerMs;
      await _pressWithCtrl(tester, LogicalKeyboardKey.equal);
      final zoomedIn = _painter(tester).pixelsPerMs;
      expect(zoomedIn, greaterThan(zoomBefore));
      await _pressWithCtrl(tester, LogicalKeyboardKey.minus);
      await _pressWithCtrl(tester, LogicalKeyboardKey.minus);
      expect(_painter(tester).pixelsPerMs, lessThan(zoomBefore));
      await _pressWithCtrl(tester, LogicalKeyboardKey.digit0);
      expect(_painter(tester).pixelsPerMs, closeTo(zoomBefore, 0.0001));

      // View menu in the menu bar opens with hover/click state.
      await tester.tap(find.byKey(const ValueKey('desktopMenu-view')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktopMenu-zoomIn')), findsOneWidget);
    });
  });

  group('ExportJobManager output path', () {
    late Directory tempDir;
    late StorageManager storage;
    late JsonProjectRepository repository;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_desktop_export_');
      storage = StorageManager.inAppDocuments(Directory('${tempDir.path}/docs'));
      await storage.ensureRoot();
      repository = JsonProjectRepository(storage: storage);
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('startExport writes to the path chosen in the native save dialog', () async {
      final runner = _FakeExportRunner();
      final manager = ExportJobManager(runner: runner, storage: storage, repository: repository);
      addTearDown(manager.dispose);
      await manager.load();
      final project = await repository.save(_exportProject());
      final settings = ExportSettings(
        container: ExportContainer.mp4,
        videoCodec: VideoCodec.h264,
        audioCodec: AudioCodec.aac,
        width: 640,
        height: 360,
        fps: 24,
        quality: ExportQuality.draft,
      );
      final chosen = p.join(tempDir.path, 'my exports', 'final cut.mp4');
      final record = await manager.startExport(project: project, settings: settings, outputPath: chosen);
      expect(record.outputPath, chosen);
      // FFmpeg writes a `.part` file next to the chosen path, then renames it.
      expect(runner.calls.single.last, '$chosen.part');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(record.status, ExportJobStatus.completed);
      expect(File(chosen).existsSync(), isTrue);
      expect(File('$chosen.part').existsSync(), isFalse);
      await manager.flush();
    });
  });
}
