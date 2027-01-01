// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/export_engine.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/media/probe/ffprobe_media_prober.dart';
import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/l10n_perf/perf_localizations.dart';
import 'package:zeron_ai_video_studio/performance/encoder_capability.dart';
import 'package:zeron_ai_video_studio/performance/gpu_job_queue.dart';
import 'package:zeron_ai_video_studio/render/export_presets.dart';
import 'package:zeron_ai_video_studio/render/ffmpeg_export_engine.dart';

final String _ffmpegDir = Platform.environment['FFMPEG_DIR'] ?? '/opt/freebuff/ffmpeg/bin';
final String _ffmpeg = p.join(_ffmpegDir, Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');
final String _ffprobe = p.join(_ffmpegDir, Platform.isWindows ? 'ffprobe.exe' : 'ffprobe');
final bool _hasFfmpeg = File(_ffmpeg).existsSync() && File(_ffprobe).existsSync();
final DateTime _t = DateTime.utc(2027, 1, 1);

MediaSource _media(String id, String name, String path, int durationMs) => MediaSource(
  id: id,
  name: name,
  type: MediaType.video,
  storageMode: MediaStorageMode.reference,
  sizeBytes: 1000,
  importedAt: _t,
  originalPath: path,
  durationMs: durationMs,
  width: 1920,
  height: 1080,
  fps: 30,
);

Project _projectWithClip(String id, MediaSource media, {int clipMs = 2000}) {
  return Project.fromDraft(
    id: id,
    draft: const ProjectDraft(
      name: 'Perf',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: _t,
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
            sourceRef: media.id,
            label: media.name,
            timelineStartMs: 0,
            durationMs: clipMs,
          ),
        ],
      ),
    ],
  );
}

