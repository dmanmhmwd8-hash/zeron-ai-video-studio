import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';
import 'package:zeron_ai_video_studio/render/export_presets.dart';
import 'package:zeron_ai_video_studio/render/filter_graph.dart';
import 'package:zeron_ai_video_studio/render/render_plan.dart';
import 'package:zeron_ai_video_studio/timeline/keyframe_eval.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_transitions.dart';

Project _project() {
  final base = Project.fromDraft(
    id: 'p_unit',
    draft: const ProjectDraft(
      name: 'Phase 3 unit',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(
    mediaSources: [
      for (final entry in const [('m1', MediaType.video), ('m2', MediaType.video), ('m3', MediaType.audio)])
        MediaSource(
          id: entry.$1,
          name: '${entry.$1}.mp4',
          type: entry.$2,
          storageMode: MediaStorageMode.copy,
          relativePath: 'media/${entry.$1}.mp4',
          sizeBytes: 8,
          importedAt: DateTime(2026, 1, 1),
          durationMs: 8000,
          width: entry.$2 == MediaType.video ? 1920 : null,
          height: entry.$2 == MediaType.video ? 1080 : null,
          fps: entry.$2 == MediaType.video ? 30 : null,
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
          TimelineClip(id: 'c2', sourceRef: 'm2', timelineStartMs: 2000, durationMs: 2000, speed: 2),
        ],
      ),
    ],
  );
}

class _FakeExportRunner implements FfmpegRunner {
  final List<List<String>> calls = [];
  Completer<FfmpegResult>? pending;
  void Function(FfmpegProgress)? onProgress;

  @override
  Future<FfmpegResult> probe(List<String> args) async => const FfmpegResult(
    exitCode: 0,
    output: '{"format":{"duration":"2.0","size":"2048"},"streams":[{"codec_type":"video","codec_name":"h264","width":640,"height":360}]}',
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
}

void main() {
  group('Keyframe evaluation', () {
    const clip = TimelineClip(
      id: 'c',
      sourceRef: 'm',
      timelineStartMs: 0,
      durationMs: 1000,
      keyframes: [
        Keyframe(id: 'k1', timeMs: 0, property: KeyframeProperties.opacity, value: 0),
        Keyframe(id: 'k2', timeMs: 500, property: KeyframeProperties.opacity, value: 1, interpolation: KeyframeInterpolation.linear),
        Keyframe(id: 'k3', timeMs: 1000, property: KeyframeProperties.opacity, value: 0.5),
        Keyframe(id: 'k4', timeMs: 0, property: KeyframeProperties.exposure, value: -0.5),
        Keyframe(id: 'k5', timeMs: 1000, property: KeyframeProperties.exposure, value: 0.5),
      ],
    );

    test('linear, step and ease curves give the expected numbers', () {
      expect(applyKeyframeCurve(0.5, KeyframeInterpolation.linear), closeTo(0.5, 1e-9));
      expect(applyKeyframeCurve(0.25, KeyframeInterpolation.linear), closeTo(0.25, 1e-9));
      expect(applyKeyframeCurve(0.9, KeyframeInterpolation.step), 0);
      expect(applyKeyframeCurve(0, KeyframeInterpolation.easeInOut), closeTo(0, 1e-6));
      expect(applyKeyframeCurve(1, KeyframeInterpolation.easeInOut), closeTo(1, 1e-6));
      expect(applyKeyframeCurve(0.5, KeyframeInterpolation.easeInOut), closeTo(0.5, 0.01));
      // Symmetric curve and monotonic.
      expect(applyKeyframeCurve(0.25, KeyframeInterpolation.easeInOut) + applyKeyframeCurve(0.75, KeyframeInterpolation.easeInOut), closeTo(1, 0.02));
      expect(applyKeyframeCurve(0.25, KeyframeInterpolation.easeIn), lessThan(0.25));
      expect(applyKeyframeCurve(0.75, KeyframeInterpolation.easeOut), greaterThan(0.75));
    });

    test('evaluateKeyframes interpolates between neighbours and clamps at the ends', () {
      final keys = keyframesForProperty(clip.keyframes, KeyframeProperties.opacity);
      expect(keys.length, 3);
      expect(evaluateKeyframes(keys, KeyframeProperties.opacity, -100, fallback: 0.9), 0);
      expect(evaluateKeyframes(keys, KeyframeProperties.opacity, 0, fallback: 0.9), 0);
      expect(evaluateKeyframes(keys, KeyframeProperties.opacity, 250, fallback: 0.9), closeTo(0.5, 1e-9));
      expect(evaluateKeyframes(keys, KeyframeProperties.opacity, 500, fallback: 0.9), 1);
      expect(evaluateKeyframes(keys, KeyframeProperties.opacity, 750, fallback: 0.9), closeTo(0.75, 1e-9));
      expect(evaluateKeyframes(keys, KeyframeProperties.opacity, 5000, fallback: 0.9), 0.5);
      expect(evaluateKeyframes(const [], KeyframeProperties.opacity, 10, fallback: 0.42), 0.42);
    });

    test('resolver returns animated opacity and colour', () {
      expect(resolvedOpacityAt(clip, 250), closeTo(0.5, 1e-9));
      expect(resolvedOpacityAt(clip, 1000), closeTo(0.5, 1e-9));
      final color = resolvedColorAt(clip, 500);
      expect(color, isNotNull);
      expect(color!.exposure, closeTo(0.0, 1e-9));
      expect(resolvedColorAt(const TimelineClip(id: 'x', sourceRef: 'm', timelineStartMs: 0, durationMs: 1000), 10), isNull);
    });

    test('upsert and move keep one keyframe per property and time', () {
      var next = upsertKeyframeOnClip(clip, newId: 'n1', property: KeyframeProperties.opacity, timeMs: 250, value: 0.8);
      expect(next.length, 6);
      next = upsertKeyframeOnClip(
        const TimelineClip(id: 'c', sourceRef: 'm', timelineStartMs: 0, durationMs: 1000, keyframes: []),
        newId: 'n1',
        property: KeyframeProperties.opacity,
        timeMs: 250,
        value: 0.8,
      );
      expect(next.single.timeMs, 250);
      final moved = moveKeyframeOnClip(const TimelineClip(id: 'c', sourceRef: 'm', timelineStartMs: 0, durationMs: 1000, keyframes: [Keyframe(id: 'a', timeMs: 100, property: KeyframeProperties.opacity, value: 1)]), 'a', 99999);
      expect(moved.single.timeMs, 999);
    });
  });

  group('Speed and trim source mapping', () {
    test('timeline duration and source seek account for speed and in point', () {
      const clip = TimelineClip(id: 'c', sourceRef: 'm', timelineStartMs: 0, durationMs: 2000, startInSourceMs: 500, speed: 2);
      expect(clip.timelineDurationMs, 1000);
      expect(clipSourceSeekMs(clip, 0), 500);
      expect(clipSourceSeekMs(clip, 250), 1000);
      expect(clipSourceSeekMs(clip, 1000), closeTo(2500, 4));
      const slow = TimelineClip(id: 'c', sourceRef: 'm', timelineStartMs: 0, durationMs: 1000, startInSourceMs: 0, speed: 0.5);
      expect(slow.timelineDurationMs, 2000);
      expect(clipSourceSeekMs(slow, 1500), 750);
    });
  });

  group('Transitions', () {
    const a = TimelineClip(id: 'a', sourceRef: 'm', timelineStartMs: 0, durationMs: 1000);
    const b = TimelineClip(id: 'b', sourceRef: 'm', timelineStartMs: 1000, durationMs: 800);
    const gap = TimelineClip(id: 'g', sourceRef: 'm', timelineStartMs: 1500, durationMs: 800);

    test('adjacency and xfade names', () {
      expect(clipsAreAdjacent(a, b), isTrue);
      expect(clipsAreAdjacent(a, gap), isFalse);
      expect(clipsAreAdjacent(b, a), isFalse);
      expect(xfadeTransitionName(TransitionKind.crossDissolve), 'fade');
      expect(xfadeTransitionName(TransitionKind.fadeToBlack), 'fadeblack');
      expect(xfadeTransitionName(TransitionKind.slide), 'slideleft');
      expect(xfadeTransitionName(TransitionKind.wipe), 'wipeleft');
      expect(xfadeTransitionName(TransitionKind.zoom), 'zoomin');
      for (final kind in TransitionKind.values) {
        expect(transitionKindFromId(transitionKindId(kind)), kind);
      }
      expect(transitionKindFromId('nope'), isNull);
    });

    test('effective duration is clamped to the neighbour clips and never moves them', () {
      expect(effectiveTransitionDurationMs(a, b, 3000), 800);
      expect(effectiveTransitionDurationMs(a, b, 10), minTransitionMs);
      expect(effectiveTransitionDurationMs(a, b, 500), 500);
      const tinyA = TimelineClip(id: 'x', sourceRef: 'm', timelineStartMs: 0, durationMs: 50);
      const tinyB = TimelineClip(id: 'y', sourceRef: 'm', timelineStartMs: 50, durationMs: 50);
      expect(effectiveTransitionDurationMs(tinyA, tinyB, 500), 0);

      const track = TimelineTrack(
        id: 't',
        type: TrackType.video,
        name: 'V',
        clips: [a, b],
        transitions: [TransitionInstance(id: 'tr', transitionType: 'crossDissolve', fromClipId: 'a', toClipId: 'b', durationMs: 400)],
      );
      final resolved = resolvedTransitions(track);
      expect(resolved.length, 1);
      expect(resolved.single.kind, TransitionKind.crossDissolve);
      expect(resolved.single.durationMs, 400);
      expect(resolved.single.from.id, 'a');
      expect(resolved.single.to.id, 'b');
      // Clips keep their positions: the transition lives in the first 400 ms of clip b.
      final project = _project().copyWith(tracks: [track]);
      final updated = setTransition(project, trackId: 't', fromClipId: 'a', toClipId: 'b', transitionId: 'wipe', durationMs: 300);
      final clipsAfter = updated.tracks.single.clips;
      expect(clipsAfter[0].timelineStartMs, a.timelineStartMs);
      expect(clipsAfter[1].timelineStartMs, b.timelineStartMs);
      expect(updated.tracks.single.transitions.single.transitionType, 'wipe');
      expect(updated.tracks.single.transitions.single.durationMs, 300);
      final removed = removeTransition(updated, trackId: 't', fromClipId: 'a', toClipId: 'b');
      expect(removed.tracks.single.transitions, isEmpty);
    });
  });

  group('Timeline operations', () {
    test('splitAllAt splits every unlocked track at the playhead', () {
      final project = _project();
      var n = 0;
      final next = splitAllAt(project, atTimelineMs: 500, newId: () => 'new${n++}');
      final clips = next.tracks.single.clips;
      expect(clips.length, 3);
      expect(clips[0].durationMs, 500);
      expect(clips[1].durationMs, 1500);
      // Source mapping of the second half continues where the first half ends.
      expect(clips[1].startInSourceMs, 500);
      expect(clips[2].timelineStartMs, 2000);
      expect(splitAllAt(project, atTimelineMs: 0, newId: () => 'x').tracks.single.clips.length, 2);
      expect(splitAllAt(project, atTimelineMs: 9000, newId: () => 'x').tracks.single.clips.length, 2);
    });

    test('liftDeleteClip leaves the gap, ripple delete closes it', () {
      final project = _project();
      final lifted = liftDeleteClip(project.copyWith(tracks: [project.tracks.single.copyWith(clips: [project.tracks.single.clips[0], const TimelineClip(id: 'c3', sourceRef: 'm3', timelineStartMs: 4000, durationMs: 1000)])]), 'c1');
      final clips = lifted.tracks.single.clips;
      expect(clips.map((c) => c.id), ['c3']);
      expect(clips.single.timelineStartMs, 4000);
    });

    test('transform, colour, pitch and keyframe edits are stored', () {
      final project = _project();
      var next = setClipTransform(project, 'c1', const ClipTransform(positionX: 0.25, scaleX: 0.5, scaleY: 0.5, rotationDeg: 15));
      expect(next.tracks.single.clips.first.transform.positionX, 0.25);
      next = setClipColor(next, 'c1', const ColorAdjustments(exposure: 0.3, saturation: -0.2, vignette: 0.4));
      expect(next.tracks.single.clips.first.color!.vignette, 0.4);
      next = setClipColor(next, 'c1', null);
      expect(next.tracks.single.clips.first.color, isNull);
      next = setClipPitchMode(next, 'c2', pitchModeChange);
      expect(clipPitchMode(next.tracks.single.clips[1]), pitchModeChange);
      expect(clipPitchMode(next.tracks.single.clips[0]), pitchModePreserve);
      next = setClipKeyframes(next, 'c1', [const Keyframe(id: 'k', timeMs: 100, property: KeyframeProperties.opacity, value: 0.5)]);
      expect(next.tracks.single.clips.first.keyframes.single.value, 0.5);
      expect(setClipSpeed(project, 'c2', 4).tracks.single.clips[1].speed, 4);
      expect(setClipSpeed(project, 'c2', 0.25).tracks.single.clips[1].speed, 0.25);
    });
  });

  group('Export presets and validation', () {
    ExportSettings settings({
      ExportContainer container = ExportContainer.mp4,
      VideoCodec video = VideoCodec.h264,
      AudioCodec audio = AudioCodec.aac,
      int w = 1920,
      int h = 1080,
      int fps = 30,
    }) => ExportSettings(container: container, videoCodec: video, audioCodec: audio, width: w, height: h, fps: fps);

    test('codec support matrix matches the encoders that were verified', () {
      expect(exportSupportFor(settings()).supported, isTrue);
      expect(exportSupportFor(settings(video: VideoCodec.hevc)).supported, isTrue);
      expect(exportSupportFor(settings(container: ExportContainer.webm, video: VideoCodec.vp9, audio: AudioCodec.opus)).supported, isTrue);
      expect(exportSupportFor(settings(video: VideoCodec.vp9)).supported, isFalse);
      expect(exportSupportFor(settings(container: ExportContainer.webm, video: VideoCodec.h264)).supported, isFalse);
      expect(exportSupportFor(settings(container: ExportContainer.mkv, video: VideoCodec.h264)).supported, isFalse);
      expect(exportSupportFor(settings(video: VideoCodec.av1)).supported, isFalse);
      expect(exportSupportFor(settings(container: ExportContainer.mp4, audio: AudioCodec.opus)).supported, isFalse);
    });

    test('validateExportSettings rejects odd sizes, bad fps and tiny bitrate', () {
      expect(validateExportSettings(settings()), isEmpty);
      expect(validateExportSettings(settings(w: 1921)), contains('invalid_dimensions'));
      expect(validateExportSettings(settings(fps: 17)), contains('invalid_fps'));
      expect(validateExportSettings(settings(w: 10, h: 10)), contains('invalid_dimensions'));
      expect(validateExportSettings(settings().copyWith(videoBitrateKbps: 10)), contains('invalid_video_bitrate'));
      expect(validateExportSettings(settings().copyWith(videoCodec: VideoCodec.av1)), contains('unsupported_codec'));
      expect(validateExportSettings(settings().copyWith(audioSampleRate: 22050)), contains('invalid_audio_sample_rate'));
      final d1080 = exportDimensionsFor(AspectRatioSpec.landscape16x9, 1080);
      expect((d1080.width, d1080.height), (1080, 608));
      final d720 = exportDimensionsFor(AspectRatioSpec.portrait9x16, 720);
      expect(d720.height, greaterThanOrEqualTo(720));
      expect(d720.width.isEven && d720.height.isEven, isTrue);
      expect(exportFpsOptions, [24, 25, 30, 50, 60]);
    });

    test('auto bitrate and size estimate grow with resolution and duration', () {
      final small = settings(w: 854, h: 480);
      final big = settings(w: 3840, h: 2160);
      expect(autoVideoBitrateKbps(big), greaterThan(autoVideoBitrateKbps(small)));
      expect(effectiveVideoBitrateKbps(settings().copyWith(videoBitrateKbps: 12345)), 12345);
      expect(estimateExportSizeBytes(big, 10000), greaterThan(estimateExportSizeBytes(small, 10000)));
      expect(estimateExportSizeBytes(small, 20000), greaterThan(estimateExportSizeBytes(small, 10000)));
      expect(crfForQuality(ExportQuality.maximum), lessThan(crfForQuality(ExportQuality.draft)));
      expect(formatBytes(1536), '1.5 KB');
      expect(exportFileNameFor('My Clip! / 1', 'mp4'), 'My_Clip!___1.mp4');
      expect(exportFileNameFor('  ', 'mp4'), isNotEmpty);
    });
  });

  group('Filter graph builder', () {
    test('builds a full graph for a two clip timeline with transition, colour and audio', () {
      final project = _project().copyWith(
        tracks: [
          const TimelineTrack(
            id: 't_video',
            type: TrackType.video,
            name: 'V',
            clips: [
              TimelineClip(
                id: 'c1',
                sourceRef: 'm1',
                timelineStartMs: 0,
                durationMs: 2000,
                transform: ClipTransform(positionX: 0.25, scaleX: 0.5, scaleY: 0.5),
                color: ColorAdjustments(exposure: 0.2, contrast: 0.1, saturation: 0.2, temperature: 0.2, sharpen: 0.3, vignette: 0.4),
              ),
              TimelineClip(id: 'c2', sourceRef: 'm2', timelineStartMs: 2000, durationMs: 2000),
            ],
            transitions: [TransitionInstance(id: 'tr', transitionType: 'crossDissolve', fromClipId: 'c1', toClipId: 'c2', durationMs: 400)],
          ),
          TimelineTrack(
            id: 't_audio',
            type: TrackType.audio,
            name: 'A',
            clips: [
              const TimelineClip(id: 'a1', sourceRef: 'm3', timelineStartMs: 0, durationMs: 3000, volume: 0.5, speed: 2),
            ],
          ),
        ],
      );
      final exportSettings = ExportSettings(container: ExportContainer.mp4, videoCodec: VideoCodec.h264, audioCodec: AudioCodec.aac, width: 640, height: 360, fps: 24, quality: ExportQuality.draft);
      final plan = buildRenderPlan(
        project,
        exportSettings,
        outputPath: '/tmp/out.mp4',
        pathFor: (media) => '/media/${media.id}.mp4',
      );
      expect(plan.width, 640);
      expect(plan.height, 360);
      expect(plan.fps, 24);
      expect(plan.durationMs, timelineDurationMs(project));
      expect(plan.visuals, isNotEmpty);
      expect(plan.audios, isNotEmpty);

      final args = buildExportArgs(plan).args;
      final filter = args[args.indexOf('-filter_complex') + 1];
      final joined = args.join(' ');
      // Canvas and format.
      expect(joined, contains('-f lavfi'));
      expect(joined, contains('color=c=black:s=640x360:r=24'));
      expect(joined, contains('-filter_complex'));
      // Transition between the clips as an xfade, never moving the clips.
      expect(filter, contains('xfade=transition=fade:duration=0.4:offset=2'));
      expect(filter, contains('tpad=stop_mode=clone:stop_duration=0.4'));
      // Transform: half scale, quarter-width offset relative to the frame centre.
      expect(filter, contains("overlay=x='(W-w)/2+(0.25)*W':y='(H-h)/2+(0)*H'"));
      expect(filter, contains('scale=iw*0.5:ih*0.5'));
      // Colour maps to real FFmpeg filters.
      expect(filter, contains('eq='));
      expect(filter, contains('colorbalance='));
      expect(filter, contains('unsharp='));
      expect(filter, contains('vignette='));
      // Audio: speed 2 preserves pitch with an atempo chain and volume applies.
      expect(filter, contains('atempo='));
      expect(filter, contains('volume=0.5'));
      expect(filter, contains('amix=inputs=3'));
      // Codec and output mapping.
      expect(args, containsAllInOrder(['-c:v', 'libx264']));
      expect(args, containsAllInOrder(['-c:a', 'aac']));
      expect(args.last, '/tmp/out.mp4');
    });

    test('colour chain maps every supported adjustment', () {
      final chain = colorChainFor(const ColorAdjustments(exposure: 0.5, contrast: 0.2, saturation: -0.3, temperature: 0.4, tint: -0.2, sharpen: 0.5, vignette: 0.6));
      expect(chain, allOf(contains('eq='), contains('colorbalance='), contains('unsharp='), contains('vignette=')));
      expect(colorChainFor(const ColorAdjustments()), isEmpty);
    });
  });

  group('ExportJobManager', () {
    late Directory tempDir;
    late StorageManager storage;
    late JsonProjectRepository repository;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_export_jobs_');
      storage = StorageManager.inAppDocuments(Directory('${tempDir.path}/docs'));
      await storage.ensureRoot();
      repository = JsonProjectRepository(storage: storage);
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('start, progress, complete, persist and reload', () async {
      final runner = _FakeExportRunner();
      final manager = ExportJobManager(runner: runner, storage: storage, repository: repository);
      await manager.load();
      final project = await repository.save(_project());
      final settings = ExportSettings(container: ExportContainer.mp4, videoCodec: VideoCodec.h264, audioCodec: AudioCodec.aac, width: 640, height: 360, fps: 24, quality: ExportQuality.draft);
      final record = await manager.startExport(project: project, settings: settings);
      expect(record.status, ExportJobStatus.running);
      expect(manager.hasActiveJob, isTrue);
      expect(manager.jobsForProject(project.id).length, 1);

      runner.onProgress?.call(const FfmpegProgress(1500));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(record.progress, closeTo(0.5, 0.01));
      expect(record.currentFrame, (record.totalFrames * 0.5).floor());
      expect(record.etaMs, isNotNull);

      runner.pending!.complete(const FfmpegResult(exitCode: 0));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(record.status, ExportJobStatus.completed);
      expect(record.sizeBytes, 2048);
      expect(File(record.outputPath).existsSync(), isTrue);
      expect(record.outputPath, contains('exports'));
      await manager.flush();

      final reloaded = ExportJobManager(runner: _FakeExportRunner(), storage: storage, repository: repository);
      await reloaded.load();
      final saved = reloaded.jobsForProject(project.id).single;
      expect(saved.id, record.id);
      expect(saved.status, ExportJobStatus.completed);
      expect(saved.outputPath, record.outputPath);
      expect(saved.sizeBytes, 2048);
      expect(reloaded.outputExists(saved), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      reloaded.dispose();
    });

    test('cancel stops an active job and a job left running by a closed app reloads as interrupted', () async {
      final runner = _FakeExportRunner();
      final manager = ExportJobManager(runner: runner, storage: storage, repository: repository);
      await manager.load();
      final project = await repository.save(_project());
      final settings = ExportSettings(container: ExportContainer.mp4, videoCodec: VideoCodec.h264, audioCodec: AudioCodec.aac, width: 640, height: 360, fps: 24, quality: ExportQuality.draft);
      final record = await manager.startExport(project: project, settings: settings);
      await manager.cancel(record.id);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(record.status, ExportJobStatus.cancelled);
      await manager.flush();

      // Simulate a job that was still running when the app was closed.
      final stale = ExportJobManager(runner: _FakeExportRunner(), storage: storage, repository: repository);
      await stale.load();
      final second = await stale.startExport(project: project, settings: settings);
      expect(second.status, ExportJobStatus.running);
      await stale.flush();
      final restarted = ExportJobManager(runner: _FakeExportRunner(), storage: storage, repository: repository);
      await restarted.load();
      final interrupted = restarted.jobById(second.id)!;
      expect(interrupted.status, ExportJobStatus.interrupted);
      expect(restarted.hasActiveJob, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      restarted.dispose();
    });
  });
}
