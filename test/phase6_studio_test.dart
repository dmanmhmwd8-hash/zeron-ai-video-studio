import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/audio/application/audio_filters.dart';
import 'package:zeron_ai_video_studio/features/audio/application/voiceover_recorder.dart';
import 'package:zeron_ai_video_studio/features/audio/domain/audio_models.dart';
import 'package:zeron_ai_video_studio/features/effects/application/effect_filters.dart';
import 'package:zeron_ai_video_studio/features/effects/domain/effect_catalog.dart';
import 'package:zeron_ai_video_studio/features/generative/application/beat_detection.dart';
import 'package:zeron_ai_video_studio/features/generative/application/cloud_generative_adapter.dart';
import 'package:zeron_ai_video_studio/features/generative/application/local_generative_provider.dart';
import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_extensions.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/studio/application/studio_commands.dart';
import 'package:zeron_ai_video_studio/render/filter_graph.dart';
import 'package:zeron_ai_video_studio/render/render_plan.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

Project _baseProject() {
  final base = Project.fromDraft(
    id: 'p_unit',
    draft: const ProjectDraft(
      name: 'Phase 6 unit',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 25,
      resolutionPreset: ResolutionPreset.p720,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(
    mediaSources: [
      MediaSource(
        id: 'm_v',
        name: 'clip.mp4',
        type: MediaType.video,
        storageMode: MediaStorageMode.reference,
        originalPath: '/tmp/phase6_clip.mp4',
        sizeBytes: 100,
        importedAt: DateTime(2026, 1, 1),
        durationMs: 4000,
        width: 1280,
        height: 720,
        fps: 25,
        hasAudio: true,
      ),
      MediaSource(
        id: 'm_music',
        name: 'music.wav',
        type: MediaType.audio,
        storageMode: MediaStorageMode.reference,
        originalPath: '/tmp/phase6_music.wav',
        sizeBytes: 100,
        importedAt: DateTime(2026, 1, 1),
        durationMs: 4000,
        hasAudio: true,
      ),
      MediaSource(
        id: 'm_voice',
        name: 'voice.wav',
        type: MediaType.audio,
        storageMode: MediaStorageMode.reference,
        originalPath: '/tmp/phase6_voice.wav',
        sizeBytes: 100,
        importedAt: DateTime(2026, 1, 1),
        durationMs: 4000,
        hasAudio: true,
      ),
    ],
    tracks: const [
      TimelineTrack(
        id: 't_video',
        type: TrackType.video,
        name: 'Video',
        clips: [TimelineClip(id: 'c_video', sourceRef: 'm_v', timelineStartMs: 0, durationMs: 4000)],
      ),
      TimelineTrack(
        id: 't_music',
        type: TrackType.audio,
        name: 'Music',
        clips: [TimelineClip(id: 'c_music', sourceRef: 'm_music', timelineStartMs: 0, durationMs: 4000, volume: 0.6)],
      ),
      TimelineTrack(
        id: 't_voice',
        type: TrackType.audio,
        name: 'Speech',
        clips: [TimelineClip(id: 'c_voice', sourceRef: 'm_voice', timelineStartMs: 500, durationMs: 2000)],
      ),
    ],
  );
}

TimelineClip _clip(Project project, String id) => _findClip(project, id)!;
TimelineTrack _track(Project project, String id) => _findTrack(project, id)!;

TimelineClip? _findClip(Project project, String id) {
  for (final track in project.tracks) {
    for (final clip in track.clips) {
      if (clip.id == id) return clip;
    }
  }
  return null;
}

TimelineTrack? _findTrack(Project project, String id) {
  for (final track in project.tracks) {
    if (track.id == id) return track;
  }
  return null;
}

void main() {
  group('audio models', () {
    test('process settings round-trip through JSON and clip extensions', () {
      const process = AudioProcessSettings(
        noiseReduction: NoiseReductionSettings(enabled: true, highpassHz: 120, denoiseDb: 24, gateDb: -40),
        eq: EqSettings(
          enabled: true,
          bands: [
            EqBand(frequencyHz: 100, gainDb: 4, type: EqBandType.lowShelf),
            EqBand(frequencyHz: 800, gainDb: -3, q: 2),
            EqBand(frequencyHz: 6000, gainDb: 5, type: EqBandType.highShelf),
          ],
        ),
        compressor: CompressorSettings(enabled: true, thresholdDb: -20, ratio: 6, makeupDb: 3, limiter: true, limitDb: -1.5),
      );
      final restored = AudioProcessSettings.fromJson(process.toJson());
      expect(restored.noiseReduction.enabled, isTrue);
      expect(restored.noiseReduction.denoiseDb, 24);
      expect(restored.eq.bands.length, 3);
      expect(restored.eq.bands[1].q, 2);
      expect(restored.eq.bands[1].gainDb, -3);
      expect(restored.eq.bands[2].type, EqBandType.highShelf);
      expect(restored.compressor.ratio, 6);
      expect(restored.compressor.limiter, isTrue);
      expect(restored.compressor.limitDb, -1.5);

      final clip = _clip(_baseProject(), 'c_video');
      final withAudio = withClipAudioSettings(clip, process);
      expect(clipAudioSettingsOf(withAudio).compressor.thresholdDb, -20);
      expect(clipAudioSettingsOf(withAudio).eq.bands.length, 3);
      expect(clipAudioSettingsOf(clip).isActive, isFalse);
    });

    test('track settings round-trip with role and merge lets active clip sections win', () {
      final track = withTrackAudioSettings(
        _track(_baseProject(), 't_music'),
        const TrackAudioSettings(
          role: TrackAudioRole.music,
          process: AudioProcessSettings(compressor: CompressorSettings(enabled: true, ratio: 3)),
        ),
      );
      final saved = trackAudioSettingsOf(track);
      expect(saved.role, TrackAudioRole.music);
      expect(saved.process.compressor.ratio, 3);

      const trackProc = AudioProcessSettings(
        eq: EqSettings(enabled: true, bands: [EqBand(frequencyHz: 120, gainDb: 2, type: EqBandType.lowShelf)]),
        compressor: CompressorSettings(enabled: true, ratio: 3),
      );
      const clipProc = AudioProcessSettings(
        noiseReduction: NoiseReductionSettings(enabled: true),
      );
      final merged = AudioProcessSettings.merge(trackProc, clipProc);
      // The clip's active noise reduction wins; the track EQ and compressor stay.
      expect(merged.noiseReduction.enabled, isTrue);
      expect(merged.eq.enabled, isTrue);
      expect(merged.compressor.ratio, 3);
    });

    test('default equalizer has 4 bands within the 3..5 range', () {
      expect(EqSettings.defaultBands.length, inInclusiveRange(EqSettings.minBands, EqSettings.maxBands));
      expect(EqSettings.defaultBands.first.type, EqBandType.lowShelf);
      expect(EqSettings.defaultBands.last.type, EqBandType.highShelf);
    });
  });

  group('audio filter builders', () {
    test('noise reduction chain is highpass, afftdn and agate with linear threshold', () {
      const nr = NoiseReductionSettings(enabled: true, highpassHz: 80, denoiseDb: 20, gateDb: -45, gateRatio: 2, gateAttackMs: 5, gateReleaseMs: 120);
      final chain = noiseReductionChain(nr);
      expect(chain, startsWith('highpass=f=80,afftdn=nr=20:nf=-50:tn=1,agate=threshold='));
      expect(chain, contains(':ratio=2:attack=5:release=120:knee=2.5:detection=rms'));
      // -45 dB linear is about 0.005623.
      expect(chain, contains('threshold=0.005623'));
      expect(noiseReductionChain(NoiseReductionSettings.off), isEmpty);
      // high-pass 0 switches only that stage off.
      expect(noiseReductionChain(nr.copyWith(highpassHz: 0)), startsWith('afftdn='));
    });

    test('equalizer uses bass, equalizer and treble and skips flat bands', () {
      const eq = EqSettings(
        enabled: true,
        bands: [
          EqBand(frequencyHz: 120, gainDb: 4, type: EqBandType.lowShelf),
          EqBand(frequencyHz: 500, gainDb: 0),
          EqBand(frequencyHz: 2000, gainDb: -2.5, q: 1.5),
          EqBand(frequencyHz: 8000, gainDb: 3, type: EqBandType.highShelf),
        ],
      );
      expect(eqChain(eq), 'bass=g=4:f=120:w=0.5,equalizer=f=2000:t=q:w=1.5:g=-2.5,treble=g=3:f=8000:w=0.5');
      expect(eqChain(EqSettings.flat), isEmpty);
      expect(eqChain(eq.copyWith(enabled: false)), isEmpty);
    });

    test('compressor and limiter use linear threshold and make-up', () {
      const comp = CompressorSettings(enabled: true, thresholdDb: -18, ratio: 4, attackMs: 20, releaseMs: 200, makeupDb: 6, limiter: true, limitDb: -1);
      final chain = compressorChain(comp);
      expect(chain, contains('acompressor=threshold=0.125893:ratio=4:attack=20:release=200:makeup=1.9953:knee=2.5:detection=rms:link=maximum'));
      expect(chain, contains('alimiter=limit=0.89125:attack=5:release=50:level=false'));
      expect(compressorChain(CompressorSettings.off), isEmpty);
      final noLimiter = compressorChain(comp.copyWith(limiter: false));
      expect(noLimiter, isNot(contains('alimiter')));
    });

    test('audioProcessChain orders noise reduction, EQ, compressor', () {
      const process = AudioProcessSettings(
        noiseReduction: NoiseReductionSettings(enabled: true),
        eq: EqSettings(enabled: true, bands: [EqBand(frequencyHz: 500, gainDb: 3)]),
        compressor: CompressorSettings(enabled: true),
      );
      final chain = audioProcessChain(process);
      final nrAt = chain.indexOf('afftdn=');
      final eqAt = chain.indexOf('equalizer=');
      final compAt = chain.indexOf('acompressor=');
      expect(nrAt, greaterThanOrEqualTo(0));
      expect(eqAt, greaterThan(nrAt));
      expect(compAt, greaterThan(eqAt));
      expect(audioProcessChain(AudioProcessSettings.none), isEmpty);
    });

    test('ducking ratio, sidechain filter and loudnorm', () {
      expect(duckingRatioFor(-6), closeTo(5.5, 0.0001));
      expect(duckingRatioFor(-100), 20);
      expect(duckingRatioFor(0), 1);
      final audio = const ProjectAudioSettings(
        ducking: true,
        duckingAmountDb: -9,
        duckingThresholdDb: -25,
        duckingAttackMs: 200,
        duckingReleaseMs: 400,
      );
      final duck = sidechainDuckFilter(audio);
      expect(duck, 'sidechaincompress=threshold=0.056234:ratio=7.75:attack=200:release=400:makeup=1');
      expect(loudnormFilter(-14), 'loudnorm=I=-14:TP=-1.5:LRA=11');
    });

    test('astats and ebur128 logs parse the overall values', () {
      const astatsLog = '''
[Parsed_astats_0] Channel: 1
[Parsed_astats_0] RMS level dB: -18.5
[Parsed_astats_0] Noise floor dB: -60.2
[Parsed_astats_0] Peak level dB: -3.0
[Parsed_astats_0] Channel: 2
[Parsed_astats_0] RMS level dB: -12.0
[Parsed_astats_0] Noise floor dB: -55.0
[Parsed_astats_0] Peak level dB: -1.0
[Parsed_astats_0] Overall
[Parsed_astats_0] RMS level dB: -14.4
[Parsed_astats_0] Noise floor dB: -57.3
[Parsed_astats_0] Peak level dB: -1.0
''';
      final stats = parseAstats(astatsLog);
      expect(stats.rmsDb, -14.4);
      expect(stats.noiseFloorDb, -57.3);
      expect(stats.peakDb, -1.0);
      expect(stats.hasValues, isTrue);
      final quiet = parseAstats('[Parsed_astats_0] RMS level dB: -inf\n[Parsed_astats_0] Noise floor dB: -91.0');
      expect(quiet.rmsDb, -120);
      expect(quiet.noiseFloorDb, -91.0);
      expect(parseAstats('no stats here').hasValues, isFalse);

      const ebuLog = '''
[Parsed_ebur128_0] Summary:
  Integrated loudness:
    I:         -13.9 LUFS
    Threshold: -24.2 LUFS
''';
      expect(parseIntegratedLufs(ebuLog), -13.9);
      expect(parseIntegratedLufs(''), isNull);
    });
  });

  group('effect catalog and filters', () {
    test('catalog holds all nine effects with preview support', () {
      expect(kEffectCatalog.map((e) => e.type).toList(), [
        'blur', 'sharpen', 'vignette', 'filmGrain', 'glitch', 'chromaticAberration', 'lightLeak', 'speedRamp', 'mask',
      ]);
      expect(effectPreviewSupportFor('blur'), EffectPreviewSupport.full);
      expect(effectPreviewSupportFor('vignette'), EffectPreviewSupport.full);
      expect(effectPreviewSupportFor('lightLeak'), EffectPreviewSupport.full);
      expect(effectPreviewSupportFor('speedRamp'), EffectPreviewSupport.exportOnly);
      expect(effectPreviewSupportFor('sharpen'), EffectPreviewSupport.simplified);
      expect(effectPreviewSupportFor('mask'), EffectPreviewSupport.simplified);
      expect(effectPreviewSupportFor('unknown'), EffectPreviewSupport.exportOnly);
      expect(effectInfoFor('unknown'), isNull);
      expect(kEffectPresets.length, 9);
      expect(effectPresetFor('cinematic')!.effects.length, 2);
      expect(effectPresetFor('nope'), isNull);
    });

    test('each effect maps to its real FFmpeg filter', () {
      ClipEffectChain chainFor(String type, [Map<String, Object?> params = const {}]) {
        final defaults = {...defaultEffectParams(type), ...params};
        return buildClipEffectChain(
          [EffectInstance(id: 'e1', effectType: type, params: defaults)],
          sourceDurationMs: 4000,
          speed: 1,
          timelineDurationMs: 4000,
        );
      }

      expect(chainFor('blur', {'radius': 8}).filters, ['gblur=sigma=8']);
      expect(chainFor('sharpen', {'amount': 0.6}).filters, ['unsharp=5:5:0.6:5:5:0']);
      final vignette = chainFor('vignette', {'strength': 0.5}).filters.single;
      expect(vignette, startsWith('vignette=angle='));
      expect(double.parse(vignette.split('=').last), closeTo(0.3927, 0.001));
      expect(chainFor('filmGrain', {'strength': 18}).filters, ['noise=alls=18:allf=t+u']);
      final glitch = chainFor('glitch', {'strength': 0.5}).filters.single;
      expect(glitch, contains('rgbashift=rh=7:bh=-7'));
      expect(glitch, contains('noise=alls='));
      expect(chainFor('chromaticAberration', {'shift': 5}).filters, ['rgbashift=rh=5:bh=-5']);
      final leak = chainFor('lightLeak', {'intensity': 0.5}).filters.single;
      expect(leak, startsWith('colorbalance=rs=0.175:'));
      expect(leak, contains('eq=brightness=0.025:saturation=1.075'));
      final circle = chainFor('mask', {'shape': 'circle', 'feather': 0.08}).filters.single;
      expect(circle, startsWith("geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='alpha(X,Y)*clip((min(W,H)*0.48-hypot(X-W/2,Y-H/2))"));
      final rect = chainFor('mask', {'shape': 'rectangle'}).filters.single;
      expect(rect, contains('min(X,W-1-X)'));
      expect(rect, contains('min(Y,H-1-Y)'));
    });

    test('disabled effects, unknown effects and speed ramps', () {
      final disabled = buildClipEffectChain(
        [const EffectInstance(id: 'e1', effectType: 'blur', enabled: false)],
        sourceDurationMs: 2000,
        speed: 1,
        timelineDurationMs: 2000,
      );
      expect(disabled.isEmpty, isTrue);

      final unknown = buildClipEffectChain(
        [const EffectInstance(id: 'e1', effectType: 'sparkles')],
        sourceDurationMs: 2000,
        speed: 1,
        timelineDurationMs: 2000,
      );
      expect(unknown.filters, isEmpty);
      expect(unknown.warnings.single, contains('not supported'));

      final ramp = buildClipEffectChain(
        [const EffectInstance(id: 'e1', effectType: 'speedRamp', params: {'startSpeed': 0.5, 'endSpeed': 2.0})],
        sourceDurationMs: 4000,
        speed: 1,
        timelineDurationMs: 4000,
      );
      expect(ramp.hasSpeedRamp, isTrue);
      expect(ramp.rampStartSpeed, 0.5);
      expect(ramp.rampEndSpeed, 2.0);
      expect(ramp.speedRampSetpts, "setpts='(4/1.5)*log((0.5+(1.5)*(PTS-STARTPTS)/4)/0.5)'");
      expect(ramp.filters, isEmpty);

      final constant = speedRampSetpts(startSpeed: 0.5, endSpeed: 0.5, sourceSpanSeconds: 4);
      expect(constant, 'setpts=(PTS-STARTPTS)/0.5');
      // A second speed ramp is ignored; the first one wins.
      final two = buildClipEffectChain(
        [
          const EffectInstance(id: 'a', effectType: 'speedRamp', params: {'startSpeed': 1, 'endSpeed': 3}),
          const EffectInstance(id: 'b', effectType: 'speedRamp', params: {'startSpeed': 2, 'endSpeed': 0.5}),
          const EffectInstance(id: 'c', effectType: 'blur', params: {'radius': 3}),
        ],
        sourceDurationMs: 2000,
        speed: 1,
        timelineDurationMs: 2000,
      );
      expect(two.rampStartSpeed, 1);
      expect(two.rampEndSpeed, 3);
      expect(two.filters, ['gblur=sigma=3']);
    });

    test('preset instances carry their params and ids', () {
      var n = 0;
      final items = effectInstancesForPreset(effectPresetFor('vhs')!, () => 'fx_${++n}');
      expect(items.map((e) => e.id).toList(), ['fx_1', 'fx_2', 'fx_3']);
      expect(items.map((e) => e.effectType).toList(), ['chromaticAberration', 'glitch', 'filmGrain']);
      expect(items.first.params['shift'], 4);
      expect(items.last.params['strength'], 18);
      // Parsing helpers clamp and fall back.
      expect(effectNumber(items.first, 'shift', 1, 0.5, 30), 4);
      expect(effectNumber(const EffectInstance(id: 'x', effectType: 'blur', params: {'radius': 'oops'}), 'radius', 6, 0.5, 40), 6);
      expect(effectNumber(const EffectInstance(id: 'x', effectType: 'blur', params: {'radius': 999}), 'radius', 6, 0.5, 40), 40);
      expect(effectChoice(const EffectInstance(id: 'x', effectType: 'mask', params: {'shape': 'hexagon'}), 'shape', const ['circle', 'rectangle'], 'circle'), 'circle');
    });
  });

  group('project extensions', () {
    test('ducking and loudness settings round-trip and validate', () {
      final audio = const ProjectAudioSettings(
        masterVolume: 0.8,
        normalize: true,
        targetLufs: -16,
        ducking: true,
        duckingAmountDb: -10,
        duckingAttackMs: 150,
        duckingReleaseMs: 500,
        duckingThresholdDb: -28,
      );
      final restored = ProjectAudioSettings.fromJson(audio.toJson());
      expect(restored.ducking, isTrue);
      expect(restored.duckingAmountDb, -10);
      expect(restored.duckingAttackMs, 150);
      expect(restored.duckingReleaseMs, 500);
      expect(restored.duckingThresholdDb, -28);
      expect(restored.normalize, isTrue);
      expect(restored.targetLufs, -16);
      expect(restored.masterVolume, 0.8);
    });

    test('project with audio and effects survives JSON save', () {
      final project = _baseProject();
      final withRole = project.copyWith(
        mediaSources: project.mediaSources,
        tracks: [
          for (final track in project.tracks)
            if (track.id == 't_music')
              withTrackAudioSettings(track, const TrackAudioSettings(role: TrackAudioRole.music))
            else
              track,
        ],
      );
      final next = withRole.copyWith(
        extensions: withRole.extensions.copyWith(audio: const ProjectAudioSettings(ducking: true, normalize: true, targetLufs: -14)),
      );
      // Add effects and clip audio through the commands under test.
      final history = TimelineHistory(next);
      history.execute(const SetClipAudioSettingsCommand(
        clipId: 'c_video',
        settings: AudioProcessSettings(
          noiseReduction: NoiseReductionSettings(enabled: true),
          compressor: CompressorSettings(enabled: true, limiter: true),
        ),
      ));
      history.execute(const AddClipEffectCommand(clipId: 'c_video', effectType: 'blur', effectId: 'fx_1'));
      final saved = history.project;
      final decoded = Project.fromJson(saved.toJson());
      expect(decoded.extensions.audio.ducking, isTrue);
      expect(decoded.extensions.audio.targetLufs, -14);
      final track = _findTrack(decoded, 't_music')!;
      expect(trackAudioSettingsOf(track).role, TrackAudioRole.music);
      final clip = _findClip(decoded, 'c_video')!;
      expect(clip.effects.single.effectType, 'blur');
      expect(clipAudioSettingsOf(clip).noiseReduction.enabled, isTrue);
      expect(clipAudioSettingsOf(clip).compressor.limiter, isTrue);
    });
  });

  group('studio commands and undo/redo', () {
    test('clip audio settings, track settings, ducking and normalize are undoable', () {
      final history = TimelineHistory(_baseProject());
      const process = AudioProcessSettings(
        noiseReduction: NoiseReductionSettings(enabled: true),
        eq: EqSettings(enabled: true, bands: [EqBand(frequencyHz: 500, gainDb: 5)]),
      );
      history.execute(const SetClipAudioSettingsCommand(clipId: 'c_video', settings: process));
      expect(clipAudioSettingsOf(_clip(history.project, 'c_video')).eq.bands.single.gainDb, 5);
      history.undo();
      expect(clipAudioSettingsOf(_clip(history.project, 'c_video')).isActive, isFalse);
      history.redo();
      expect(clipAudioSettingsOf(_clip(history.project, 'c_video')).noiseReduction.enabled, isTrue);

      history.execute(const SetTrackAudioSettingsCommand(
        trackId: 't_music',
        settings: TrackAudioSettings(role: TrackAudioRole.music, process: AudioProcessSettings(compressor: CompressorSettings(enabled: true, ratio: 5))),
      ));
      history.execute(const SetTrackAudioSettingsCommand(trackId: 't_voice', settings: TrackAudioSettings(role: TrackAudioRole.speech)));
      expect(trackAudioSettingsOf(_track(history.project, 't_music')).process.compressor.ratio, 5);
      expect(trackAudioSettingsOf(_track(history.project, 't_voice')).role, TrackAudioRole.speech);

      history.execute(const SetDuckingCommand(enabled: true, amountDb: -12, thresholdDb: -30, attackMs: 100, releaseMs: 600));
      expect(history.project.extensions.audio.ducking, isTrue);
      expect(history.project.extensions.audio.duckingAmountDb, -12);
      expect(history.project.extensions.audio.duckingReleaseMs, 600);
      history.execute(const SetDuckingCommand(enabled: false));
      expect(history.project.extensions.audio.ducking, isFalse);
      expect(history.project.extensions.audio.duckingAmountDb, -12);
      history.undo();
      expect(history.project.extensions.audio.ducking, isTrue);

      history.execute(const SetNormalizeCommand(enabled: true, targetLufs: -16));
      expect(history.project.extensions.audio.normalize, isTrue);
      expect(history.project.extensions.audio.targetLufs, -16);
      history.undo();
      expect(history.project.extensions.audio.normalize, isFalse);
      history.redo();
      expect(history.project.extensions.audio.targetLufs, -16);

      expect(() => history.execute(const SetDuckingCommand(amountDb: 5)), throwsA(isA<EngineException>()));
      expect(() => history.execute(const SetNormalizeCommand(targetLufs: -100)), throwsA(isA<EngineException>()));
      expect(() => history.execute(const SetClipAudioSettingsCommand(clipId: 'missing', settings: AudioProcessSettings.none)), throwsA(isA<EngineException>()));
      expect(() => history.execute(const SetTrackAudioSettingsCommand(trackId: 'missing', settings: TrackAudioSettings.none)), throwsA(isA<EngineException>()));
    });

    test('locked track rejects audio and effect commands', () {
      final project = _baseProject().copyWith(
        mediaSources: _baseProject().mediaSources,
        tracks: [
          for (final track in _baseProject().tracks)
            if (track.id == 't_video') TimelineTrack(id: track.id, type: track.type, name: track.name, locked: true, clips: track.clips) else track,
        ],
      );
      final history = TimelineHistory(project);
      expect(() => history.execute(const AddClipEffectCommand(clipId: 'c_video', effectType: 'blur', effectId: 'fx')), throwsA(isA<EngineException>()));
      expect(() => history.execute(const SetClipAudioSettingsCommand(clipId: 'c_video', settings: AudioProcessSettings.none)), throwsA(isA<EngineException>()));
      expect(history.canUndo, isFalse);
    });

    test('effect add, update, toggle, remove, preset and clear are undoable', () {
      final history = TimelineHistory(_baseProject());
      history.execute(const AddClipEffectCommand(clipId: 'c_video', effectType: 'blur', effectId: 'fx_1'));
      var effects = _clip(history.project, 'c_video').effects;
      expect(effects.single.params['radius'], 6.0);

      history.execute(const UpdateClipEffectCommand(clipId: 'c_video', effectId: 'fx_1', params: {'radius': 12.0}));
      expect(_clip(history.project, 'c_video').effects.single.params['radius'], 12.0);
      history.undo();
      expect(_clip(history.project, 'c_video').effects.single.params['radius'], 6.0);

      history.execute(const UpdateClipEffectCommand(clipId: 'c_video', effectId: 'fx_1', enabled: false));
      expect(_clip(history.project, 'c_video').effects.single.enabled, isFalse);
      history.execute(const UpdateClipEffectCommand(clipId: 'c_video', effectId: 'fx_1', enabled: true));

      var n = 0;
      history.execute(ApplyEffectPresetCommand(clipId: 'c_video', presetId: 'cinematic', newId: () => 'fx_p${++n}'));
      effects = _clip(history.project, 'c_video').effects;
      expect(effects.map((e) => e.effectType).toList(), ['blur', 'vignette', 'filmGrain']);
      expect(effects.map((e) => e.id).toList(), ['fx_1', 'fx_p1', 'fx_p2']);

      history.execute(const RemoveClipEffectCommand(clipId: 'c_video', effectId: 'fx_1'));
      expect(_clip(history.project, 'c_video').effects.map((e) => e.id).toList(), ['fx_p1', 'fx_p2']);
      history.undo();
      expect(_clip(history.project, 'c_video').effects.length, 3);

      history.execute(ApplyEffectPresetCommand(clipId: 'c_video', presetId: 'punch', newId: () => 'fx_r', replace: true));
      expect(_clip(history.project, 'c_video').effects.single.effectType, 'sharpen');

      history.execute(const SetClipEffectsCommand(clipId: 'c_video', effects: []));
      expect(_clip(history.project, 'c_video').effects, isEmpty);
      history.undo();
      expect(_clip(history.project, 'c_video').effects.length, 1);

      expect(() => history.execute(const AddClipEffectCommand(clipId: 'c_video', effectType: 'nope', effectId: 'x')), throwsA(isA<EngineException>()));
      expect(() => history.execute(const RemoveClipEffectCommand(clipId: 'c_video', effectId: 'nope')), throwsA(isA<EngineException>()));
      expect(() => history.execute(const UpdateClipEffectCommand(clipId: 'c_video', effectId: 'nope', enabled: false)), throwsA(isA<EngineException>()));
      expect(() => history.execute(ApplyEffectPresetCommand(clipId: 'c_video', presetId: 'nope', newId: () => 'x')), throwsA(isA<EngineException>()));
    });

    test('voiceover import creates the track, clip and media once and is undoable', () {
      final history = TimelineHistory(_baseProject());
      final media = MediaSource(
        id: 'm_vo',
        name: 'voiceover_1.wav',
        type: MediaType.audio,
        storageMode: MediaStorageMode.copy,
        relativePath: 'media/voiceover_1.wav',
        sizeBytes: 12000,
        importedAt: DateTime(2026, 1, 2),
        durationMs: 1500,
        hasAudio: true,
        codec: 'pcm_s16le',
      );
      const clip = TimelineClip(id: 'c_vo', sourceRef: 'm_vo', label: 'voiceover_1.wav', timelineStartMs: 1000, durationMs: 1500);
      history.execute(ImportVoiceoverCommand(media: media, clip: clip));
      final project = history.project;
      expect(project.mediaById('m_vo'), isNotNull);
      final track = _findTrack(project, 'track_voiceover')!;
      expect(track.type, TrackType.audio);
      expect(track.name, 'Voiceover');
      expect(track.clips.single.id, 'c_vo');
      expect(track.clips.single.timelineStartMs, 1000);

      // A second voice over reuses the track.
      history.execute(ImportVoiceoverCommand(
        media: media.copyWithId('m_vo2'),
        clip: const TimelineClip(id: 'c_vo2', sourceRef: 'm_vo2', timelineStartMs: 3000, durationMs: 800),
      ));
      expect(_findTrack(history.project, 'track_voiceover')!.clips.length, 2);
      history.undo();
      expect(_findTrack(history.project, 'track_voiceover')!.clips.length, 1);
      history.undo();
      expect(_findTrack(history.project, 'track_voiceover'), isNull);
      expect(history.project.mediaById('m_vo'), isNull);

      expect(
        () => history.execute(ImportVoiceoverCommand(
          media: media,
          clip: TimelineClip(id: 'bad', durationMs: 0),
        )),
        throwsA(isA<EngineException>()),
      );
    });
  });

  group('render plan and export args', () {
    const settings = ExportSettings(
      container: ExportContainer.mp4,
      videoCodec: VideoCodec.h264,
      audioCodec: AudioCodec.aac,
      quality: ExportQuality.draft,
      width: 320,
      height: 180,
      fps: 25,
      includeAudio: true,
    );

    test('plan carries clip effects, merged audio process and audio settings', () {
      final project = _baseProject().copyWith(
        mediaSources: _baseProject().mediaSources,
        tracks: [
          for (final track in _baseProject().tracks)
            if (track.id == 't_music')
              withTrackAudioSettings(track, const TrackAudioSettings(
                role: TrackAudioRole.music,
                process: AudioProcessSettings(eq: EqSettings(enabled: true, bands: [EqBand(frequencyHz: 500, gainDb: 2)])),
              ))
            else if (track.id == 't_video')
              TimelineTrack(
                id: track.id,
                type: track.type,
                name: track.name,
                clips: [
                  withClipAudioSettings(track.clips.single, const AudioProcessSettings(noiseReduction: NoiseReductionSettings(enabled: true)))
                      .copyWith(effects: [const EffectInstance(id: 'fx', effectType: 'blur', params: {'radius': 4})]),
                ],
              )
            else
              track,
        ],
      ).copyWith(extensions: _baseProject().extensions.copyWith(audio: const ProjectAudioSettings(ducking: true, normalize: true, targetLufs: -14)));
      final plan = buildRenderPlan(
        project,
        settings,
        outputPath: '/tmp/phase6_out.mp4',
        pathFor: (media) => media.originalPath,
      );
      final video = plan.visuals.firstWhere((l) => l.clipId == 'c_video');
      expect(video.effects.single.effectType, 'blur');
      final videoAudio = plan.audios.firstWhere((l) => l.clipId == 'c_video');
      expect(videoAudio.process.noiseReduction.enabled, isTrue);
      final music = plan.audios.firstWhere((l) => l.clipId == 'c_music');
      expect(music.role, TrackAudioRole.music);
      expect(music.process.eq.bands.single.gainDb, 2);
      expect(plan.audioSettings.ducking, isTrue);
      expect(plan.audioSettings.normalize, isTrue);
      expect(plan.audioSettings.targetLufs, -14);
    });

    test('export graph contains the effect filters, EQ, ducking sidechain and loudnorm', () {
      final base = _baseProject();
      final project = base.copyWith(
        mediaSources: base.mediaSources,
        tracks: [
          for (final track in base.tracks)
            if (track.id == 't_music')
              withTrackAudioSettings(track, const TrackAudioSettings(
                role: TrackAudioRole.music,
                process: AudioProcessSettings(
                  eq: EqSettings(enabled: true, bands: [EqBand(frequencyHz: 500, gainDb: 3)]),
                  compressor: CompressorSettings(enabled: true, limiter: true),
                ),
              ))
            else if (track.id == 't_voice')
              withTrackAudioSettings(track, const TrackAudioSettings(role: TrackAudioRole.speech))
            else if (track.id == 't_video')
              TimelineTrack(
                id: track.id,
                type: track.type,
                name: track.name,
                clips: [
                  withClipAudioSettings(track.clips.single, const AudioProcessSettings(noiseReduction: NoiseReductionSettings(enabled: true)))
                      .copyWith(effects: [
                        const EffectInstance(id: 'fx1', effectType: 'blur', params: {'radius': 4}),
                        const EffectInstance(id: 'fx2', effectType: 'vignette', params: {'strength': 0.5}),
                        const EffectInstance(id: 'fx3', effectType: 'mask', params: {'shape': 'circle'}),
                      ]),
                ],
              )
            else
              track,
        ],
      ).copyWith(extensions: base.extensions.copyWith(audio: const ProjectAudioSettings(ducking: true, normalize: true, targetLufs: -14)));
      final plan = buildRenderPlan(
        project,
        settings,
        outputPath: '/tmp/phase6_out.mp4',
        pathFor: (media) => media.originalPath,
      );
      final export = buildExportArgs(plan);
      final graph = export.args.join(' ');
      expect(graph, contains('gblur=sigma=4'));
      expect(graph, contains('vignette=angle='));
      expect(graph, contains("geq=r='r(X,Y)'"));
      expect(graph, contains('afftdn=nr='));
      expect(graph, contains('equalizer=f=500:t=q:w=1:g=3'));
      expect(graph, contains('acompressor='));
      expect(graph, contains('alimiter='));
      expect(graph, contains('sidechaincompress='));
      // Speech feeds the sidechain bus, music is ducked by it.
      expect(RegExp(r'asplit').allMatches(graph).length, greaterThanOrEqualTo(1));
      expect(graph, contains('loudnorm=I=-14:TP=-1.5:LRA=11'));
      expect(export.warnings, isEmpty);
    });

    test('ducking without speech or without music warns and still exports', () {
      final base = _baseProject();
      final noRoles = base.copyWith(extensions: base.extensions.copyWith(audio: const ProjectAudioSettings(ducking: true)));
      final plan = buildRenderPlan(noRoles, settings, outputPath: '/tmp/noduck.mp4', pathFor: (m) => m.originalPath);
      final export = buildExportArgs(plan);
      final graph = export.args.join(' ');
      expect(graph, isNot(contains('sidechaincompress')));
      expect(export.warnings.any((w) => w.toLowerCase().contains('ducking')), isTrue);
    });
  });

  group('generative tools', () {
    test('palette is deterministic, valid hex and prompt dependent', () {
      final a = paletteForPrompt('warm sunset over the sea');
      final b = paletteForPrompt('  WARM sunset over the sea ');
      final c = paletteForPrompt('cold blue night');
      expect(a, b);
      expect(a, isNot(c));
      expect(a.length, 2);
      for (final hex in a) {
        expect(RegExp(r'^#[0-9A-F]{6}$').hasMatch(hex), isTrue, reason: hex);
      }
      expect(paletteForPrompt(''), ['#1B2A4A', '#3E5C8A']);
      // Arabic prompt works too.
      expect(paletteForPrompt('غروب دافئ').length, 2);
    });

    test('auto reframe scales contain-fitted clips to cover the frame', () {
      // 16:9 source in a 9:16 frame: cover scale = (9/16) / (16/9) ratio.
      final portrait = autoReframeScale(sourceWidth: 1280, sourceHeight: 720, targetWidth: 720, targetHeight: 1280);
      expect(portrait, closeTo((1280 / 720) / (1280 / 1280 * 720 / 1280), 0.001));
      expect(autoReframeScale(sourceWidth: 1280, sourceHeight: 720, targetWidth: 1280, targetHeight: 720), closeTo(1.0, 0.0001));
      expect(autoReframeScale(sourceWidth: 0, sourceHeight: 720, targetWidth: 1280, targetHeight: 720), 1);
      final transform = autoReframeTransform(sourceWidth: 1920, sourceHeight: 1080, targetWidth: 1080, targetHeight: 1920);
      expect(transform.scaleX, transform.scaleY);
      expect(transform.scaleX, greaterThan(1));
      expect(transform.scaleX, lessThanOrEqualTo(20));
    });

    test('beat detection finds synthetic clicks and ignores silence', () {
      const rate = kBeatSampleRate;
      List<int> pcm(int seconds, List<int> clickMs) {
        final samples = List<int>.filled(rate * seconds, 0);
        for (final ms in clickMs) {
          final start = rate * ms ~/ 1000;
          for (var i = 0; i < rate ~/ 50 && start + i < samples.length; i++) {
            // Decaying 1 kHz burst.
            samples[start + i] = (12000 * (1 - i / (rate ~/ 50)) * (i.isEven ? 1 : -1)).round();
          }
        }
        final bytes = ByteData(samples.length * 2);
        for (var i = 0; i < samples.length; i++) {
          bytes.setInt16(i * 2, samples[i], Endian.little);
        }
        return bytes.buffer.asUint8List();
      }

      final markers = detectBeatsFromPcm16(Uint8List.fromList(pcm(4, [400, 1200, 2000, 2800])));
      expect(markers.length, 4);
      for (var i = 0; i < 4; i++) {
        expect((markers[i].timeMs - [400, 1200, 2000, 2800][i]).abs(), lessThanOrEqualTo(40));
      }
      expect(markers.every((m) => m.strength > 0), isTrue);
      expect(detectBeatsFromPcm16(Uint8List.fromList(pcm(2, const []))), isEmpty);
      expect(detectBeatsFromPcm16(Uint8List(2)), isEmpty);
      // Closely spaced clicks inside the 250 ms guard collapse to one marker.
      final close = detectBeatsFromPcm16(Uint8List.fromList(pcm(2, [300, 360, 420])));
      expect(close.length, lessThanOrEqualTo(2));
    });

    test('laplacian variance scores sharp edges higher than flat areas', () {
      const w = 64, h = 36;
      final flat = Uint8List(w * h)..fillRange(0, w * h, 128);
      final steep = Uint8List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          steep[y * w + x] = ((x ~/ 2 + y ~/ 2) % 2 == 0) ? 0 : 255;
        }
      }
      expect(laplacianVariance(flat, w, h), 0);
      expect(laplacianVariance(steep, w, h), greaterThan(1000));
      expect(laplacianVariance(Uint8List(10), w, h), 0);
    });

    test('microphone record args cover Windows, macOS and Linux', () {
      final win = microphoneRecordArgs(outputPath: 'C:/out.wav', platform: 'windows', maxDurationMs: 5000);
      expect(win.join(' '), contains('-f dshow -i audio=default'));
      expect(win.sublist(win.length - 2), ['pcm_s16le', 'C:/out.wav']);
      expect(win.join(' '), contains('-t 5.000'));
      expect(microphoneRecordArgs(outputPath: 'o.wav', platform: 'windows', device: 'Microphone (USB)').join(' '), contains('-i audio=Microphone (USB)'));
      expect(microphoneRecordArgs(outputPath: 'o.wav', platform: 'macos').join(' '), contains('-f avfoundation -i :0'));
      expect(microphoneRecordArgs(outputPath: 'o.wav', platform: 'linux').join(' '), contains('-f pulse -i default'));
    });

    test('cloud provider is disabled without a key, makes no call and rejects media', () async {
      var created = 0;
      final cloud = CloudGenerativeProvider(
        id: 'cloud',
        name: 'Cloud provider (optional)',
        clientFactory: () {
          created++;
          throw StateError('no client must be created');
        },
      );
      expect(cloud.isConnected, isFalse);
      final status = cloud.status();
      expect(status.configured, isFalse);
      expect(status.available, isFalse);
      expect(status.reason.toLowerCase(), contains('no network call'));

      await expectLater(
        cloud.generate(const GenerativeRequest(capability: GenerativeCapability.textToColorBackground, prompt: 'sunset')),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'provider_disabled')),
      );
      expect(created, 0);

      final fromEnv = cloudProvidersFromEnvironment(const {});
      expect(fromEnv.single.isConnected, isFalse);
      final connected = cloudProvidersFromEnvironment(const {
        'ZERON_CLOUD_GENERATIVE_ENDPOINT': 'https://example.invalid/generate',
        'ZERON_CLOUD_GENERATIVE_KEY': 'test-key',
      });
      expect(connected.single.isConnected, isTrue);
      expect(connected.single.status().available, isTrue);
    });

    test('connected cloud provider blocks media requests before opening a socket', () async {
      var created = 0;
      final cloud = CloudGenerativeProvider(
        id: 'cloud',
        name: 'Cloud provider (optional)',
        endpoint: 'https://example.invalid/generate',
        apiKey: 'test-key',
        capabilities: GenerativeCapability.values,
        clientFactory: () {
          created++;
          throw StateError('no client must be created');
        },
      );
      await expectLater(
        cloud.generate(const GenerativeRequest(
          capability: GenerativeCapability.beatSyncMarkers,
          mediaPath: '/tmp/private.wav',
        )),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'cloud_media_blocked')),
      );
      expect(created, 0);
    });

    test('local provider reports available and is the only default provider', () async {
      final dir = await Directory.systemTemp.createTemp('zeron_local_provider_');
      addTearDown(() => dir.delete(recursive: true));
      final provider = LocalGenerativeProvider(runner: _NoopRunner(), scratchDirectory: dir);
      expect(provider.isLocal, isTrue);
      expect(provider.status().available, isTrue);
      expect(provider.capabilities, GenerativeCapability.values);
      await expectLater(
        provider.generate(const GenerativeRequest(capability: GenerativeCapability.autoReframe, width: 720, height: 1280)),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'invalid_request')),
      );
      await expectLater(
        provider.generate(const GenerativeRequest(capability: GenerativeCapability.beatSyncMarkers, mediaPath: '/does/not/exist.wav')),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'media_not_found')),
      );
      final result = await provider.generate(const GenerativeRequest(
        capability: GenerativeCapability.autoReframe,
        sourceWidth: 1280,
        sourceHeight: 720,
        width: 720,
        height: 1280,
      ));
      expect(result.transform, isNotNull);
      expect(result.transform!.scaleX, greaterThan(1));
      expect(result.summary, contains('Reframed 1280x720'));
    });
  });
}

class _NoopRunner implements FfmpegRunner {
  @override
  Future<FfmpegResult> probe(List<String> args) async => FfmpegResult(exitCode: 0, output: '');
  @override
  FfmpegJob start(List<String> args, {void Function(FfmpegProgress progress)? onProgress, void Function(String line)? onLog}) =>
      FfmpegJob(result: Future.value(FfmpegResult(exitCode: 0)), onCancel: () {});
}

extension on MediaSource {
  MediaSource copyWithId(String id) => MediaSource(
    id: id,
    name: name,
    type: type,
    storageMode: storageMode,
    relativePath: relativePath,
    originalPath: originalPath,
    sizeBytes: sizeBytes,
    importedAt: importedAt,
    width: width,
    height: height,
    fps: fps,
    hasAudio: hasAudio,
    codec: codec,
  );
}
