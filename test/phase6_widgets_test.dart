import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/audio/application/audio_filters.dart';
import 'package:zeron_ai_video_studio/features/audio/application/audio_measure_service.dart';
import 'package:zeron_ai_video_studio/features/audio/application/voiceover_recorder.dart';
import 'package:zeron_ai_video_studio/features/audio/domain/audio_models.dart';
import 'package:zeron_ai_video_studio/features/effects/presentation/effects_preview.dart';
import 'package:zeron_ai_video_studio/features/generative/application/cloud_generative_adapter.dart';
import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';

import 'support/editor_fakes.dart';

class _FakeRunner implements FfmpegRunner {
  @override
  Future<FfmpegResult> probe(List<String> args) async => FfmpegResult(exitCode: 0, output: '');
  @override
  FfmpegJob start(List<String> args, {void Function(FfmpegProgress progress)? onProgress, void Function(String line)? onLog}) =>
      FfmpegJob(result: Future.value(FfmpegResult(exitCode: 0)), onCancel: () {});
}

class _FakeMeasure extends AudioMeasureService {
  _FakeMeasure() : super(runner: _FakeRunner(), scratchDirectory: Directory.systemTemp);
  int calls = 0;
  @override
  Future<NoiseReductionMeasurement> compareNoiseReduction({
    required String inputPath,
    required NoiseReductionSettings settings,
    int durationMs = 0,
  }) async {
    calls++;
    return NoiseReductionMeasurement(
      before: AudioStats(rmsDb: -14.3, noiseFloorDb: -25.2, peakDb: -6.3),
      after: AudioStats(rmsDb: -14.4, noiseFloorDb: -48.3, peakDb: -5.5),
      processedPath: '$inputPath.processed.wav',
    );
  }
}

/// Writes a small mono 48 kHz 16-bit WAV on stop (1 second of samples) without
/// touching any microphone.
class _FakeRecorder implements VoiceoverRecorder {
  String? lastPath;
  int starts = 0;

  @override
  Future<VoiceoverRecording> start({required String outputPath, int maxDurationMs = 120000}) async {
    starts++;
    final controller = StreamController<double>();
    // Emit two levels asynchronously after start.
    scheduleMicrotask(() {
      controller.add(0.25);
      controller.add(0.6);
    });
    return VoiceoverRecording(
      levels: controller.stream,
      stop: () async {
        await controller.close();
        final file = File(outputPath);
        await file.parent.create(recursive: true);
        final data = List<int>.filled(44 + 96000, 0);
        // RIFF/WAVE header with valid sizes.
        void ascii(int offset, String text) {
          for (var i = 0; i < text.length; i++) {
            data[offset + i] = text.codeUnitAt(i);
          }
        }

        ascii(0, 'RIFF');
        data[4] = 96036;
        data[8] = 1;
        ascii(8, 'WAVE');
        ascii(12, 'fmt ');
        data[16] = 16;
        ascii(36, 'data');
        data[40] = 96000;
        await file.writeAsBytes(data, flush: true);
        lastPath = outputPath;
        return outputPath;
      },
      cancel: () async {
        await controller.close();
      },
    );
  }
}

/// Fake on-device generative provider: real files for the background, fixed
/// beats and a fixed thumbnail time.
class _FakeGenerativeProvider implements GenerativeProvider {
  final List<GenerativeRequest> requests = [];

  @override
  String get id => 'local';
  @override
  String get name => 'On-device tools';
  @override
  bool get isLocal => true;
  @override
  List<GenerativeCapability> get capabilities => GenerativeCapability.values;
  @override
  GenerativeProviderStatus status() => const GenerativeProviderStatus(configured: true, available: true, reason: 'On-device fake.');