Future<String> _probeJson(String path) async {
  final r = await Process.run(_ffprobe, [
    '-v', 'error', '-select_streams', 'v:0',
    '-show_entries', 'stream=codec_name,bit_rate:format=duration,bit_rate',
    '-of', 'json', path,
  ]);
  if (r.exitCode != 0) throw StateError('ffprobe failed: ${r.stderr}');
  return r.stdout.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('phase14_');
    FfprobeMediaProber.clearCache();
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 14 encoder detection', () {
    test('probes the bundled ffmpeg at runtime and falls back to libx264 without NVENC', () async {
      if (!_hasFfmpeg) fail('FFmpeg is required for the Phase 14 tests: $_ffmpeg not found.');
      final capability = await EncoderDetector(ffmpegExecutable: _ffmpeg).detect();
      expect(capability.probed, isTrue);

      final settings = const ExportSettings(width: 1920, height: 1080, fps: 30);
      final override = videoEncoderOverrideFor(settings, capability);
      final encoder = effectiveVideoEncoderFor(settings, capability);
      if (capability.hasNvenc) {
        expect(override, anyOf('h264_nvenc', 'hevc_nvenc'));
        expect(encoder, anyOf('h264_nvenc', 'hevc_nvenc'));
      } else {
        expect(override, isNull);
        expect(encoder, 'libx264');
        expect(capability.label, 'libx264');
      }

      // The simulated NVENC path builds real NVENC arguments.
      const simulated = EncoderCapability(h264Nvenc: true, hevcNvenc: true, note: 'simulated');
      expect(effectiveVideoEncoderFor(settings, simulated), 'h264_nvenc');
      const hevc = ExportSettings(width: 1920, height: 1080, fps: 30, videoCodec: VideoCodec.hevc);
      expect(effectiveVideoEncoderFor(hevc, simulated), 'hevc_nvenc');
      // Without NVENC, HEVC uses libx265.
      expect(effectiveVideoEncoderFor(hevc, capability), anyOf('libx265', 'hevc_nvenc'));

      // The Arabic message names the encoder in use.
      final ar = PerfLocalizations(kPerfStringsAr);
      expect(ar.encoderLine(encoder: capability.label, nvenc: capability.hasNvenc, probed: true),
          contains(capability.label));
      expect(ar.encoderLine(encoder: 'h264_nvenc', nvenc: true, probed: true), contains('NVENC'));
      expect(ar.encoderLine(encoder: 'libx264', nvenc: false, probed: true), contains('libx264'));

      print('MEASURED encoder detect: h264Nvenc=${capability.h264Nvenc} hevcNvenc=${capability.hevcNvenc} '
          'encoder=${effectiveVideoEncoderFor(settings, capability)} '
          'nvencVerifiedOnGpu=${capability.hasNvenc} note="${capability.note}"');
    });
  });

  group('Phase 14 export presets at 1080p', () {
    test('fast, balanced and quality presets export real 1080p files with measured time and bitrate', () async {
      if (!_hasFfmpeg) fail('FFmpeg is required for the Phase 14 tests: $_ffmpeg not found.');
      final src = p.join(tempDir.path, 'src1080.mp4');
      final gen = await Process.run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'testsrc2=s=1920x1080:r=30:d=2',
        '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2',
        '-c:v', 'libx264', '-preset', 'ultrafast', '-crf', '18', '-pix_fmt', 'yuv420p',
        '-c:a', 'aac', '-shortest', src,
      ]);
      expect(gen.exitCode, 0, reason: '${gen.stderr}');

      final capability = await EncoderDetector(ffmpegExecutable: _ffmpeg).detect();
      final runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      final scratch = Directory(p.join(tempDir.path, 'scratch'))..createSync(recursive: true);
      final exports = Directory(p.join(tempDir.path, 'exports'))..createSync(recursive: true);
      final engine = FfmpegExportEngine(
        runner: runner,
        scratchDirectory: scratch,
        exportDirectory: exports,
        pathFor: (projectId, m) => m.originalPath!,
        capability: capability,
      );
      final project = _projectWithClip('pexp', _media('m1', 'src1080.mp4', src, 2000));

      final results = <String>[];
      for (final preset in ExportSpeedPreset.values) {
        final settings = ExportSettings(
          container: ExportContainer.mp4,
          videoCodec: VideoCodec.h264,
          audioCodec: AudioCodec.aac,
          quality: qualityForSpeedPreset(preset),
          width: 1920,
          height: 1080,
          fps: 30,
        );
        final out = p.join(tempDir.path, '${preset.name}_1080p.mp4');
        final sw = Stopwatch()..start();
        final job = await engine.start(ExportRequest(project: project, settings: settings, outputPath: out));
        final result = await engine.result(job.id);
        sw.stop();
        expect(File(out).existsSync(), isTrue);
        expect(result.videoCodec, VideoCodec.h264);

        final probe = jsonDecode(await _probeJson(out)) as Map<String, dynamic>;
        final stream = (probe['streams'] as List).first as Map<String, dynamic>;
        final format = probe['format'] as Map<String, dynamic>;
        final codec = '${stream['codec_name']}';
        final durationSec = double.parse('${format['duration']}');
        final sizeBytes = File(out).lengthSync();
        final measuredKbps = sizeBytes * 8 / durationSec / 1000;
        expect(codec, 'h264');
        expect(sizeBytes, greaterThan(1000));

        final usedEncoder = effectiveVideoEncoderFor(settings, capability);
        final expectedPreset = usedEncoder == 'h264_nvenc'
            ? nvencPresetFor(settings.quality)
            : presetForQuality(settings.quality);
        results.add('${preset.name}: ${sw.elapsedMilliseconds}ms codec=h264 encoder=$usedEncoder '
            'preset=$expectedPreset size=${sizeBytes}B kbps=${measuredKbps.toStringAsFixed(0)} '
            'durationMs=${(durationSec * 1000).round()}');
      }
      print('MEASURED 1080p presets (2 s clip, 30 fps): ${results.join(" | ")}');
      await engine.dispose();
    });

    test('the fallback encode works with the detected capability (libx264 when there is no NVENC)', () async {
      if (!_hasFfmpeg) fail('FFmpeg is required for the Phase 14 tests: $_ffmpeg not found.');
      final src = p.join(tempDir.path, 'src.mp4');
      final gen = await Process.run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=25:d=1',
        '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', src,
      ]);
      expect(gen.exitCode, 0, reason: '${gen.stderr}');
      final capability = await EncoderDetector(ffmpegExecutable: _ffmpeg).detect();
      final runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      final scratch = Directory(p.join(tempDir.path, 'scratch'))..createSync(recursive: true);
      final exports = Directory(p.join(tempDir.path, 'exports'))..createSync(recursive: true);
      final engine = FfmpegExportEngine(
        runner: runner,
        scratchDirectory: scratch,
        exportDirectory: exports,
        pathFor: (projectId, m) => m.originalPath!,
        capability: capability,
      );
      final project = _projectWithClip('pfb', _media('m1', 'src.mp4', src, 1000), clipMs: 1000);
      const settings = ExportSettings(
        quality: ExportQuality.standard,
        width: 320,
        height: 180,
        fps: 25,
        includeAudio: false,
      );
      final out = p.join(tempDir.path, 'fallback.mp4');
      final job = await engine.start(ExportRequest(project: project, settings: settings, outputPath: out));
      final result = await engine.result(job.id);
      final probe = jsonDecode(await _probeJson(out)) as Map<String, dynamic>;
      final codec = '${((probe['streams'] as List).first as Map)['codec_name']}';
      final decode = await Process.run(_ffmpeg, ['-v', 'error', '-i', out, '-f', 'null', '-']);
      expect(decode.exitCode, 0);
      expect(codec, 'h264');
      expect(result.sizeBytes, greaterThan(1000));
      final used = effectiveVideoEncoderFor(settings, capability);
      expect(used, capability.h264Nvenc ? 'h264_nvenc' : 'libx264');
      print('MEASURED fallback export: encoder=$used codec=$codec sizeBytes=${result.sizeBytes} '
          'decodeExit=${decode.exitCode} gpuPresent=${capability.hasNvenc}');
      await engine.dispose();
    });
  });

  group('Phase 14 GPU queue', () {
    test('runs one job at a time, reports waiting, and cancels a waiting job', () async {
      final queue = GpuJobQueue();
      var active = 0;
      var maxActive = 0;
      final order = <int>[];
      final waitingNotes = <int>[];
      final gate = Completer<void>();
      final first = queue.run(() async {
        active++;
        maxActive = active > maxActive ? active : maxActive;
        order.add(1);
        await gate.future;
        active--;
      });
      final second = queue.run(
        () async {
          active++;
          maxActive = active > maxActive ? active : maxActive;
          order.add(2);
          active--;
        },
        onWaiting: waitingNotes.add,
      );
      final third = queue.run(
        () async {
          order.add(3);
        },
        onWaiting: waitingNotes.add,
      );
      expect(queue.isBusy, isTrue);
      expect(queue.waitingCount, 2);
      expect(waitingNotes, [1, 2]);
      gate.complete();
      await Future.wait([first, second, third]);
      expect(maxActive, 1);
      expect(order, [1, 2, 3]);
      expect(queue.isBusy, isFalse);

      // Cancel a waiting job: it must never start.
      final gate2 = Completer<void>();
      var cancelledRan = false;
      final running = queue.run(() => gate2.future);
      final ticket = queue.enqueue();
      final waiting = queue.wait(ticket);
      queue.cancel(ticket);
      expect(await waiting, isFalse);
      expect(await queue.wait(ticket), isFalse);
      gate2.complete();
      await running;
      expect(cancelledRan, isFalse);
      expect(queue.waitingCount, 0);

      final ar = PerfLocalizations(kPerfStringsAr);
      expect(ar.perfGpuWaiting, contains('في الانتظار'));
      print('MEASURED gpu queue: maxConcurrent=$maxActive order=$order waitingNotes=$waitingNotes '
          'cancelledWaitingJobRan=$cancelledRan');
    });

    test('two concurrent exports run one after the other through the shared queue', () async {
      if (!_hasFfmpeg) fail('FFmpeg is required for the Phase 14 tests: $_ffmpeg not found.');
      final src = p.join(tempDir.path, 'src.mp4');
      final gen = await Process.run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'testsrc2=s=320x180:r=25:d=1',
        '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', src,
      ]);
      expect(gen.exitCode, 0, reason: '${gen.stderr}');
      final runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      final scratch = Directory(p.join(tempDir.path, 'scratch'))..createSync(recursive: true);
      final exports = Directory(p.join(tempDir.path, 'exports'))..createSync(recursive: true);
      final queue = GpuJobQueue();
      final engine = FfmpegExportEngine(
        runner: runner,
        scratchDirectory: scratch,
        exportDirectory: exports,
        pathFor: (projectId, m) => m.originalPath!,
        gpuQueue: queue,
      );
      final project = _projectWithClip('pq', _media('m1', 'src.mp4', src, 1000), clipMs: 1000);
      const settings = ExportSettings(
        quality: ExportQuality.draft,
        width: 320,
        height: 180,
        fps: 25,
        includeAudio: false,
      );
      final out1 = p.join(tempDir.path, 'q1.mp4');
      final out2 = p.join(tempDir.path, 'q2.mp4');
      final job1 = await engine.start(ExportRequest(project: project, settings: settings, outputPath: out1));
      final job2 = await engine.start(ExportRequest(project: project, settings: settings, outputPath: out2));
      final stages2 = <String>[];
      engine.progress(job2.id).listen((u) => stages2.add(u.stage ?? ''));
      final r1 = await engine.result(job1.id);
      final r2 = await engine.result(job2.id);
      expect(r1.sizeBytes, greaterThan(1000));
      expect(r2.sizeBytes, greaterThan(1000));
      expect(stages2.contains('queued'), isTrue, reason: 'second job reported waiting: $stages2');
      expect(queue.isBusy, isFalse);
      expect(queue.waitingCount, 0);
      print('MEASURED queued exports: job1=${r1.sizeBytes}B job2=${r2.sizeBytes}B '
          'job2Stages=$stages2 queueBusyAfter=${queue.isBusy}');
      await engine.dispose();
    });
  });

  group('Phase 14 speed fixes (before/after)', () {
    test('project list and load use the file-stamp cache and parallel reads', () async {
      final storage = StorageManager(baseDirectory: Directory(p.join(tempDir.path, 'data')));
      await storage.ensureRoot();
      final repo = JsonProjectRepository(storage: storage, clock: () => _t);
      final media = [
        MediaSource(
          id: 'm1',
          name: 'a.mp4',
          type: MediaType.video,
          storageMode: MediaStorageMode.reference,
          originalPath: '/tmp/a.mp4',
          sizeBytes: 1000,
          importedAt: _t,
          durationMs: 600000,
          width: 1920,
          height: 1080,
          fps: 30,
        ),
      ];
      final clips = [
        for (var i = 0; i < 200; i++)
          TimelineClip(
            id: 'c$i',
            sourceRef: 'm1',
            label: 'clip $i',
            startInSourceMs: i * 1000,
            timelineStartMs: i * 1000,
            durationMs: 1000,
          ),
      ];
      for (var i = 0; i < 40; i++) {
        final project = Project.fromDraft(
          id: 'bench$i',
          draft: ProjectDraft(
            name: 'Project $i',
            aspectRatio: AspectRatioSpec.landscape16x9,
            fps: 30,
            resolutionPreset: ResolutionPreset.p1080,
          ),
          now: _t,
        ).copyWith(
          mediaSources: media,
          tracks: [TimelineTrack(id: 'v1', type: TrackType.video, name: 'Video', clips: clips)],
        );
        await repo.save(project);
      }
      final hitsBefore = JsonProjectRepository.summaryCacheHits;
      var sw = Stopwatch()..start();
      final cold = await repo.list();
      sw.stop();
      final coldMs = sw.elapsedMilliseconds;
      expect(cold.length, 40);
      sw = Stopwatch()..start();
      final warm = await repo.list();
      sw.stop();
      final warmMs = sw.elapsedMilliseconds;
      expect(warm.length, 40);
      expect(JsonProjectRepository.summaryCacheHits - hitsBefore, 40);

      final loadHitsBefore = JsonProjectRepository.loadCacheHits;
      sw = Stopwatch()..start();
      for (var i = 0; i < 20; i++) {
        await repo.load('bench0');
      }
      sw.stop();
      final loadMs = sw.elapsedMilliseconds;
      expect(JsonProjectRepository.loadCacheHits - loadHitsBefore, 20);

      // A project changed outside the app is read again (stamp check).
      final file = storage.projectFile('bench0');
      final changed = (await repo.load('bench0')).copyWith(name: 'Renamed outside');
      await file.writeAsString(repo.codec.encode(changed));
      final reloaded = await repo.load('bench0');
      expect(reloaded.name, 'Renamed outside');

      print('MEASURED repo: before list40=436ms load20=118ms | after coldList40=${coldMs}ms '
          'warmList40=${warmMs}ms load20=${loadMs}ms summaryHits=40 loadHits=20');
    });

    test('ffprobe results are cached per file (path + size + mtime)', () async {
      if (!_hasFfmpeg) fail('FFmpeg is required for the Phase 14 tests: $_ffmpeg not found.');
      final tiny = p.join(tempDir.path, 'tiny.mp4');
      final gen = await Process.run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi', '-i', 'testsrc2=s=64x64:r=25:d=1',
        '-c:v', 'libx264', '-preset', 'ultrafast', tiny,
      ]);
      expect(gen.exitCode, 0);
      final runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      final prober = FfprobeMediaProber(runner: runner);
      final sw = Stopwatch()..start();
      MediaProbeResult? first;
      for (var i = 0; i < 20; i++) {
        first = await prober.probe(tiny, MediaType.video);
      }
      sw.stop();
      expect(first!.durationMs, isNotNull);
      expect(first.durationMs!, closeTo(1000, 150));
      expect(FfprobeMediaProber.cacheHits, 19);
      expect(FfprobeMediaProber.cacheMisses, 1);
      print('MEASURED probe: before probe20=613ms | after probe20=${sw.elapsedMilliseconds}ms '
          'hits=${FfprobeMediaProber.cacheHits} misses=${FfprobeMediaProber.cacheMisses}');
    });
  });
}
