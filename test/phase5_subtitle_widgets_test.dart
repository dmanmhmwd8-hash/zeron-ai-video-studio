import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/default_subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_transcription_service.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/translation_engine.dart';

import 'support/editor_fakes.dart';

class _FakeFfmpegRunner implements FfmpegRunner {
  final List<List<String>> calls = [];

  @override
  Future<FfmpegResult> probe(List<String> args) async => const FfmpegResult(exitCode: 0, output: '');

  @override
  FfmpegJob start(List<String> args, {void Function(FfmpegProgress progress)? onProgress, void Function(String line)? onLog}) {
    calls.add(args);
    final completer = Completer<FfmpegResult>();
    File(args.last)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(List<int>.filled(200, 0));
    scheduleMicrotask(() => completer.complete(const FfmpegResult(exitCode: 0)));
    return FfmpegJob(result: completer.future, onCancel: () {});
  }
}

class _FakeSpeechEngine implements SpeechToTextEngine {
  _FakeSpeechEngine({required this.words, this.ready = true});

  final List<SpeechWord> words;
  final bool ready;

  @override
  String get engineName => 'Fake speech';

  @override
  Future<SpeechEngineStatus> status() async => SpeechEngineStatus(
    state: ready ? SpeechEngineState.ready : SpeechEngineState.missingBinary,
    binaryPath: '/fake/whisper-cli.exe',
    modelPath: '/fake/ggml-tiny.bin',
    message: 'missing',
  );

  @override
  Future<SpeechTranscript> transcribe({required String audioPath, String? languageCode, void Function(double progress)? onProgress}) async {
    onProgress?.call(1);
    return SpeechTranscript(text: words.map((w) => w.text).join(' '), words: words, language: 'en');
  }
}

AppDependencies _withSubtitles(
  EditorHarness harness, {
  required SpeechToTextEngine speech,
  SubtitleTranscriptionService? transcription,
  SubtitleEngine? subtitles,
}) {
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
    subtitleEngine: subtitles ?? DefaultSubtitleEngine(),
    speechEngine: speech,
    translationEngine: LocalTranslationEngine(modelPath: '/missing/translation.bin', runnerPath: ''),
    transcriptionService: transcription,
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

/// Waits for the controller's autosave debounce and the real file write.
Future<void> _flushSave(WidgetTester tester) async {
  // Let the 700 ms autosave debounce fire, then alternate real waits and
  // pumps so the real file IO of the save chain can finish.
  await tester.pump(const Duration(milliseconds: 2000));
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 250, scrollable: find.byType(Scrollable).first);
  await tester.pump();
}

Finder _keyStartsWith(String prefix) {
  return find.byWidgetPredicate((widget) {
    final key = widget.key;
    return key is ValueKey<String> && key.value.startsWith(prefix);
  });
}

