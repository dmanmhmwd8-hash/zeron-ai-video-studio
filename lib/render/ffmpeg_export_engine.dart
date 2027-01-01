import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/export_engine.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/ass_writer.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/performance/encoder_capability.dart';
import 'package:zeron_ai_video_studio/performance/gpu_job_queue.dart';
import 'package:zeron_ai_video_studio/render/export_presets.dart';
import 'package:zeron_ai_video_studio/render/filter_graph.dart';
import 'package:zeron_ai_video_studio/render/render_plan.dart';
import 'package:zeron_ai_video_studio/render/text_rasterizer.dart';

class _RunningExport {
  _RunningExport({
    required this.id,
    required this.request,
    required this.plan,
    required this.finalPath,
    required this.partPath,
    required this.progress,
    required this.completer,
  });

  final String id;
  final ExportRequest request;
  final RenderPlan plan;
  final String finalPath;
  final String partPath;
  final StreamController<EngineJobProgress> progress;
  final Completer<ExportResult> completer;
  FfmpegJob? job;
  GpuQueueTicket? ticket;
  bool cancelRequested = false;
  bool finished = false;
  double lastFraction = 0;
  List<String> warnings = const [];
}

/// Real export engine: turns a [RenderPlan] into FFmpeg arguments
/// ([buildExportArgs]) and runs them through an [FfmpegRunner] (the native
/// ffmpeg-kit libraries on Android/iOS, the ffmpeg executable on desktop).
///
/// Output is written to `<file>.part` and renamed when FFmpeg exits with 0, so
/// a cancelled or failed export never leaves a broken file under the final
/// name. Progress comes only from FFmpeg's `-progress` timestamps; when FFmpeg
/// has not reported a timestamp yet the fraction is 0 with stage `prepare`.
class FfmpegExportEngine implements ExportEngine {
  FfmpegExportEngine({
    required this.runner,
    required this.scratchDirectory,
    required this.exportDirectory,
    required this.pathFor,
    this.rasterizeText = rasterizeTextLayerPng,
    GpuJobQueue? gpuQueue,
    this.capability = EncoderCapability.cpuOnly,
  }) : _queue = gpuQueue ?? GpuJobQueue();

  final FfmpegRunner runner;
  final Directory scratchDirectory;
  final Directory exportDirectory;

  /// Resolves the file of a media source of a project.
  final String? Function(String projectId, MediaSource media) pathFor;
  final TextRasterizer rasterizeText;

  /// What encoders this machine really supports (set after the runtime probe).
  EncoderCapability capability;

  final GpuJobQueue _queue;
  final Map<String, _RunningExport> _jobs = {};
  int _sequence = 0;

  @override
  Future<ExportJob> start(ExportRequest request) async {
    final settings = request.settings;
    final support = exportSupportFor(settings);
    if (!support.supported) {
      throw EngineException(
        'unsupported_export',
        support.reason ?? 'Unsupported export settings.',
      );
    }
    final errors = validateExportSettings(settings);
    if (errors.isNotEmpty) {
      throw EngineException(
        'invalid_export',
        'Invalid export settings: ${errors.join(', ')}',
      );
    }
    if (request.range != null) {
      throw const EngineException(
        'range_not_supported',
        'Partial range export is not available yet. Export the whole timeline.',
      );
    }
    final id = 'exp_${DateTime.now().microsecondsSinceEpoch}_${++_sequence}';
    final finalPath =
        request.outputPath ??
        p.join(
          exportDirectory.path,
          exportFileNameFor(request.project.name, support.extension),
        );
    final partPath = '$finalPath.part';
    final plan = buildRenderPlan(
      request.project,
      settings,
      outputPath: partPath,
      pathFor: (media) => pathFor(request.project.id, media),
    );
    await Directory(p.dirname(finalPath)).create(recursive: true);
    await scratchDirectory.create(recursive: true);

    // Subtitle burn-in: generate the .ass file from the subtitle clips and
    // their styles. When the project has cues and burn-in is on, libass draws
    // them (including karaoke) instead of PNG overlays.
    final subtitleCues = readSubtitleCues(request.project);
    String? subtitleAssPath;
    if (subtitleCues.isNotEmpty && subtitleBurnInEnabled(request.project)) {
      final ass = buildProjectAss(
        request.project,
        subtitleCues,
        width: plan.width,
        height: plan.height,
        title: request.project.name,
      );
      final assFile = File(p.join(scratchDirectory.path, '${id}_subtitles.ass'));
      await assFile.writeAsString(ass);
      subtitleAssPath = assFile.path;
    }

    // Rasterize text and subtitle layers with the Flutter text engine.
    final overlay = <String, String>{};
    final warnings = <String>[];
    for (final layer in plan.visuals) {
      if (layer.kind != PlanVisualKind.text) continue;
      if (layer.isSubtitle && subtitleAssPath != null) continue;
      try {
        final bytes = await rasterizeText(layer, plan.width, plan.height);
        final file = File(
          p.join(scratchDirectory.path, '${id}_${layer.clipId}.png'),
        );
        await file.writeAsBytes(bytes);
        overlay[layer.clipId] = file.path;
      } catch (error) {
        warnings.add('Text clip ${layer.clipId} could not be rendered: $error');
      }
    }

    final built = buildExportArgs(
      plan,
      overlayImages: overlay,
      subtitleAssPath: subtitleAssPath,
      videoEncoderOverride: videoEncoderOverrideFor(settings, capability),
    );
    warnings.addAll(built.warnings);

    final running = _RunningExport(
      id: id,
      request: request,
      plan: plan,
      finalPath: finalPath,
      partPath: partPath,
      progress: StreamController<EngineJobProgress>(),
      completer: Completer<ExportResult>(),
    )..warnings = warnings;
    _jobs[id] = running;

    final started = DateTime.now();
    running.progress.add(
      EngineJobProgress(
        state: EngineJobState.running,
        fraction: 0,
        stage: 'prepare',
      ),
    );
    running.ticket = _queue.enqueue(
      onWaiting: (ahead) {
        if (running.finished || running.cancelRequested) return;
        running.progress.add(
          EngineJobProgress(
            state: EngineJobState.running,
            fraction: 0,
            stage: 'queued',
            message: 'waiting for the running GPU job',
          ),
        );
      },
    );
    unawaited(_launch(running, built, started));
    return ExportJob(id: id, request: request);
  }

