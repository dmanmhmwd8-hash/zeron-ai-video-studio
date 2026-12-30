import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/default_subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/translation_engine.dart';

import 'support/editor_fakes.dart';

class _FakeSpeechEngine implements SpeechToTextEngine {
  @override
  String get engineName => 'Fake speech';

  @override
  Future<SpeechEngineStatus> status() async => const SpeechEngineStatus(
        state: SpeechEngineState.missingBinary,
        binaryPath: '/fake/whisper-cli.exe',
        modelPath: '/fake/ggml-tiny.bin',
        message: 'missing',
      );

  @override
  Future<SpeechTranscript> transcribe({required String audioPath, String? languageCode, void Function(double progress)? onProgress}) async {
    return const SpeechTranscript(text: '', words: [], language: 'en');
  }
}

AppDependencies _deps(EditorHarness harness) {
  final d = harness.dependencies;
  return AppDependencies(
    storage: d.storage,
    repository: d.repository,
    importEngine: d.importEngine,
    mediaPicker: d.mediaPicker,
    permissionGate: d.permissionGate,
    settingsController: d.settingsController,
    projectListController: d.projectListController,
    mediaProcessing: d.mediaProcessing,
    previewCache: d.previewCache,
    waveformCache: d.waveformCache,
    playerFactory: d.playerFactory,
    exportJobManager: d.exportJobManager,
    subtitleEngine: DefaultSubtitleEngine(),
    speechEngine: _FakeSpeechEngine(),
    translationEngine: LocalTranslationEngine(modelPath: '/missing/translation.bin', runnerPath: ''),
    transcriptionService: null,
  );
}

Future<void> _settle(WidgetTester tester) async {
  var cleanRounds = 0;
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      cleanRounds++;
      if (cleanRounds >= 8) return;
    } else {
      cleanRounds = 0;
    }
  }
  fail('The subtitle screen did not become idle.');
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 250, scrollable: find.byType(Scrollable).first);
  await tester.pump();
}

Project _projectWithCue() {
  final base = Project.fromDraft(
    id: 'p_phase8_ui',
    draft: const ProjectDraft(
      name: 'Phase 8 UI demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 25,
      resolutionPreset: ResolutionPreset.p720,
    ),
    now: DateTime(2026, 1, 1),
  );
  return writeSubtitleCues(base, const [
    SubtitleCue(id: 'sub_1', startMs: 0, endMs: 2000, text: 'um hello um world', words: [
      SubtitleWord(text: 'um', startMs: 0, endMs: 300),
      SubtitleWord(text: 'hello', startMs: 400, endMs: 900),
      SubtitleWord(text: 'um', startMs: 1000, endMs: 1300),
      SubtitleWord(text: 'world', startMs: 1400, endMs: 2000),
    ]),
  ]);
}

void main() {
  testWidgets('markers card analyzes speech and shows filler markers', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await harness.repository.save(_projectWithCue());
    });
    final deps = _deps(harness);
    await tester.binding.setSurfaceSize(const Size(1000, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ZeronAppScope(dependencies: deps, initialLocation: AppRoutes.subtitlesFor(project.id)));
    await _settle(tester);

    final analyzeBtn = find.byKey(const ValueKey('subtitleAnalyzeSpeech'));
    await _scrollTo(tester, analyzeBtn);
    await tester.tap(analyzeBtn);
    await tester.pump();

    expect(find.byType(CheckboxListTile), findsWidgets);
  });

  testWidgets('transcript view renders cue text and tap opens actions', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await harness.repository.save(_projectWithCue());
    });
    final deps = _deps(harness);
    await tester.binding.setSurfaceSize(const Size(1000, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ZeronAppScope(dependencies: deps, initialLocation: AppRoutes.subtitlesFor(project.id)));
    await _settle(tester);

    // Transcript card should render because cues exist.
    expect(find.byKey(const ValueKey('subtitleTranscriptCard')), findsOneWidget);

    // Tap the first cue text in the transcript view.
    final transcriptCard = find.byKey(const ValueKey('subtitleTranscriptCard'));
    await _scrollTo(tester, transcriptCard);
    await tester.pump();
    final transcriptText = find.descendant(of: transcriptCard, matching: find.text('um hello um world'));
    await tester.tap(transcriptText.first);
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const ValueKey('transcriptCut')), findsOneWidget);
    expect(find.byKey(const ValueKey('transcriptMute')), findsOneWidget);
    expect(find.byKey(const ValueKey('transcriptMove')), findsOneWidget);
  });
}
