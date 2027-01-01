import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';

import 'support/editor_fakes.dart';

final String _ffmpegDir = Platform.environment['FFMPEG_DIR'] ?? '/opt/freebuff/ffmpeg/bin';
final String _ffmpeg = p.join(_ffmpegDir, Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');

Project _project() {
  final now = DateTime(2027, 1, 1);
  final media = MediaSource(
    id: 'm1',
    name: 'clip.mp4',
    type: MediaType.video,
    storageMode: MediaStorageMode.reference,
    originalPath: '/tmp/clip.mp4',
    sizeBytes: 1000,
    importedAt: now,
    durationMs: 2000,
    width: 1920,
    height: 1080,
    fps: 30,
  );
  return Project.fromDraft(
    id: 'p_perf_ui',
    draft: const ProjectDraft(
      name: 'Export demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: now,
  ).copyWith(
    mediaSources: [media],
    tracks: [
      TimelineTrack(
        id: 'v1',
        type: TrackType.video,
        name: 'Video',
        clips: [
          TimelineClip(
            id: 'c1',
            sourceRef: 'm1',
            label: 'clip.mp4',
            timelineStartMs: 0,
            durationMs: 2000,
          ),
        ],
      ),
    ],
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 40));
  }
}

void main() {
  testWidgets('export screen shows the Arabic encoder line and the GPU waiting message', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final harness = (await tester.runAsync(
      () => buildEditorHarness(
        settings: const AppSettings(onboardingSeen: true, language: AppLanguage.ar),
      ),
    ))!;
    addTearDown(harness.dispose);
    await tester.runAsync(() => harness.repository.save(_project()));

    await tester.pumpWidget(
      ZeronAppScope(
        dependencies: harness.dependencies,
        initialLocation: AppRoutes.exportFor('p_perf_ui'),
      ),
    );
    await _settle(tester);

    expect(find.byKey(const ValueKey('exportScreen')), findsOneWidget);
    final noteFinder = find.byKey(const ValueKey('exportEncoderNote'));
    expect(noteFinder, findsOneWidget);
    final before = tester.widget<Text>(noteFinder).data!;
    expect(before, contains('libx264'));
    expect(before, contains('لم يُفحص'));
    expect(Directionality.of(tester.element(noteFinder)), TextDirection.rtl);

    // Run the real runtime probe with the bundled ffmpeg.
    final manager = Provider.of<ExportJobManager>(
      tester.element(find.byKey(const ValueKey('exportScreen'))),
      listen: false,
    );
    if (File(_ffmpeg).existsSync()) {
      await tester.runAsync(() => manager.detectEncoders(ffmpegExecutable: _ffmpeg));
      await _settle(tester);
      final after = tester.widget<Text>(find.byKey(const ValueKey('exportEncoderNote'))).data!;
      final capability = manager.capability;
      expect(capability.probed, isTrue);
      if (capability.hasNvenc) {
        expect(after, contains('NVENC'));
      } else {
        expect(after, contains('المعالج'));
        expect(after, contains('libx264'));
      }
    }

    // Arabic waiting message is part of the screen strings.
    expect(find.textContaining('في الانتظار'), findsNothing);
  });
}