  /// Waits for the single GPU job slot, then starts FFmpeg.
  Future<void> _launch(_RunningExport running, ExportArgs built, DateTime started) async {
    final ticket = running.ticket!;
    var granted = _queue.isGranted(ticket);
    if (!granted) {
      granted = await _queue.wait(ticket);
    }
    if (!granted || running.cancelRequested || running.finished) {
      if (running.finished) return;
      running.finished = true;
      running.progress.add(
        const EngineJobProgress(state: EngineJobState.cancelled, fraction: null, stage: 'cancelled'),
      );
      unawaited(running.progress.close());
      running.completer.completeError(
        const EngineException('cancelled', 'The export was cancelled.'),
      );
      return;
    }
    try {
      final plan = running.plan;
      final job = runner.start(
        built.args,
        onProgress: (progress) {
          if (running.finished) return;
          final total = plan.durationMs;
          if (progress.timeMs <= 0 || total <= 0) return;
          final fraction = (progress.timeMs / total).clamp(0.0, 1.0).toDouble();
          if (fraction <= running.lastFraction) return;
          running.lastFraction = fraction;
          final elapsed = DateTime.now().difference(started).inMilliseconds;
          final eta = fraction > 0.01
              ? (elapsed / fraction * (1 - fraction)).round()
              : null;
          running.progress.add(
            EngineJobProgress(
              state: EngineJobState.running,
              fraction: fraction,
              stage: 'encode',
              etaMs: eta,
            ),
          );
        },
      );
      running.job = job;
      if (running.cancelRequested) job.cancel();
      await _finish(running, job);
    } finally {
      _queue.release(ticket);
    }
  }

  Future<void> _finish(_RunningExport running, FfmpegJob job) async {
    final result = await job.result;
    if (running.finished) return;
    running.finished = true;
    final partFile = File(running.partPath);
    Future<void> deletePart() async {
      try {
        if (await partFile.exists()) await partFile.delete();
      } catch (_) {
        // Best effort cleanup.
      }
    }

    if (running.cancelRequested || result.cancelled) {
      await deletePart();
      running.progress.add(
        const EngineJobProgress(
          state: EngineJobState.cancelled,
          fraction: null,
          stage: 'cancelled',
        ),
      );
      unawaited(running.progress.close());
      running.completer.completeError(
        const EngineException('cancelled', 'The export was cancelled.'),
      );
      return;
    }
    if (!result.success) {
      await deletePart();
      final message = result.logTail.isEmpty
          ? 'FFmpeg exited with code ${result.exitCode}.'
          : result.logTail;
      running.progress.add(
        EngineJobProgress(
          state: EngineJobState.failed,
          fraction: null,
          stage: 'failed',
          message: message,
        ),
      );
      unawaited(running.progress.close());
      running.completer.completeError(
        EngineException('export_failed', message),
      );
      return;
    }
    final finalFile = File(running.finalPath);
    try {
      if (await finalFile.exists()) await finalFile.delete();
      await partFile.rename(running.finalPath);
    } catch (error) {
      await deletePart();
      running.progress.add(
        EngineJobProgress(
          state: EngineJobState.failed,
          fraction: null,
          stage: 'failed',
          message: '$error',
        ),
      );
      unawaited(running.progress.close());
      running.completer.completeError(
        EngineException(
          'export_failed',
          'Could not move the exported file: $error',
        ),
      );
      return;
    }
    final size = await finalFile.length();
    final settings = running.request.settings;
    final exportResult = ExportResult(
      jobId: running.id,
      outputPath: running.finalPath,
      sizeBytes: size,
      durationMs: running.plan.durationMs,
      container: settings.container,
      videoCodec: settings.videoCodec,
      audioCodec: settings.audioCodec,
    );
    running.progress.add(
      const EngineJobProgress(
        state: EngineJobState.completed,
        fraction: 1,
        stage: 'done',
      ),
    );
    unawaited(running.progress.close());
    running.completer.complete(exportResult);
  }

  /// Notes about parts of [jobId] that were skipped or simplified.
  List<String> warningsFor(String jobId) => _jobs[jobId]?.warnings ?? const [];

  @override
  Stream<EngineJobProgress> progress(String jobId) {
    final job = _jobs[jobId];
    if (job == null) return const Stream<EngineJobProgress>.empty();
    return job.progress.stream;
  }

  @override
  Future<ExportResult> result(String jobId) {
    final job = _jobs[jobId];
    if (job == null) {
      return Future<ExportResult>.error(
        const EngineException('unknown_job', 'No export job with that id.'),
      );
    }
    return job.completer.future;
  }

  @override
  Future<void> cancel(String jobId) async {
    final job = _jobs[jobId];
    if (job == null || job.finished) return;
    job.cancelRequested = true;
    final ticket = job.ticket;
    if (ticket != null) _queue.cancel(ticket);
    job.job?.cancel();
  }

  @override
  Future<void> dispose() async {
    for (final job in _jobs.values) {
      if (!job.finished) {
        job.cancelRequested = true;
        job.job?.cancel();
      }
    }
  }
}