  @override
  Future<GenerativeResult> generate(GenerativeRequest request) async {
    requests.add(request);
    switch (request.capability) {
      case GenerativeCapability.textToColorBackground:
        final dir = Directory(request.outputDirectory ?? Directory.systemTemp.path);
        await dir.create(recursive: true);
        final file = File('${dir.path}/generated_bg_test.png');
        await file.writeAsBytes(const [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0]);
        return GenerativeResult(
          providerId: id,
          capability: request.capability,
          summary: 'Gradient background #112233 to #445566 (${request.width}x${request.height}).',
          imagePath: file.path,
          colors: const ['#112233', '#445566'],
          data: {'width': request.width, 'height': request.height},
        );
      case GenerativeCapability.beatSyncMarkers:
        return const GenerativeResult(
          providerId: 'local',
          capability: GenerativeCapability.beatSyncMarkers,
          summary: 'Found 2 beats.',
          markers: [BeatMarker(timeMs: 500, strength: 3), BeatMarker(timeMs: 1000, strength: 2.5)],
          cutTimesMs: [500, 1000],
        );
      case GenerativeCapability.thumbnailPicker:
        return const GenerativeResult(
          providerId: 'local',
          capability: GenerativeCapability.thumbnailPicker,
          summary: 'Best thumbnail at 1.5 s (sharpness 900).',
          thumbnailTimeMs: 1500,
          thumbnailScore: 900,
        );
      case GenerativeCapability.autoReframe:
        return const GenerativeResult(
          providerId: 'local',
          capability: GenerativeCapability.autoReframe,
          summary: 'Reframed to fill the frame.',
          transform: ClipTransform(scaleX: 2, scaleY: 2),
        );
    }
  }
}

AppDependencies _withStudio(
  EditorHarness harness, {
  AudioMeasureService? measure,
  VoiceoverRecorder? recorder,
  List<GenerativeProvider>? providers,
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
    subtitleEngine: d.subtitleEngine,
    speechEngine: d.speechEngine,
    translationEngine: d.translationEngine,
    transcriptionService: d.transcriptionService,
    runner: d.runner ?? _FakeRunner(),
    audioMeasureService: measure,
    voiceoverRecorder: recorder,
    generativeProviders: providers,
  );
}

Future<void> _settle(WidgetTester tester) async {
  var cleanRounds = 0;
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty && find.byType(LinearProgressIndicator).evaluate().isEmpty) {
      cleanRounds++;
      if (cleanRounds >= 8) return;
    } else {
      cleanRounds = 0;
    }
  }
  fail('The studio screen did not become idle.');
}

Future<void> _flushSave(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 900));
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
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

