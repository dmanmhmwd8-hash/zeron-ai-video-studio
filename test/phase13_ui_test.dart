import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';
import 'package:zeron_ai_video_studio/features/style/data/style_profile_store.dart';
import 'package:zeron_ai_video_studio/features/style/domain/style_profile.dart';

import 'support/editor_fakes.dart';

Project _project(String id, {bool withMedia = false}) {
  final base = Project.fromDraft(
    id: id,
    draft: const ProjectDraft(
      name: 'Style demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: DateTime(2026, 1, 1),
  );
  if (!withMedia) return base.copyWith(mediaSources: const [], tracks: const []);
  MediaSource video(String mid, int dur) => MediaSource(
    id: mid,
    name: '$mid.mp4',
    type: MediaType.video,
    storageMode: MediaStorageMode.reference,
    originalPath: '/tmp/$mid.mp4',
    sizeBytes: 1000,
    importedAt: DateTime(2026, 1, 1),
    durationMs: dur,
    width: 320,
    height: 180,
    fps: 10,
  );
  return base.copyWith(
    mediaSources: [video('ui_v1', 9000), video('ui_v2', 7000)],
    tracks: const [],
  );
}

StyleProfile _profile() => StyleProfile(
  version: StyleProfile.currentVersion,
  name: 'أسلوبي',
  createdAt: DateTime.utc(2026, 1, 1),
  projectCount: 3,
  projectNames: const ['أول', 'ثاني', 'ثالث'],
  cuts: const StyleCuts(
    shotCount: 6,
    minMs: 1500,
    meanMs: 4250,
    maxMs: 8000,
    cutRatePerMin: 7.4482,
    histogram: [1, 1, 3, 1],
  ),
  transitions: const StyleTransitions(
    total: 3,
    counts: {'crossDissolve': 2, 'fadeToBlack': 1},
    meanDurationMs: 400,
    dominantType: 'crossDissolve',
  ),
  trims: const StyleTrims(samples: 6, meanHeadPadMs: 183.3, meanTailPadMs: 3733.3),
  subtitles: const StyleSubtitles(
    samples: 2,
    meanFontSize: 30,
    position: 'bottom',
    maxLines: 2,
    karaoke: true,
    karaokeFraction: 1,
    meanCueDurationMs: 1500,
    meanCharsPerLine: 9.5,
  ),
  color: const StyleColor(
    gradedClips: 1,
    lutClips: 1,
    luts: ['warm.cube'],
    meanExposure: 0.33,
    meanContrast: 0.2,
    meanSaturation: 0,
    meanTemperature: 0,
    meanTint: 0,
  ),
  speed: const StyleSpeed(changedClips: 1, meanSpeed: 1.08),
  reframe: const StyleReframe(reframedClips: 1, meanScale: 1.2),
  audio: const StyleAudio(
    projectSamples: 3,
    normalizeFraction: 0.6667,
    meanTargetLufs: -15,
    duckingFraction: 0.6667,
    meanDuckingDb: -12,
    audioClips: 2,
    meanAudioClipVolume: 0.6,
  ),
  titles: const StyleTitles(titleCount: 1, meanFirstTitleStartMs: 500, meanTitleDurationMs: 3000),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<EditorHarness> _openStyle(WidgetTester tester, String projectId, {bool withMedia = false}) async {
  final harness = (await tester.runAsync(
    () => buildEditorHarness(
      settings: const AppSettings(onboardingSeen: true, language: AppLanguage.ar),
    ),
  ))!;
  addTearDown(harness.dispose);
  await tester.runAsync(() => harness.repository.save(_project(projectId, withMedia: withMedia)));
  await tester.pumpWidget(
    ZeronAppScope(
      dependencies: harness.dependencies,
      initialLocation: AppRoutes.editorWorkspaceFor(projectId),
    ),
  );
  await _settle(tester);
  return harness;
}

void main() {
  testWidgets('editor style button opens the Arabic RTL style screen, learns and deletes', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final harness = await _openStyle(tester, 'p_style_ui_1');

    final button = find.byKey(const ValueKey('editorOpenStyle'));
    expect(button, findsOneWidget);
    expect(tester.widget<IconButton>(button).tooltip, 'أسلوب المونتاج');
    await tester.tap(button);
    await _settle(tester);

    // Never learned state.
    expect(find.text('أسلوب المونتاج المحلي'), findsOneWidget);
    expect(find.byKey(const ValueKey('styleEmptyState')), findsOneWidget);
    expect(find.text('لم يتم تعلم أسلوبك بعد.'), findsOneWidget);
    expect(find.byKey(const ValueKey('styleLearnButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('styleDeleteButton')), findsNothing);
    expect(
      Directionality.of(tester.element(find.byKey(const ValueKey('styleLearnButton')))),
      TextDirection.rtl,
    );

    // Learn from the saved project (one project, no shots yet): profile is saved on disk.
    await tester.tap(find.byKey(const ValueKey('styleLearnButton')));
    await _settle(tester);
    expect(harness.dependencies.storage.styleProfileFile.existsSync(), isTrue);
    expect(find.byKey(const ValueKey('styleProfileMeta')), findsOneWidget);
    expect(find.textContaining('عدد المشاريع: 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('stylePreviewLine_0')), findsOneWidget);

    // Delete asks for confirmation; cancel keeps the profile.
    await tester.tap(find.byKey(const ValueKey('styleDeleteButton')));
    await _settle(tester);
    expect(find.text('حذف ملف الأسلوب؟'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('styleCancelDelete')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('styleProfileMeta')), findsOneWidget);
    expect(harness.dependencies.storage.styleProfileFile.existsSync(), isTrue);

    // Confirm deletion: file gone, settings key gone, never-learned state back.
    await tester.tap(find.byKey(const ValueKey('styleDeleteButton')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('styleConfirmDelete')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('styleEmptyState')), findsOneWidget);
    expect(find.text('لم يتم تعلم أسلوبك بعد.'), findsOneWidget);
    expect(find.byKey(const ValueKey('styleProfileMeta')), findsNothing);
    expect(harness.dependencies.storage.styleProfileFile.existsSync(), isFalse);
    expect(harness.dependencies.settingsController.settings.styleProfileId, isNull);
  });

  testWidgets('learned profile shows real numbers, builds an approvable plan and applies it', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 3200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final harness = await _openStyle(tester, 'p_style_ui_2', withMedia: true);
    final store = StyleProfileStore(harness.dependencies.storage);
    final profile = _profile();
    await tester.runAsync(() async {
      await store.save(profile);
      await harness.dependencies.settingsController.setStyleProfile(profile.id);
    });

    await tester.tap(find.byKey(const ValueKey('editorOpenStyle')));
    await _settle(tester);

    // Learned values are shown in Arabic with the real numbers.
    final meta = tester.widget<Text>(find.byKey(const ValueKey('styleProfileMeta'))).data!;
    expect(meta, contains('أسلوبي'));
    expect(meta, contains('الإصدار: 1'));
    expect(meta, contains('عدد المشاريع: 3'));
    expect(meta, contains('عدد اللقطات: 6'));
    expect(find.textContaining('معدل القطع: 7.45'), findsOneWidget);
    expect(find.textContaining('طول اللقطة: الأدنى 1500'), findsOneWidget);
    expect(find.textContaining('-15.0 LUFS'), findsOneWidget);
    expect(find.byKey(const ValueKey('styleDeleteButton')), findsOneWidget);

    // Build the plan: cuts, transitions, subtitles, audio.
    await tester.tap(find.byKey(const ValueKey('stylePlanButton')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('stylePlanTitle')), findsOneWidget);
    for (final id in ['cuts', 'transitions', 'subtitles', 'audio']) {
      expect(find.byKey(ValueKey('styleItem_$id')), findsOneWidget, reason: id);
    }
    // Skip the subtitles item.
    await tester.tap(find.byKey(const ValueKey('styleItem_subtitles')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('styleApplyButton')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('styleMessage')), findsOneWidget);
    expect(find.textContaining('تم تطبيق البنود المقبولة'), findsOneWidget);

    final saved = await tester.runAsync(() => harness.repository.load('p_style_ui_2'));
    expect(saved!.extensions.audio.normalize, isTrue);
    expect(saved.extensions.audio.targetLufs, -15);
    expect(saved.extensions.subtitleStyles.isEmpty, isTrue, reason: 'subtitle item was skipped');
    expect(saved.tracks.any((t) => t.id == 'track_style'), isTrue);
    expect(store.exists, isTrue);
  });
}