Project _projectWithTrack({List<TimelineTrack> tracks = const [], bool withMedia = false}) {
  final base = Project.fromDraft(
    id: 'p_sub_ui',
    draft: const ProjectDraft(
      name: 'Subtitle UI demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 25,
      resolutionPreset: ResolutionPreset.p720,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(
    mediaSources: [
      if (withMedia)
        MediaSource(
          id: 'm_video',
          name: 'clip.mp4',
          type: MediaType.video,
          storageMode: MediaStorageMode.copy,
          relativePath: 'media/clip.mp4',
          sizeBytes: 8,
          importedAt: DateTime(2026, 1, 1),
          durationMs: 2000,
          width: 1280,
          height: 720,
          fps: 25,
          hasAudio: true,
        ),
    ],
    tracks: tracks,
  );
}

const List<SubtitleWord> _words = [
  SubtitleWord(text: 'Hello', startMs: 0, endMs: 500),
  SubtitleWord(text: 'brave', startMs: 500, endMs: 1000),
  SubtitleWord(text: 'new', startMs: 1000, endMs: 1500),
  SubtitleWord(text: 'world', startMs: 1500, endMs: 2000),
];

Future<Project> _saveCueProject(EditorHarness harness) async {
  final base = _projectWithTrack();
  final withCues = writeSubtitleCues(base, const [
    SubtitleCue(id: 'sub_1', startMs: 0, endMs: 2000, text: 'Hello brave new world', words: _words),
  ]);
  return harness.repository.save(withCues);
}

Future<void> _pumpSubtitles(WidgetTester tester, AppDependencies dependencies, String projectId) async {
  await tester.binding.setSurfaceSize(const Size(1000, 1200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ZeronAppScope(dependencies: dependencies, initialLocation: AppRoutes.subtitlesFor(projectId)));
  await _settle(tester);
}

void main() {
  testWidgets('adds a cue, edits Arabic text with RTL direction and shows it in the preview', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await harness.repository.save(_projectWithTrack());
    });
    final deps = _withSubtitles(harness, speech: _FakeSpeechEngine(words: const [], ready: false));
    await _pumpSubtitles(tester, deps, project.id);

    expect(find.byKey(const ValueKey('subtitleScreen')), findsOneWidget);
    expect(find.byKey(const ValueKey('subtitleCueListEmpty')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('subtitleAddCue')));
    await tester.pump();

    final textField = _keyStartsWith('subtitleCueText-');
    expect(textField, findsOneWidget);
    await tester.enterText(textField, 'مرحبا بالعالم');
    await tester.pump();

    // The cue field and the preview run right-to-left for Arabic text.
    final editable = find.descendant(of: textField, matching: find.byType(EditableText));
    expect(Directionality.of(tester.element(editable)), TextDirection.rtl);
    await _scrollTo(tester, find.byKey(const ValueKey('subtitlePreviewOverlay')));
    final previewText = tester.widget<Text>(
      find.descendant(of: find.byKey(const ValueKey('subtitlePreviewOverlay')), matching: find.byType(Text)).first,
    );
    expect(previewText.data, 'مرحبا بالعالم');
    expect(previewText.textDirection, TextDirection.rtl);

    // The edit went into the project with undo available.
    final undo = tester.widget<IconButton>(find.byKey(const ValueKey('subtitleUndo')));
    expect(undo.onPressed, isNotNull);
    await _flushSave(tester);
    final saved = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    final cues = readSubtitleCues(saved);
    expect(cues.single.text, 'مرحبا بالعالم');
  });

  testWidgets('presets apply a real style and the burn-in switch is saved', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await harness.repository.save(_projectWithTrack());
    });
    final deps = _withSubtitles(harness, speech: _FakeSpeechEngine(words: const [], ready: false));
    await _pumpSubtitles(tester, deps, project.id);

    await tester.tap(find.byKey(const ValueKey('subtitleAddCue')));
    await tester.pump();

    // The burn-in switch sits in the toolbar above the cue list; the presets sit below it.
    final burnIn = find.byKey(const ValueKey('subtitleBurnIn'));
    await _scrollTo(tester, burnIn);
    await tester.tap(burnIn);
    await tester.pump();

    final karaokeChip = find.byKey(const ValueKey('subtitlePreset-karaoke'));
    await _scrollTo(tester, karaokeChip);
    await tester.tap(karaokeChip);
    await tester.pump();

    await _flushSave(tester);
    final saved = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    expect(saved.extensions.subtitleStyles['karaoke']?.karaoke, isTrue);
    expect(saved.extensions.subtitleStyles['karaoke']?.karaokeHighlightColor, '#FFFFD400');
    expect(readSubtitleCues(saved).single.styleId, 'karaoke');
    expect(subtitleBurnInEnabled(saved), isFalse);
    expect(SubtitleStylePresets.all.length, 3);
  });

  testWidgets('split at the playhead snaps to a word boundary, merge joins, undo and redo work', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await _saveCueProject(harness);
    });
    final deps = _withSubtitles(harness, speech: _FakeSpeechEngine(words: const [], ready: false));
    await _pumpSubtitles(tester, deps, project.id);

    expect(find.byKey(const ValueKey('subtitleCue-sub_1')), findsOneWidget);

    // Put the playhead around 1.2 s on the 0..2 s slider.
    final slider = find.byKey(const ValueKey('subtitlePlayhead'));
    await _scrollTo(tester, slider);
    final rect = tester.getRect(slider);
    await tester.tapAt(Offset(rect.left + rect.width * 0.62, rect.center.dy));
    await tester.pump();

    final split = find.byKey(const ValueKey('subtitleSplit-sub_1'));
    await _scrollTo(tester, split);
    await tester.tap(split);
    await tester.pump();
    expect(_keyStartsWith('subtitleCue-'), findsNWidgets(2));

    await _flushSave(tester);
    final afterSplit = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    var cues = readSubtitleCues(afterSplit);
    // ignore: avoid_print
    expect(cues.length, 2);
    // The split point snapped to a word boundary.
    expect([500, 1000, 1500], contains(cues.first.endMs));
    expect('${cues.first.text} ${cues.last.text}', 'Hello brave new world');
    expect(cues.first.words.isNotEmpty && cues.last.words.isNotEmpty, isTrue);

    // Merge the first cue with the next one.
    final merge = _keyStartsWith('subtitleMerge-');
    expect(merge, findsNWidgets(2));
    await _scrollTo(tester, merge.first);
    await tester.tap(merge.first);
    await tester.pump();
    await _flushSave(tester);
    final afterMerge = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    cues = readSubtitleCues(afterMerge);
    expect(cues.length, 1);
    expect(cues.single.text, 'Hello brave new world');
    expect(cues.single.startMs, 0);
    expect(cues.single.endMs, 2000);

    // Undo brings the split cues back; redo merges them again.
    await tester.tap(find.byKey(const ValueKey('subtitleUndo')));
    await tester.pump();
    await _flushSave(tester);
    final afterUndo = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    expect(readSubtitleCues(afterUndo).length, 2);
    await tester.tap(find.byKey(const ValueKey('subtitleRedo')));
    await tester.pump();
    await _flushSave(tester);
    final afterRedo = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    expect(readSubtitleCues(afterRedo).length, 1);
  });

  testWidgets('speech panel says Whisper is not installed and disables transcription', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await harness.repository.save(_projectWithTrack(withMedia: true));
    });
    final deps = _withSubtitles(harness, speech: _FakeSpeechEngine(words: const [], ready: false));
    await _pumpSubtitles(tester, deps, project.id);

    final status = find.byKey(const ValueKey('subtitleEngineStatus'));
    await _scrollTo(tester, status);
    expect(tester.widget<Text>(status).data, contains('Whisper is not installed'));
    final button = find.byKey(const ValueKey('subtitleTranscribe'));
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    final translation = find.byKey(const ValueKey('subtitleTranslation'));
    await _scrollTo(tester, translation);
    expect(tester.widget<Text>(translation).data, contains('No local translation model'));
  });

  testWidgets('transcribe with a ready engine inserts cues from the recognised words', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    final runner = _FakeFfmpegRunner();
    final speech = _FakeSpeechEngine(words: const [
      SpeechWord(text: 'Hello', startMs: 0, endMs: 400),
      SpeechWord(text: 'world', startMs: 420, endMs: 800),
    ]);
    final engine = DefaultSubtitleEngine();
    final service = SubtitleTranscriptionService(
      runner: runner,
      scratchDirectory: harness.tempDir,
      speech: speech,
      subtitles: engine,
    );
    late Project project;
    await tester.runAsync(() async {
      project = await harness.repository.save(_projectWithTrack(withMedia: true));
      final mediaFile = File('${harness.storage.mediaDirectory(project.id).path}/clip.mp4');
      await mediaFile.parent.create(recursive: true);
      await mediaFile.writeAsBytes(const [0, 1, 2, 3]);
    });
    final deps = _withSubtitles(harness, speech: speech, transcription: service, subtitles: engine);
    await _pumpSubtitles(tester, deps, project.id);

    final status = find.byKey(const ValueKey('subtitleEngineStatus'));
    await _scrollTo(tester, status);
    expect(tester.widget<Text>(status).data, contains('ready'));

    final button = find.byKey(const ValueKey('subtitleTranscribe'));
    await _scrollTo(tester, button);
    await tester.tap(button);
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
      if (_keyStartsWith('subtitleCueText-').evaluate().isNotEmpty) break;
    }
    final cueField = _keyStartsWith('subtitleCueText-');
    expect(cueField, findsOneWidget);
    expect(tester.widget<TextFormField>(cueField).initialValue, 'Hello world');

    await _flushSave(tester);
    final saved = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    final cues = readSubtitleCues(saved);
    expect(cues.single.text, 'Hello world');
    expect(cues.single.startMs, 0);
    expect(cues.single.endMs, 800);
    expect(cues.single.words.map((w) => w.text).toList(), ['Hello', 'world']);
    expect(cues.single.words.last.startMs, 420);
  });
}