Project _fixture() {
  final base = Project.fromDraft(
    id: 'p_phase6_ui',
    draft: const ProjectDraft(
      name: 'Phase 6 UI demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 25,
      resolutionPreset: ResolutionPreset.p720,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(
    mediaSources: [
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
      MediaSource(
        id: 'm_music',
        name: 'music.wav',
        type: MediaType.audio,
        storageMode: MediaStorageMode.copy,
        relativePath: 'media/music.wav',
        sizeBytes: 8,
        importedAt: DateTime(2026, 1, 1),
        durationMs: 2000,
        hasAudio: true,
      ),
    ],
    tracks: const [
      TimelineTrack(
        id: 't_video',
        type: TrackType.video,
        name: 'Video',
        clips: [TimelineClip(id: 'c_video', sourceRef: 'm_video', label: 'clip.mp4', timelineStartMs: 0, durationMs: 2000)],
      ),
      TimelineTrack(
        id: 't_music',
        type: TrackType.audio,
        name: 'Music',
        clips: [TimelineClip(id: 'c_music', sourceRef: 'm_music', timelineStartMs: 0, durationMs: 2000)],
      ),
    ],
  );
}

Future<Project> _saveFixture(EditorHarness harness) async {
  return harness.repository.save(_fixture());
}

Future<void> _pumpStudio(
  WidgetTester tester,
  AppDependencies dependencies,
  String location,
) async {
  await tester.binding.setSurfaceSize(const Size(1000, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ZeronAppScope(dependencies: dependencies, initialLocation: location));
  await _settle(tester);
}

void main() {
  testWidgets('audio studio edits clip processing, measures before/after and saves ducking and loudnorm', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await _saveFixture(harness);
      final mediaFile = File('${harness.storage.mediaDirectory(project.id).path}/clip.mp4');
      await mediaFile.parent.create(recursive: true);
      await mediaFile.writeAsBytes(const [0, 1, 2, 3]);
    });
    final measure = _FakeMeasure();
    final deps = _withStudio(harness, measure: measure);
    await _pumpStudio(tester, deps, AppRoutes.audioFor(project.id));

    expect(find.byKey(const ValueKey('audioScreen')), findsOneWidget);
    expect(find.byKey(const ValueKey('audioClip')), findsOneWidget);

    // Noise reduction off -> on reveals the sliders.
    final nrSwitch = find.byKey(const ValueKey('audioClipProc-nr'));
    await _scrollTo(tester, nrSwitch);
    expect(find.byKey(const ValueKey('audioClipProc-denoise')), findsNothing);
    await tester.tap(nrSwitch);
    await tester.pump();
    expect(find.byKey(const ValueKey('audioClipProc-denoise')), findsOneWidget);
    expect(find.byKey(const ValueKey('audioClipProc-highpass')), findsOneWidget);

    // EQ on shows the response curve.
    final eqSwitch = find.byKey(const ValueKey('audioClipProc-eq'));
    await _scrollTo(tester, eqSwitch);
    await tester.tap(eqSwitch);
    await tester.pump();
    final curve = find.byKey(const ValueKey('audioClipProc-eqCurve'));
    await _scrollTo(tester, curve);
    expect(curve, findsOneWidget);

    // Real before/after numbers from the measure service.
    final compare = find.byKey(const ValueKey('audioNrCompare'));
    await _scrollTo(tester, compare);
    await tester.tap(compare);
    await _settle(tester);
    expect(measure.calls, 1);
    final result = find.byKey(const ValueKey('audioNrResult'));
    await _scrollTo(tester, result);
    final resultText = tester.widget<Text>(result).data!;
    expect(resultText, contains('-25.2'));
    expect(resultText, contains('-48.3'));
    expect(resultText, contains('-14.3'));

    // Track scope: mark the music track as music.
    final trackScope = find.byKey(const ValueKey('audioScope'));
    await tester.scrollUntilVisible(trackScope, -300, scrollable: find.byType(Scrollable).first);
    await tester.pump();
    await tester.tap(find.text('Track settings'));
    await tester.pump();
    final trackDropdown = find.byKey(const ValueKey('audioTrack'));
    expect(trackDropdown, findsOneWidget);
    await tester.tap(trackDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Music').last);
    await tester.pumpAndSettle();
    final role = find.byKey(const ValueKey('audioRole'));
    await _scrollTo(tester, role);
    await tester.tap(find.descendant(of: role, matching: find.text('Music')));
    await tester.pump();

    // Ducking on with its amount slider.
    final ducking = find.byKey(const ValueKey('audioDucking'));
    await _scrollTo(tester, ducking);
    await tester.tap(ducking);
    await tester.pump();
    expect(find.byKey(const ValueKey('audioDuckingAmount')), findsOneWidget);
    expect(find.byKey(const ValueKey('audioDuckingThreshold')), findsOneWidget);

    // Loudness normalisation on with target slider.
    final normalize = find.byKey(const ValueKey('audioNormalize'));
    await _scrollTo(tester, normalize);
    await tester.tap(normalize);
    await tester.pump();
    expect(find.byKey(const ValueKey('audioTargetLufs')), findsOneWidget);

    await _flushSave(tester);
    final saved = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    final clip = saved.tracks.firstWhere((t) => t.id == 't_video').clips.single;
    final clipAudio = clipAudioSettingsOf(clip);
    expect(clipAudio.noiseReduction.enabled, isTrue);
    expect(clipAudio.eq.enabled, isTrue);
    expect(saved.extensions.audio.ducking, isTrue);
    expect(saved.extensions.audio.normalize, isTrue);
    expect(trackAudioSettingsOf(saved.tracks.firstWhere((t) => t.id == 't_music')).role, TrackAudioRole.music);

    // Undo turns normalisation off again, redo turns it back on.
    await tester.tap(find.byKey(const ValueKey('studioUndo')));
    await tester.pump();
    await _flushSave(tester);
    Project? undone;
    for (var i = 0; i < 50; i++) {
      undone = await tester.runAsync(() => harness.repository.load(project.id));
      if (undone != null && undone.extensions.audio.normalize == false) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(undone, isNotNull);
    expect(undone!.extensions.audio.normalize, isFalse);
    await tester.tap(find.byKey(const ValueKey('studioRedo')));
    await tester.pump();
    await _flushSave(tester);
    final redone = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    expect(redone.extensions.audio.normalize, isTrue);
  });

  testWidgets('audio studio says when the clip has no media and counts down before a voiceover', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      // No clip media file on disk: the compare must report a clear error.
      project = await _saveFixture(harness);
    });
    final recorder = _FakeRecorder();
    final deps = _withStudio(harness, measure: _FakeMeasure(), recorder: recorder);
    await _pumpStudio(tester, deps, AppRoutes.audioFor(project.id));

    final compare = find.byKey(const ValueKey('audioNrCompare'));
    await _scrollTo(tester, compare);
    await tester.tap(compare);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('audioNrError')), findsOneWidget);

    // Voiceover: tap record, a 3 second countdown shows, then recording starts.
    final record = find.byKey(const ValueKey('voiceoverRecord'));
    await _scrollTo(tester, record);
    await tester.tap(record);
    await tester.pump();
    expect(find.byKey(const ValueKey('voiceoverCountdown')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('voiceoverCountdown'))).data, contains('3'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<Text>(find.byKey(const ValueKey('voiceoverCountdown'))).data, contains('2'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    // Recording begins with real file IO; wait for the level bar.
    for (var i = 0; i < 60 && find.byKey(const ValueKey('voiceoverLevel')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(recorder.starts, 1);
    expect(find.byKey(const ValueKey('voiceoverLevel')), findsOneWidget);

    // Stop the recording: the WAV is imported as a clip on the Voiceover track.
    await tester.tap(find.byKey(const ValueKey('voiceoverRecord')));
    for (var i = 0; i < 80 && find.byKey(const ValueKey('voiceoverStatus')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byKey(const ValueKey('voiceoverStatus')), findsOneWidget);
    expect(find.byKey(const ValueKey('voiceoverError')), findsNothing);

    await _flushSave(tester);
    Project? saved;
    for (var i = 0; i < 50; i++) {
      saved = await tester.runAsync(() => harness.repository.load(project.id));
      if (saved != null && saved.tracks.any((t) => t.id == 'track_voiceover')) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(saved, isNotNull);
    final track = saved!.tracks.where((t) => t.id == 'track_voiceover').single;
    expect(track.name, 'Voiceover');
    expect(track.type, TrackType.audio);
    final clip = track.clips.single;
    expect(clip.durationMs, 1000);
    final media = saved.mediaById(clip.sourceRef!)!;
    expect(media.type, MediaType.audio);
    expect(File('${harness.storage.mediaDirectory(project.id).path}/${media.name}').existsSync(), isTrue);
  });

  testWidgets('effects studio adds effects and presets, badges simplified previews, removes and undoes', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await _saveFixture(harness);
    });
    final deps = _withStudio(harness);
    await _pumpStudio(tester, deps, AppRoutes.effectsFor(project.id));

    expect(find.byKey(const ValueKey('effectsScreen')), findsOneWidget);
    final clip = tester.widget<DropdownButton<String>>(find.byKey(const ValueKey('effectsClip')));
    expect(clip.value, 'c_video');

    final addBlur = find.byKey(const ValueKey('effectsAdd-blur'));
    await _scrollTo(tester, addBlur);
    await tester.tap(addBlur);
    await tester.pump();
    expect(_keyStartsWith('effectsItem-'), findsOneWidget);
    // Blur is a full preview effect: no simplified badge for it.
    expect(_keyStartsWith('effectsBadge-'), findsNothing);

    // Blur radius slider is shown; drag it right to change the radius.
    final slider = _keyStartsWith('effectsParam-');
    await _scrollTo(tester, slider);
    final before = tester.widget<Slider>(find.descendant(of: slider, matching: find.byType(Slider)).first).value;
    await tester.drag(find.descendant(of: slider, matching: find.byType(Slider)).first, const Offset(80, 0));
    await tester.pump();
    final after = tester.widget<Slider>(find.descendant(of: slider, matching: find.byType(Slider)).first).value;
    expect(after, greaterThan(before));

    // Preset VHS appends chromatic aberration, glitch and film grain; all
    // three are badged as simplified in the preview.
    final vhs = find.byKey(const ValueKey('effectsPreset-vhs'));
    await _scrollTo(tester, vhs);
    await tester.tap(vhs);
    await tester.pump();
    expect(_keyStartsWith('effectsItem-'), findsNWidgets(4));
    final note = find.byKey(const ValueKey('effectsPreviewNote'));
    await _scrollTo(tester, note);
    expect(tester.widget<Text>(note).data, contains('Chromatic aberration'));
    expect(tester.widget<Text>(note).data, contains('Glitch'));
    expect(tester.widget<Text>(note).data, contains('Film grain'));
    expect(_keyStartsWith('effectsBadge-'), findsNWidgets(3));

    // Remove the blur effect.
    final removeFirst = _keyStartsWith('effectsRemove-').first;
    await _scrollTo(tester, removeFirst);
    await tester.tap(removeFirst);
    await tester.pump();
    expect(_keyStartsWith('effectsItem-'), findsNWidgets(3));

    await _flushSave(tester);
    final saved = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    final savedClip = saved.tracks.firstWhere((t) => t.id == 't_video').clips.single;
    expect(savedClip.effects.map((e) => e.effectType).toList(), ['chromaticAberration', 'glitch', 'filmGrain']);
    expect(savedClip.effects.first.params['shift'], 4);

    // Undo brings the blur back.
    await tester.tap(find.byKey(const ValueKey('studioUndo')));
    await tester.pump();
    await _flushSave(tester);
    final undone = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    final undoneClip = undone.tracks.firstWhere((t) => t.id == 't_video').clips.single;
    expect(undoneClip.effects.map((e) => e.effectType).toList(), ['blur', 'chromaticAberration', 'glitch', 'filmGrain']);
  });

  testWidgets('preview effects widget applies blur, overlays and mask and ignores disabled effects', (tester) async {
    Widget host(List<EffectInstance> effects) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(
          width: 200,
          height: 100,
          child: applyPreviewEffects(const ColoredBox(color: Color(0xFF336699)), effects),
        ),
      ),
    );

    await tester.pumpWidget(host(const []));
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byType(ClipPath), findsNothing);

    await tester.pumpWidget(host(const [EffectInstance(id: 'a', effectType: 'blur', params: {'radius': 8})]));
    expect(find.byType(ImageFiltered), findsOneWidget);

    await tester.pumpWidget(host(const [EffectInstance(id: 'a', effectType: 'blur', enabled: false)]));
    expect(find.byType(ImageFiltered), findsNothing);

    await tester.pumpWidget(host(const [EffectInstance(id: 'b', effectType: 'vignette', params: {'strength': 0.6})]));
    expect(find.byType(ColoredBox), findsOneWidget);
    final decorated = tester.widgetList<DecoratedBox>(find.byType(DecoratedBox)).toList();
    expect(decorated.any((d) => d.decoration is BoxDecoration && (d.decoration as BoxDecoration).gradient is RadialGradient), isTrue);

    await tester.pumpWidget(host(const [EffectInstance(id: 'c', effectType: 'lightLeak', params: {'intensity': 0.5})]));
    final leak = tester.widgetList<DecoratedBox>(find.byType(DecoratedBox)).toList();
    expect(leak.any((d) => d.decoration is BoxDecoration && (d.decoration as BoxDecoration).gradient is LinearGradient), isTrue);

    await tester.pumpWidget(host(const [EffectInstance(id: 'd', effectType: 'mask', params: {'shape': 'circle'})]));
    expect(find.byType(ClipPath), findsOneWidget);

    // Export-only effects are not drawn (the preview badges them instead).
    await tester.pumpWidget(host(const [EffectInstance(id: 'e', effectType: 'filmGrain', params: {'strength': 20})]));
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byType(ClipPath), findsNothing);
  });

  testWidgets('generative studio runs on-device tools, adds the background, splits at beats and shows the disabled cloud provider', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await _saveFixture(harness);
    });
    final fake = _FakeGenerativeProvider();
    final cloud = CloudGenerativeProvider(id: 'cloud', name: 'Cloud provider (optional)');
    final deps = _withStudio(harness, providers: [fake, cloud]);
    await _pumpStudio(tester, deps, AppRoutes.aiToolsFor(project.id));

    expect(find.byKey(const ValueKey('generativeScreen')), findsOneWidget);
    // The cloud adapter is listed and visibly disabled.
    final cloudRow = find.byKey(const ValueKey('generativeProvider-cloud'));
    await _scrollTo(tester, cloudRow);
    expect(tester.widget<Text>(find.byKey(const ValueKey('generativeProviderStatus-cloud'))).data, contains('Not connected'));

    // Colour background from a prompt.
    final prompt = find.byKey(const ValueKey('generativePrompt'));
    await tester.scrollUntilVisible(prompt, -300, scrollable: find.byType(Scrollable).first);
    await tester.enterText(prompt, 'warm sunset over the sea');
    await tester.pump();
    final colorBg = find.byKey(const ValueKey('generativeColorBg'));
    await _scrollTo(tester, colorBg);
    await tester.tap(colorBg);
    for (var i = 0; i < 80 && find.byKey(const ValueKey('generativeResult')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    final result = find.byKey(const ValueKey('generativeResult'));
    await _scrollTo(tester, result);
    expect(tester.widget<Text>(result).data, contains('#112233'));
    expect(fake.requests.last.prompt, 'warm sunset over the sea');
    expect(find.byKey(const ValueKey('studioMessage')), findsOneWidget);

    // Beat markers: find and apply.
    final beats = find.byKey(const ValueKey('generativeBeats'));
    await tester.scrollUntilVisible(beats, -300, scrollable: find.byType(Scrollable).first);
    await tester.tap(beats);
    for (var i = 0; i < 80 && find.byKey(const ValueKey('generativeApplyBeats')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    final apply = find.byKey(const ValueKey('generativeApplyBeats'));
    await _scrollTo(tester, apply);
    await tester.tap(apply);
    await tester.pump();

    await _flushSave(tester);
    final saved = (await tester.runAsync(() => harness.repository.load(project.id)))!;
    // Generated background: an overlay track with a generated PNG clip.
    final generated = saved.tracks.where((t) => t.id == 'track_generated').single;
    expect(generated.type, TrackType.overlay);
    // The beat split also cuts the generated background (it spans the timeline).
    final bgClip = generated.clips.first;
    expect(bgClip.label, 'Generated background');
    final bgMedia = saved.mediaById(bgClip.sourceRef!)!;
    expect(bgMedia.type, MediaType.image);
    expect(File('${harness.storage.mediaDirectory(project.id).path}/${bgMedia.name}').existsSync(), isTrue);
    // Beats at 500 and 1000 ms split the 2 s clips into three pieces.
    final videoClips = saved.tracks.firstWhere((t) => t.id == 't_video').clips;
    expect(videoClips.map((c) => c.durationMs).toList(), [500, 500, 1000]);
  });

  testWidgets('generative studio is right-to-left and Arabic in the Arabic locale', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.ar))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await _saveFixture(harness);
    });
    final deps = _withStudio(harness, providers: [_FakeGenerativeProvider(), CloudGenerativeProvider(id: 'cloud', name: 'Cloud provider (optional)')]);
    await _pumpStudio(tester, deps, AppRoutes.aiToolsFor(project.id));

    expect(find.text('الأدوات التوليدية'), findsOneWidget);
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('generativeScreen')))), TextDirection.rtl);
    final prompt = find.byKey(const ValueKey('generativePrompt'));
    await tester.enterText(prompt, 'غروب دافئ فوق البحر');
    await tester.pump();
    final editable = find.descendant(of: prompt, matching: find.byType(EditableText));
    expect(Directionality.of(tester.element(editable)), TextDirection.rtl);
    expect(find.text('إنشاء خلفية لونية'), findsOneWidget);
  });

  testWidgets('audio studio is right-to-left and Arabic in the Arabic locale', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.ar))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await _saveFixture(harness);
    });
    final deps = _withStudio(harness);
    await _pumpStudio(tester, deps, AppRoutes.audioFor(project.id));

    expect(find.text('استوديو الصوت'), findsOneWidget);
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('audioScreen')))), TextDirection.rtl);
    expect(find.text('تقليل الضوضاء'), findsAtLeastNWidgets(1));
  });

  testWidgets('effects studio is right-to-left and Arabic in the Arabic locale', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.ar))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await _saveFixture(harness);
    });
    final deps = _withStudio(harness);
    await _pumpStudio(tester, deps, AppRoutes.effectsFor(project.id));

    expect(find.text('المؤثرات'), findsOneWidget);
    expect(Directionality.of(tester.element(find.byKey(const ValueKey('effectsScreen')))), TextDirection.rtl);
    expect(find.text('تمويه'), findsOneWidget);
  });
}
