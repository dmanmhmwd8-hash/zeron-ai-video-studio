import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/export_engine.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/audio/application/audio_filters.dart';
import 'package:zeron_ai_video_studio/features/audio/application/audio_measure_service.dart';
import 'package:zeron_ai_video_studio/features/audio/domain/audio_models.dart';
import 'package:zeron_ai_video_studio/features/effects/domain/effect_catalog.dart';
import 'package:zeron_ai_video_studio/features/generative/application/local_generative_provider.dart';
import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_extensions.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/render/ffmpeg_export_engine.dart';

final String _ffmpegDir = Platform.environment['FFMPEG_DIR'] ?? String.fromEnvironment('FFMPEG_DIR', defaultValue: '/opt/freebuff/ffmpeg/bin');
final String _ffmpeg = p.join(_ffmpegDir, Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');
final String _ffprobe = p.join(_ffmpegDir, Platform.isWindows ? 'ffprobe.exe' : 'ffprobe');
final bool _hasFfmpeg = File(_ffmpeg).existsSync() && File(_ffprobe).existsSync();

/// Real FFmpeg checks for Phase 6. Every number comes from FFmpeg itself
/// (`astats`, `ebur128`) or from decoded frames of exported video.
void main() {
  group('real FFmpeg Phase 6', skip: _hasFfmpeg ? false : 'ffmpeg/ffprobe not found in $_ffmpegDir', () {
    late Directory tempDir;
    late ProcessFfmpegRunner runner;
    late AudioMeasureService measure;
    late Directory scratch;
    late Directory exports;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_phase6_');
      runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      scratch = Directory(p.join(tempDir.path, 'scratch'))..createSync(recursive: true);
      exports = Directory(p.join(tempDir.path, 'exports'))..createSync(recursive: true);
      measure = AudioMeasureService(runner: runner, scratchDirectory: scratch);
    });

    tearDownAll(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    Future<void> run(String exe, List<String> args) async {
      final result = await Process.run(exe, args);
      if (result.exitCode != 0) {
        fail('$exe ${args.join(' ')} failed (${result.exitCode}): ${result.stderr}');
      }
    }

    Future<String> makeWav(String name, String lavfi, List<String> extraFilters) async {
      final out = p.join(tempDir.path, name);
      await run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', lavfi,
        if (extraFilters.isNotEmpty) ...['-af', extraFilters.join(',')],
        '-ar', '48000', '-ac', '2', '-c:a', 'pcm_s16le', out,
      ]);
      return out;
    }

    // -------------------------------------------------------------------------
    // Audio: noise reduction, EQ, compressor / limiter, loudnorm, ducking
    // -------------------------------------------------------------------------

    test('noise reduction lowers the measured noise floor of a noisy tone-burst clip', () async {
      // 440 Hz bursts (0..0.4 s of each second, amplitude 0.6) under a steady
      // white noise bed (amplitude 0.08).
      final noise = await makeWav('noise.wav', 'anoisesrc=color=white:amplitude=0.08:duration=4:sample_rate=48000', []);
      final bursts = await makeWav('bursts.wav', "aevalsrc='0.6*sin(2*PI*440*t)*lt(mod(t,1),0.4)':d=4:s=48000", []);
      final mixed = p.join(tempDir.path, 'noisy_bursts.wav');
      await run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-i', bursts, '-i', noise,
        '-filter_complex', '[0:a][1:a]amix=inputs=2:duration=first:normalize=0[out]',
        '-map', '[out]', '-ar', '48000', '-ac', '2', '-c:a', 'pcm_s16le', mixed,
      ]);

      // Noise gate at -24 dB (noise RMS is about -30 dB, the bursts are far above).
      const nr = NoiseReductionSettings(enabled: true, highpassHz: 80, denoiseDb: 24, gateDb: -24, gateRatio: 6, gateAttackMs: 5, gateReleaseMs: 120);
      final result = await measure.compareNoiseReduction(inputPath: mixed, settings: nr);
      // ignore: avoid_print
      print('NR before=${result.before} after=${result.after}');
      expect(result.before.rmsDb, isNotNull);
      expect(result.after.rmsDb, isNotNull);
      expect(result.before.noiseFloorDb, isNotNull);
      expect(result.after.noiseFloorDb, isNotNull);
      expect(File(result.processedPath).existsSync(), isTrue);
      // The gaps between the bursts are gated: FFmpeg astats reports a much
      // lower noise floor for the processed clip.
      final floorDrop = result.noiseFloorImprovementDb ?? 0;
      expect(floorDrop, greaterThan(10.0), reason: 'expected the gated noise floor to drop by more than 10 dB, got $floorDrop dB');
      // A copy of the clip with the full NR chain really differs from the input.
      final inBytes = File(mixed).readAsBytesSync();
      final outBytes = File(result.processedPath).readAsBytesSync();
      expect(outBytes.length, greaterThan(1000));
      expect(inBytes.length == outBytes.length && _bytesEqual(inBytes, outBytes), isFalse);
    });

    test('equalizer boost at 100 Hz raises the measured RMS and a cut at 2 kHz lowers it', () async {
      final low = await makeWav('sine100.wav', 'sine=frequency=100:duration=2:sample_rate=48000', []);
      final before = await measure.measure(low);
      final boosted = await measure.renderProcessed(
        inputPath: low,
        settings: const AudioProcessSettings(
          eq: EqSettings(enabled: true, bands: [
            EqBand(frequencyHz: 120, gainDb: 10, type: EqBandType.lowShelf),
            EqBand(frequencyHz: 500, gainDb: 0),
            EqBand(frequencyHz: 2000, gainDb: 0),
            EqBand(frequencyHz: 8000, gainDb: 0, type: EqBandType.highShelf),
          ]),
        ),
      );
      final after = await measure.measure(boosted);
      // ignore: avoid_print
      print('EQ 100Hz before=${before.rmsDb} after=${after.rmsDb}');
      expect(after.rmsDb! - before.rmsDb!, greaterThan(3.0), reason: 'low shelf +10 dB at 120 Hz must lift a 100 Hz tone');

      final high = await makeWav('sine2000.wav', 'sine=frequency=2000:duration=2:sample_rate=48000', []);
      final highBefore = await measure.measure(high);
      final cut = await measure.renderProcessed(
        inputPath: high,
        settings: const AudioProcessSettings(
          eq: EqSettings(enabled: true, bands: [
            EqBand(frequencyHz: 120, gainDb: 0, type: EqBandType.lowShelf),
            EqBand(frequencyHz: 500, gainDb: 0),
            EqBand(frequencyHz: 2000, gainDb: -10, q: 2),
            EqBand(frequencyHz: 8000, gainDb: 0, type: EqBandType.highShelf),
          ]),
        ),
      );
      final highAfter = await measure.measure(cut);
      // ignore: avoid_print
      print('EQ 2kHz before=${highBefore.rmsDb} after=${highAfter.rmsDb}');
      expect(highAfter.rmsDb! - highBefore.rmsDb!, lessThan(-3.0), reason: 'peak -10 dB at 2 kHz must lower a 2 kHz tone');
    });

    test('compressor lowers a loud steady tone and the limiter caps the peak', () async {
      final loud = await makeWav('loud.wav', "aevalsrc='0.8*sin(2*PI*440*t)':d=2:s=48000", []);
      final before = await measure.measure(loud);
      expect(before.rmsDb, isNotNull);
      final compressed = await measure.renderProcessed(
        inputPath: loud,
        settings: const AudioProcessSettings(
          compressor: CompressorSettings(enabled: true, thresholdDb: -30, ratio: 20, attackMs: 5, releaseMs: 50, makeupDb: 0),
        ),
      );
      final after = await measure.measure(compressed);
      // ignore: avoid_print
      print('compressor before=${before.rmsDb} after=${after.rmsDb}');
      expect(before.rmsDb! - after.rmsDb!, greaterThan(2.0), reason: '20:1 above -30 dB must lower a 0.8 amplitude sine');

      final limited = await measure.renderProcessed(
        inputPath: loud,
        settings: const AudioProcessSettings(
          compressor: CompressorSettings(enabled: true, thresholdDb: -6, ratio: 1.5, attackMs: 5, releaseMs: 50, limiter: true, limitDb: -8),
        ),
      );
      final limitedStats = await measure.measure(limited);
      // ignore: avoid_print
      print('limiter before peak=${before.peakDb} after peak=${limitedStats.peakDb}');
      expect(limitedStats.peakDb, isNotNull);
      expect(limitedStats.peakDb!, lessThan(-6.0), reason: 'alimiter at -8 dB must cap the peak');
    });

    test('loudnorm brings a quiet clip to the target integrated loudness', () async {
      final quiet = await makeWav('quiet.wav', 'sine=frequency=440:duration=4:sample_rate=48000', ['volume=-24dB']);
      final before = await measure.integratedLoudness(quiet);
      expect(before, isNotNull);
      expect(before!, lessThan(-20));
      final out = p.join(tempDir.path, 'loudnorm.wav');
      final job = runner.start([
        '-y', '-hide_banner', '-nostdin', '-loglevel', 'error',
        '-i', quiet, '-af', loudnormFilter(-14), '-ar', '48000', '-ac', '2', '-c:a', 'pcm_s16le', out,
      ]);
      final result = await job.result;
      expect(result.exitCode, 0, reason: result.logTail);
      final after = await measure.integratedLoudness(out);
      // ignore: avoid_print
      print('loudnorm before=$before LUFS after=$after LUFS');
      expect(after, isNotNull);
      expect(after!, closeTo(-14, 1.5));
    });

    test('export with ducking lowers the music under speech compared with the same export without ducking', () async {
      final video = p.join(tempDir.path, 'color.mp4');
      await run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'color=c=0x14325A:s=160x90:r=25:d=1.6',
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-preset', 'ultrafast', video,
      ]);
      // Speech: 300 Hz bursts 0..0.4 s and 1.0..1.4 s, silence in between.
      final speech = await makeWav('speech.wav', "aevalsrc='0.6*sin(2*PI*300*t)*lt(mod(t,1),0.4)':d=1.6:s=48000", []);
      final music = await makeWav('music.wav', 'sine=frequency=660:duration=1.6:sample_rate=48000', []);

      MediaSource source(String id, String name, MediaType type, String path, {bool hasAudio = true, int w = 160, int h = 90}) => MediaSource(
        id: id,
        name: name,
        type: type,
        storageMode: MediaStorageMode.reference,
        originalPath: path,
        sizeBytes: File(path).lengthSync(),
        importedAt: DateTime(2026, 1, 1),
        durationMs: type == MediaType.video ? 1600 : null,
        width: type == MediaType.video ? w : null,
        height: type == MediaType.video ? h : null,
        fps: type == MediaType.video ? 25 : null,
        hasAudio: hasAudio,
      );

      Project build({required bool ducking, required bool roles}) {
        final base = Project.fromDraft(
          id: 'p_duck_${ducking}_$roles',
          draft: const ProjectDraft(
            name: 'Duck',
            aspectRatio: AspectRatioSpec.landscape16x9,
            fps: 25,
            resolutionPreset: ResolutionPreset.p720,
          ),
          now: DateTime(2026, 1, 1),
        );
        final tracks = <TimelineTrack>[
          TimelineTrack(
            id: 't_video',
            type: TrackType.video,
            name: 'Video',
            clips: [const TimelineClip(id: 'c_video', sourceRef: 'm_video', timelineStartMs: 0, durationMs: 1600)],
          ),
          TimelineTrack(
            id: 't_speech',
            type: TrackType.audio,
            name: 'Speech',
            clips: const [TimelineClip(id: 'c_speech', sourceRef: 'm_speech', timelineStartMs: 0, durationMs: 1600, volume: 1.0)],
          ),
          TimelineTrack(
            id: 't_music',
            type: TrackType.audio,
            name: 'Music',
            clips: const [TimelineClip(id: 'c_music', sourceRef: 'm_music', timelineStartMs: 0, durationMs: 1600, volume: 0.8)],
          ),
        ];
        final withRoles = roles
            ? [
                for (final t in tracks)
                  if (t.id == 't_speech')
                    withTrackAudioSettings(t, const TrackAudioSettings(role: TrackAudioRole.speech))
                  else if (t.id == 't_music')
                    withTrackAudioSettings(t, const TrackAudioSettings(role: TrackAudioRole.music))
                  else
                    t,
              ]
            : tracks;
        return base.copyWith(
          mediaSources: [
            source('m_video', 'color.mp4', MediaType.video, video, hasAudio: false),
            source('m_speech', 'speech.wav', MediaType.audio, speech),
            source('m_music', 'music.wav', MediaType.audio, music),
          ],
          tracks: withRoles,
          extensions: base.extensions.copyWith(
            audio: ProjectAudioSettings(
              ducking: ducking,
              duckingAmountDb: -18,
              duckingThresholdDb: -30,
              duckingAttackMs: 30,
              duckingReleaseMs: 400,
            ),
          ),
        );
      }

      const settings = ExportSettings(
        container: ExportContainer.mp4,
        videoCodec: VideoCodec.h264,
        audioCodec: AudioCodec.aac,
        quality: ExportQuality.draft,
        width: 160,
        height: 90,
        fps: 25,
        includeAudio: true,
      );
      final engine = FfmpegExportEngine(
        runner: runner,
        scratchDirectory: scratch,
        exportDirectory: exports,
        pathFor: (projectId, media) => media.originalPath!,
      );

      Future<String> export(Project project, String name) async {
        final output = p.join(tempDir.path, name);
        final job = await engine.start(ExportRequest(project: project, settings: settings, outputPath: output));
        final result = await engine.result(job.id);
        expect(result.sizeBytes, greaterThan(500));
        expect(File(output).existsSync(), isTrue);
        return output;
      }

      Future<double> gapRms(String videoFile) async {
        // Window 0.55..0.75 s: speech is silent, music should be ducked.
        final gap = p.join(tempDir.path, 'gap_${p.basename(videoFile)}.wav');
        await run(_ffmpeg, [
          '-y', '-hide_banner', '-loglevel', 'error',
          '-ss', '0.55', '-t', '0.2', '-i', videoFile,
          '-vn', '-ar', '48000', '-ac', '2', '-c:a', 'pcm_s16le', gap,
        ]);
        final stats = await measure.measure(gap);
        expect(stats.rmsDb, isNotNull);
        return stats.rmsDb!;
      }

      final plain = await export(build(ducking: false, roles: false), 'duck_off.mp4');
      final ducked = await export(build(ducking: true, roles: true), 'duck_on.mp4');
      // Roles set but ducking off: the music must stay at full level.
      final rolesOnly = await export(build(ducking: false, roles: true), 'duck_roles_only.mp4');
      // Ducking on with no roles: warning and no change in level.
      final noRoles = await export(build(ducking: true, roles: false), 'duck_no_roles.mp4');

      final plainGap = await gapRms(plain);
      final duckedGap = await gapRms(ducked);
      final rolesGap = await gapRms(rolesOnly);
      final noRolesGap = await gapRms(noRoles);
      // ignore: avoid_print
      print('ducking gap RMS: plain=$plainGap ducked=$duckedGap rolesOnly=$rolesGap duckingWithoutRoles=$noRolesGap');
      expect(plainGap - duckedGap, greaterThan(6.0), reason: 'music in the speech gap must be ducked when ducking is on');
      expect((rolesGap - plainGap).abs(), lessThan(2.0), reason: 'roles alone without ducking must not change the level');
      expect((noRolesGap - plainGap).abs(), lessThan(2.0), reason: 'ducking without speech/music roles must not change the level');
    });

    // -------------------------------------------------------------------------
    // Effects: each effect changes exported frames for real
    // -------------------------------------------------------------------------

    test('every visual effect changes the exported video (control vs effect frame diff)', () async {
      final source = p.join(tempDir.path, 'testsrc.mp4');
      await run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=25:d=1.2',
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-preset', 'ultrafast', source,
      ]);

      const settings = ExportSettings(
        container: ExportContainer.mp4,
        videoCodec: VideoCodec.h264,
        audioCodec: AudioCodec.aac,
        quality: ExportQuality.draft,
        width: 320,
        height: 180,
        fps: 25,
        includeAudio: false,
      );
      final engine = FfmpegExportEngine(
        runner: runner,
        scratchDirectory: scratch,
        exportDirectory: exports,
        pathFor: (projectId, media) => source,
      );

      Project projectWith(List<EffectInstance> effects) {
        final base = Project.fromDraft(
          id: 'p_fx',
          draft: const ProjectDraft(
            name: 'Effects',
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
              name: 'testsrc.mp4',
              type: MediaType.video,
              storageMode: MediaStorageMode.reference,
              originalPath: source,
              sizeBytes: File(source).lengthSync(),
              importedAt: DateTime(2026, 1, 1),
              durationMs: 1200,
              width: 320,
              height: 180,
              fps: 25,
              hasAudio: false,
            ),
          ],
          tracks: [
            TimelineTrack(
              id: 't_video',
              type: TrackType.video,
              name: 'Video',
              clips: [TimelineClip(id: 'c_video', sourceRef: 'm_video', timelineStartMs: 0, durationMs: 1200, effects: effects)],
            ),
          ],
        );
      }

      Future<String> exportProject(Project project, String name) async {
        final output = p.join(tempDir.path, name);
        final job = await engine.start(ExportRequest(project: project, settings: settings, outputPath: output));
        final result = await engine.result(job.id);
        expect(result.sizeBytes, greaterThan(500), reason: '$name export');
        return output;
      }

      Future<Uint8List> frameAt(String video, double seconds) async {
        final result = await Process.run(
          _ffmpeg,
          ['-hide_banner', '-loglevel', 'error', '-ss', seconds.toString(), '-i', video, '-frames:v', '1', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'],
          stdoutEncoding: null,
        );
        expect(result.exitCode, 0, reason: '${result.stderr}');
        final bytes = result.stdout as List<int>;
        expect(bytes.length, 320 * 180 * 3);
        return Uint8List.fromList(bytes);
      }

      int diffPixels(Uint8List a, Uint8List b, {int threshold = 20}) {
        var count = 0;
        for (var i = 0; i + 2 < a.length; i += 3) {
          final d = (a[i] - b[i]).abs() + (a[i + 1] - b[i + 1]).abs() + (a[i + 2] - b[i + 2]).abs();
          if (d > threshold) count++;
        }
        return count;
      }

      final control = await exportProject(projectWith(const []), 'fx_control.mp4');
      final controlFrame = await frameAt(control, 0.5);

      final cases = <String, Map<String, Object?>>{
        'blur': {'radius': 12},
        'sharpen': {'amount': 1.5},
        'vignette': {'strength': 0.9},
        'filmGrain': {'strength': 40},
        'glitch': {'strength': 0.8},
        'chromaticAberration': {'shift': 12},
        'lightLeak': {'intensity': 0.9},
        'mask': {'shape': 'circle', 'feather': 0.05},
      };
      for (final entry in cases.entries) {
        final effect = EffectInstance(
          id: 'fx_${entry.key}',
          effectType: entry.key,
          params: {...defaultEffectParams(entry.key), ...entry.value},
        );
        final out = await exportProject(projectWith([effect]), 'fx_${entry.key}.mp4');
        final frame = await frameAt(out, 0.5);
        final diff = diffPixels(frame, controlFrame);
        // ignore: avoid_print
        print('effect ${entry.key}: $diff pixels differ from the control');
        expect(diff, greaterThan(entry.key == 'sharpen' ? 40 : 200), reason: '${entry.key} must change the exported frame');
      }

      // Mask: the corners are cut away (become the black canvas) with a circle mask.
      final maskOut = await exportProject(
        projectWith([EffectInstance(id: 'fx_mask', effectType: 'mask', params: {'shape': 'circle', 'feather': 0.05})]),
        'fx_mask_corner.mp4',
      );
      final maskFrame = await frameAt(maskOut, 0.5);
      int cornerBrightness(Uint8List frame) {
        var sum = 0;
        for (final (x, y) in [(2, 2), (317, 2), (2, 177), (317, 177)]) {
          final i = (y * 320 + x) * 3;
          sum += frame[i] + frame[i + 1] + frame[i + 2];
        }
        return sum;
      }

      expect(cornerBrightness(maskFrame), lessThan(cornerBrightness(controlFrame) ~/ 2), reason: 'circle mask must cut the corners');

      // Speed ramp: a 0.25x -> 4x ramp must export and look different at 0.5 s.
      final rampOut = await exportProject(
        projectWith([EffectInstance(id: 'fx_ramp', effectType: 'speedRamp', params: {'startSpeed': 0.25, 'endSpeed': 4.0})]),
        'fx_ramp.mp4',
      );
      final rampFrame = await frameAt(rampOut, 0.5);
      final rampDiff = diffPixels(rampFrame, controlFrame);
      // ignore: avoid_print
      print('effect speedRamp: $rampDiff pixels differ from the control');
      expect(rampDiff, greaterThan(200), reason: 'speed ramp must change which source frame is shown');
    });

    // -------------------------------------------------------------------------
    // Generative tools: local provider with real FFmpeg
    // -------------------------------------------------------------------------

    test('local generative provider makes a real gradient PNG, finds beats and picks the sharp half for a thumbnail', () async {
      final provider = LocalGenerativeProvider(runner: runner, scratchDirectory: scratch);
      expect(provider.status().available, isTrue);

      // 1. Text prompt -> colour background PNG.
      final bg = await provider.generate(const GenerativeRequest(
        capability: GenerativeCapability.textToColorBackground,
        prompt: 'warm sunset over the sea',
        width: 320,
        height: 180,
        outputDirectory: null,
      ));
      expect(bg.imagePath, isNotNull);
      final png = File(bg.imagePath!);
      expect(png.existsSync(), isTrue);
      final bytes = png.readAsBytesSync();
      expect(bytes.length, greaterThan(200));
      // PNG signature.
      expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(bg.colors.length, 2);
      // A second prompt produces a different palette (and a different file name).
      final other = await provider.generate(const GenerativeRequest(
        capability: GenerativeCapability.textToColorBackground,
        prompt: 'cold blue night',
        width: 320,
        height: 180,
      ));
      expect(other.colors, isNot(bg.colors));
      expect(File(other.imagePath!).existsSync(), isTrue);

      // 2. Beat markers on a real click track (1000 Hz bursts every 0.5 s).
      final clicks = p.join(tempDir.path, 'clicks.wav');
      await run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', "aevalsrc='0.8*sin(2*PI*1000*t)*lt(mod(t,0.5),0.025)':d=4:s=44100",
        '-c:a', 'pcm_s16le', clicks,
      ]);
      final beats = await provider.generate(GenerativeRequest(
        capability: GenerativeCapability.beatSyncMarkers,
        mediaPath: clicks,
        durationMs: 4000,
      ));
      // ignore: avoid_print
      print('beats: ${beats.markers.map((m) => m.timeMs).toList()}');
      expect(beats.markers.length, greaterThanOrEqualTo(5));
      expect(beats.cutTimesMs.length, beats.markers.length);
      // Each marker sits close to a 0.5 s click grid (markers are spaced ~500 ms).
      for (var i = 1; i < beats.markers.length; i++) {
        final gap = beats.markers[i].timeMs - beats.markers[i - 1].timeMs;
        expect(gap, closeTo(500, 90), reason: 'beat spacing should match the 0.5 s clicks');
      }

      // 3. Thumbnail picker: first second blurry, second second sharp.
      final video = p.join(tempDir.path, 'blurry_then_sharp.mp4');
      await run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=25:d=1',
        '-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=25:d=1',
        '-filter_complex', '[0:v]boxblur=10:2[a];[a][1:v]concat=n=2:v=1:a=0[out]',
        '-map', '[out]', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-preset', 'ultrafast', video,
      ]);
      final thumb = await provider.generate(GenerativeRequest(
        capability: GenerativeCapability.thumbnailPicker,
        mediaPath: video,
        durationMs: 2000,
      ));
      // ignore: avoid_print
      print('thumbnail: time=${thumb.thumbnailTimeMs} score=${thumb.thumbnailScore}');
      expect(thumb.thumbnailTimeMs, isNotNull);
      expect(thumb.thumbnailTimeMs!, greaterThanOrEqualTo(1000), reason: 'the sharp half must win over the blurry half');
      expect(thumb.thumbnailTimeMs!, lessThan(2000));
      expect(thumb.thumbnailScore!, greaterThan(0));

      // 4. Auto reframe returns the cover scale for a portrait target.
      final reframe = await provider.generate(const GenerativeRequest(
        capability: GenerativeCapability.autoReframe,
        sourceWidth: 1280,
        sourceHeight: 720,
        width: 720,
        height: 1280,
      ));
      expect(reframe.transform, isNotNull);
      expect(reframe.transform!.scaleX, greaterThan(2.0));
    });
  });
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return false;
}
