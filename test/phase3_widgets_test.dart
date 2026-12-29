import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/impl/proxy_service.dart';
import 'package:zeron_ai_video_studio/features/editor/application/editor_workspace_controller.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/sheets/clip_tools_sheet.dart';
import 'package:zeron_ai_video_studio/features/export/presentation/export_screen.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

import 'support/editor_fakes.dart';

Project _project(String id) {
  final base = Project.fromDraft(
    id: id,
    draft: const ProjectDraft(
      name: 'Export demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(
    mediaSources: [
      for (final id in const ['m1', 'm2'])
        MediaSource(
          id: id,
          name: '$id.mp4',
          type: MediaType.video,
          storageMode: MediaStorageMode.copy,
          relativePath: 'media/$id.mp4',
          sizeBytes: 8,
          importedAt: DateTime(2026, 1, 1),
          durationMs: 8000,
          width: 1280,
          height: 720,
          fps: 30,
          hasAudio: true,
        ),
    ],
    tracks: const [
      TimelineTrack(
        id: 't_video',
        type: TrackType.video,
        name: 'Video',
        clips: [
          TimelineClip(id: 'c1', sourceRef: 'm1', timelineStartMs: 0, durationMs: 2000),
          TimelineClip(id: 'c2', sourceRef: 'm2', timelineStartMs: 2000, durationMs: 2000),
        ],
      ),
    ],
  );
}

/// Fake FFmpeg bridge for the export screen: records the arguments, creates
/// the output file when the job starts, and lets the test drive progress and
/// completion by hand.
class _FakeRunner implements FfmpegRunner {
  final List<List<String>> calls = [];
  Completer<FfmpegResult>? pending;
  void Function(FfmpegProgress)? onProgress;

  @override
  Future<FfmpegResult> probe(List<String> args) async => const FfmpegResult(
    exitCode: 0,
    output: '{"format":{"duration":"4.0","size":"2048"},"streams":[{"codec_type":"video","codec_name":"h264","width":640,"height":360}]}',
  );

  @override
  FfmpegJob start(List<String> args, {void Function(FfmpegProgress progress)? onProgress, void Function(String line)? onLog}) {
    calls.add(args);
    final completer = Completer<FfmpegResult>();
    pending = completer;
    this.onProgress = onProgress;
    final output = File(args.last);
    output.parent.createSync(recursive: true);
    output.writeAsBytesSync(List<int>.filled(2048, 7));
    return FfmpegJob(
      result: completer.future,
      onCancel: () {
        if (!completer.isCompleted) completer.complete(const FfmpegResult(exitCode: 255, cancelled: true));
      },
    );
  }

  void complete() {
    if (pending != null && !pending!.isCompleted) pending!.complete(const FfmpegResult(exitCode: 0));
  }
}


Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  if (finder.evaluate().isNotEmpty) {
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pump();
  }
  await tester.tap(finder, warnIfMissed: false);
  await tester.pump();
}

Future<void> _big(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1000, 2600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 30));
  }
}

Widget _localizedApp(Widget home, {required List<InheritedProvider<dynamic>> providers, Locale locale = const Locale('en')}) {
  final app = MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: ThemeData.dark(),
    home: home,
  );
  if (providers.isEmpty) return app;
  return MultiProvider(providers: providers, child: app);
}

void main() {
  group('Export screen', () {
    late EditorHarness harness;
    late Project project;
    late _FakeRunner runner;
    late ExportJobManager manager;

    setUp(() async {
      harness = await buildEditorHarness();
      project = await harness.repository.save(_project('p_export'));
      runner = _FakeRunner();
      manager = ExportJobManager(runner: runner, storage: harness.storage, repository: harness.repository);
      await manager.load();
    });

    tearDown(() async {
      manager.dispose();
      await harness.dispose();
    });

    testWidgets('settings change the estimate and the request', (tester) async {
      await _big(tester);
      await tester.pumpWidget(
        _localizedApp(
          ExportScreen(projectId: project.id),
          providers: [
            Provider<ProjectRepository>.value(value: harness.repository),
            ChangeNotifierProvider<ExportJobManager>.value(value: manager),
          ],
        ),
      );
      await _settle(tester);

      expect(find.byKey(const ValueKey('exportScreen')), findsOneWidget);
      expect(find.byKey(const ValueKey('exportEstimateValue')), findsOneWidget);
      expect(find.byKey(const ValueKey('exportStartButton')), findsOneWidget);
      final before = tester.widget<Text>(find.byKey(const ValueKey('exportEstimateValue'))).data;

      await tester.tap(find.byKey(const ValueKey('exportResolution-480')));
      await tester.pump();
      final after = tester.widget<Text>(find.byKey(const ValueKey('exportEstimateValue'))).data;
      expect(after, isNot(before));

      await tester.tap(find.byKey(const ValueKey('exportFps-60')));
      await tester.pump();
      expect(find.byKey(const ValueKey('exportFps-60')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('exportFormat-vp9')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('exportQuality-draft')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('exportBitrateManual')));
      await tester.pump();
      expect(find.byKey(const ValueKey('exportBitrateSlider')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exportIncludeAudio')));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('exportStartButton')));
      await _settle(tester);

      expect(runner.calls.length, 1);
      final args = runner.calls.single;
      expect(args.join(' '), contains('854x480'));
      expect(args.join(' '), contains('fps=60'));
      expect(args.join(' '), contains('libvpx-vp9'));
      expect(args.join(' '), contains('-an'));
    });

    testWidgets('start shows real progress, cancel reports cancelled, finished job shows file and survives reload', (tester) async {
      await _big(tester);
      await tester.pumpWidget(
        _localizedApp(
          ExportScreen(projectId: project.id),
          providers: [
            Provider<ProjectRepository>.value(value: harness.repository),
            ChangeNotifierProvider<ExportJobManager>.value(value: manager),
          ],
        ),
      );
      await _settle(tester);

      await tester.tap(find.byKey(const ValueKey('exportStartButton')));
      await _settle(tester);
      final job = manager.jobsForProject(project.id).single;
      expect(find.byKey(ValueKey('exportJob-${job.id}')), findsOneWidget);
      expect(job.status, ExportJobStatus.running);
      expect(manager.hasActiveJob, isTrue);

      // Real progress comes from FFmpeg timestamps, not a timer.
      runner.onProgress?.call(const FfmpegProgress(2000));
      await tester.pump(const Duration(milliseconds: 50));
      final detail = tester.widget<Text>(find.byKey(ValueKey('exportJobDetail-${job.id}'))).data!;
      expect(detail, contains('50%'));
      expect(detail, contains('frame ${(job.totalFrames * 0.5).floor()}'));
      expect(find.byKey(ValueKey('exportJobEta-${job.id}')), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('exportCancel-${job.id}')));
      await _settle(tester);
      expect(job.status, ExportJobStatus.cancelled);
      expect(find.byKey(ValueKey('exportJobStatus-${job.id}')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(ValueKey('exportJobStatus-${job.id}'))).data, 'Cancelled');

      // Start again and finish it.
      await tester.tap(find.byKey(const ValueKey('exportStartButton')));
      await _settle(tester);
      final second = manager.jobsForProject(project.id).firstWhere((j) => j.isActive);
      runner.complete();
      await _settle(tester);
      expect(second.status, ExportJobStatus.completed);
      expect(tester.widget<Text>(find.byKey(ValueKey('exportJobStatus-${second.id}'))).data, 'Done');
      expect(find.byKey(ValueKey('exportJobPath-${second.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('exportJobSize-${second.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('exportPlay-${second.id}')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('exportShare-${second.id}')));
      await tester.pump();
      expect(find.byType(SnackBar), findsOneWidget);

      // A fresh manager (new app session) restores the finished job from disk.
      await tester.runAsync(() async {
        await manager.flush();
        final fresh = ExportJobManager(runner: _FakeRunner(), storage: harness.storage, repository: harness.repository);
        await fresh.load();
        final restored = fresh.jobById(second.id);
        expect(restored, isNotNull);
        expect(restored!.status, ExportJobStatus.completed);
        expect(restored.outputPath, second.outputPath);
        fresh.dispose();
      });
    });

    testWidgets('Arabic layout is right to left', (tester) async {
      await _big(tester);
      await tester.pumpWidget(
        _localizedApp(
          ExportScreen(projectId: project.id),
          providers: [
            Provider<ProjectRepository>.value(value: harness.repository),
            ChangeNotifierProvider<ExportJobManager>.value(value: manager),
          ],
          locale: const Locale('ar'),
        ),
      );
      await _settle(tester);
      expect(Directionality.of(tester.element(find.byKey(const ValueKey('exportStartButton')))), TextDirection.rtl);
    });
  });

  group('Clip tools sheet', () {
    late EditorHarness harness;
    late Project project;
    late EditorWorkspaceController controller;

    Future<void> pumpSheet(WidgetTester tester) async {
      await _big(tester);
      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: ClipToolsSheet(
              controller: controller,
              clipId: 'c1',
              onRun: (action) {
                try {
                  action();
                } catch (_) {}
              },
            ),
          ),
          providers: const [],
        ),
      );
      await tester.pump();
    }

    setUp(() async {
      harness = await buildEditorHarness();
      project = await harness.repository.save(_project('p_tools'));
      controller = EditorWorkspaceController(
        projectId: project.id,
        repository: harness.repository,
        storage: harness.storage,
        processing: harness.processing,
        previewCache: harness.previewCache,
        waveformCache: harness.waveformCache,
        proxyService: ProxyService(processing: harness.processing, proxyPathFor: (projectId, mediaId) => '$projectId/$mediaId.mp4'),
      );
    });

    tearDown(() async {
      controller.dispose();
      await harness.dispose();
    });

    TimelineClip clip() => findClip(controller.project!, 'c1')!.clip;
    TimelineTrack track() => controller.project!.tracks.first;

    testWidgets('transform, colour, trim, pitch, transition and keyframes apply and undo restores them', (tester) async {
      await tester.runAsync(() => controller.load());
      await pumpSheet(tester);

      // Flip horizontally.
      await _tap(tester, 'toolsFlipH');
      expect(clip().transform.scaleX, -1);
      await tester.runAsync(() async { controller.undo(); });
      await tester.pump();
      expect(clip().transform.scaleX, 1);

      // Crop preset 1:1 on a 16:9 project crops left and right.
      await _tap(tester, 'toolsCrop-1:1');
      expect(clip().transform.crop.left, greaterThan(0));
      expect(clip().transform.crop.right, greaterThan(0));

      // Colour preset.
      await _tap(tester, 'toolsColorPreset-mono');
      expect(clip().color, isNotNull);
      expect(clip().color!.saturation, -1);
      await tester.runAsync(() async { controller.undo(); });
      await tester.pump();
      expect(clip().color, isNull);

      // Pitch mode.
      await _tap(tester, 'toolsPitchChange');
      expect(clipPitchMode(clip()), pitchModeChange);
      await tester.runAsync(() async { controller.undo(); });
      await tester.pump();
      expect(clipPitchMode(clip()), pitchModePreserve);

      // Precise trim: set the out point to 1000 ms (was 2000).
      await Scrollable.ensureVisible(tester.element(find.byKey(const ValueKey('toolsTrimOut'))), alignment: 0.5);
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('toolsTrimOut')), '1000');
      await _tap(tester, 'toolsTrimApply');
      expect(clip().durationMs, 1000);
      expect(clip().startInSourceMs, 0);
      await tester.runAsync(() async { controller.undo(); });
      await tester.pump();
      expect(clip().durationMs, 2000);

      // Transition to the next adjacent clip.
      await _tap(tester, 'toolsTransition-crossDissolve');
      expect(track().transitions.length, 1);
      expect(track().transitions.single.fromClipId, 'c1');
      expect(track().transitions.single.durationMs, greaterThanOrEqualTo(100));
      await tester.runAsync(() async { controller.undo(); });
      await tester.pump();
      expect(track().transitions, isEmpty);

      // Keyframes: add at playhead, change interpolation, remove.
      await _tap(tester, 'toolsKeyframeAdd');
      expect(clip().keyframes.length, 1);
      final keyId = clip().keyframes.single.id;
      await _tap(tester, 'toolsKeyframeInterp-$keyId');
      expect(clip().keyframes.single.interpolation, KeyframeInterpolation.easeInOut);
      await _tap(tester, 'toolsKeyframeRemove-$keyId');
      expect(clip().keyframes, isEmpty);
      await tester.runAsync(() async { controller.undo(); });
      await tester.pump();
      expect(clip().keyframes.length, 1);

      // Everything was saved through the repository.
      await tester.runAsync(() async { await controller.flushEdits(); });
      final saved = await tester.runAsync(() => harness.repository.load(project.id));
      final savedClip = findClip(saved!, 'c1')!.clip;
      // The flip was undone above, so it is saved as the identity scale.
      expect(savedClip.transform.scaleX, 1);
      expect(savedClip.transform.crop.left, greaterThan(0));
      expect(saved.keyframesOrEmpty(savedClip), 1);
    });
  });
}

extension on Project {
  int keyframesOrEmpty(TimelineClip c) => c.keyframes.length;
}
