import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_commands.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffprobe_parser.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/waveform_peaks.dart';
import 'package:zeron_ai_video_studio/engines/impl/transcode_job.dart';
import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';

/// [MediaProcessingEngine] backed by FFmpeg through an [FfmpegRunner].
///
/// On Android and iOS the runner is `FFmpegKitRunner` (native ffmpeg-kit
/// libraries); on desktop and in tests it is `ProcessFfmpegRunner`.
class FfmpegMediaProcessingEngine implements MediaProcessingEngine {
  FfmpegMediaProcessingEngine({
    required this.runner,
    required this.scratchDirectory,
    this.waveformSampleRate = waveformSampleRateHz,
  });

  final FfmpegRunner runner;

  /// Folder for temporary files (PCM dumps, single frames). Created on demand
  /// and cleaned after every use.
  final Directory scratchDirectory;
  final int waveformSampleRate;

  int _tempCounter = 0;

  String _tempPath(String extension) {
    _tempCounter++;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return p.join(scratchDirectory.path, 'tmp_${stamp}_$_tempCounter$extension');
  }

  Future<void> _ensureScratch() async {
    if (!await scratchDirectory.exists()) {
      await scratchDirectory.create(recursive: true);
    }
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Temporary files are best effort.
    }
  }

  Future<void> _requireFile(String path) async {
    if (!await File(path).exists()) {
      throw EngineException('media_not_found', 'Media file does not exist: $path');
    }
  }

  @override
  Future<MediaProbeInfo> probe(String filePath) async {
    await _requireFile(filePath);
    final result = await runner.probe(probeArgs(filePath));
    if (!result.success) {
      throw EngineException(
        'probe_failed',
        'ffprobe could not read "$filePath" (exit ${result.exitCode}). ${result.logTail}',
      );
    }
    return parseFfprobeJson(result.output);
  }

  @override
  Future<ExtractedFrame> extractFrame({
    required String filePath,
    required int timeMs,
    required int width,
    required int height,
  }) async {
    await _requireFile(filePath);
    await _ensureScratch();
    final outputPath = _tempPath('.jpg');
    try {
      final job = runner.start(
        frameExtractionArgs(
          inputPath: filePath,
          timeMs: timeMs,
          outputPath: outputPath,
          width: math.max(2, width),
          height: math.max(2, height),
        ),
      );
      final result = await job.result;
      final file = File(outputPath);
      if (!result.success || !await file.exists() || await file.length() == 0) {
        throw EngineException(
          'frame_extraction_failed',
          'Could not extract a frame at ${timeMs}ms from "$filePath". ${result.logTail}',
        );
      }
      final bytes = await file.readAsBytes();
      return ExtractedFrame(bytes: bytes, width: width, height: height);
    } finally {
      await _deleteQuietly(outputPath);
    }
  }

  @override
  Future<List<ExtractedFrame>> extractThumbnailStrip({
    required String filePath,
    required int startMs,
    required int endMs,
    required int count,
    required int width,
    required int height,
  }) async {
    if (count < 1) return const [];
    final safeCount = math.min(count, 64);
    final from = math.max(0, startMs);
    final to = math.max(from, endMs);
    final span = to - from;
    final frames = <ExtractedFrame>[];
    for (var i = 0; i < safeCount; i++) {
      // Sample the middle of each slice so the first and last tiles are not
      // black leader frames.
      final t = from + ((span * (i + 0.5)) / safeCount).round();
      frames.add(
        await extractFrame(
          filePath: filePath,
          timeMs: math.min(t, to),
          width: width,
          height: height,
        ),
      );
    }
    return frames;
  }

  @override
  Future<WaveformPeaksResult> extractWaveform({
    required String filePath,
    required int buckets,
    int sampleRate = waveformSampleRateHz,
  }) async {
    await _requireFile(filePath);
    await _ensureScratch();
    final safeBuckets = buckets.clamp(1, 4000);
    final safeRate = sampleRate.clamp(1000, 48000);
    final pcmPath = _tempPath('.pcm');
    try {
      final job = runner.start(
        waveformPcmArgs(inputPath: filePath, outputPath: pcmPath, sampleRate: safeRate),
      );
      final result = await job.result;
      final pcmFile = File(pcmPath);
      if (!result.success || !await pcmFile.exists() || await pcmFile.length() < 2) {
        throw EngineException(
          'waveform_failed',
          'Could not decode audio from "$filePath". ${result.logTail}',
        );
      }
      final peaks = await computeWaveformPeaksInIsolate(
        pcmPath,
        buckets: safeBuckets,
        sampleRate: safeRate,
      );
      return WaveformPeaksResult(
        peaks: peaks.peaks,
        durationMs: peaks.durationMs,
        sampleRate: safeRate,
        buckets: safeBuckets,
      );
    } finally {
      await _deleteQuietly(pcmPath);
    }
  }

  @override
  TranscodeJob startTranscode(TranscodeRequest request) {
    final job = TranscodeJob(
      inputPath: request.inputPath,
      outputPath: request.outputPath,
      startMs: request.startMs,
      durationMs: request.durationMs,
    );
    FfmpegJob? ffmpegJob;
    var cancelRequested = false;
    job.onCancel = () {
      cancelRequested = true;
      ffmpegJob?.cancel();
    };
    unawaited(_runTranscode(request, job, (started) => ffmpegJob = started, () => cancelRequested));
    return job;
  }

  Future<void> _runTranscode(
    TranscodeRequest request,
    TranscodeJob job,
    void Function(FfmpegJob job) attach,
    bool Function() isCancelRequested,
  ) async {
    final tempPath = '${request.outputPath}.part';
    try {
      await _requireFile(request.inputPath);
      final outputDir = Directory(p.dirname(request.outputPath));
      if (!await outputDir.exists()) await outputDir.create(recursive: true);
      await _deleteQuietly(tempPath);

      // Progress denominator: the requested duration, or the source duration
      // when transcoding to the end (proxy generation).
      var totalMs = request.durationMs;
      if (totalMs == null) {
        final info = await probe(request.inputPath);
        totalMs = info.durationMs > 0 ? info.durationMs : null;
      }
      if (isCancelRequested()) {
        job.finish(
          TranscodeResult(outputPath: request.outputPath, state: EngineJobState.cancelled, durationMs: request.durationMs),
        );
        return;
      }

      job.markRunning();
      final ffmpegJob = runner.start(
        trimTranscodeArgs(
          inputPath: request.inputPath,
          outputPath: tempPath,
          startMs: request.startMs,
          durationMs: request.durationMs,
          includeVideo: request.includeVideo,
          includeAudio: request.includeAudio,
          hasAudio: request.hasAudio,
          maxEdge: request.maxEdge,
          videoBitrateKbps: request.videoBitrateKbps,
          audioBitrateKbps: request.audioBitrateKbps,
          crf: request.crf,
          preset: request.preset,
        ),
        onProgress: (progress) {
          if (progress.timeMs < 0 || totalMs == null || totalMs <= 0) return;
          job.reportProgress(progress.timeMs / totalMs);
        },
      );
      attach(ffmpegJob);
      if (isCancelRequested()) ffmpegJob.cancel();

      final result = await ffmpegJob.result;
      final outputFile = File(request.outputPath);
      final cancelled = result.cancelled || isCancelRequested();

      if (cancelled) {
        await _deleteQuietly(tempPath);
        job.finish(
          TranscodeResult(outputPath: request.outputPath, state: EngineJobState.cancelled, durationMs: request.durationMs),
        );
        return;
      }
      final tempFile = File(tempPath);
      final produced = result.success && await tempFile.exists() && await tempFile.length() > 0;
      if (!produced) {
        await _deleteQuietly(tempPath);
        job.finish(
          TranscodeResult(
            outputPath: request.outputPath,
            state: EngineJobState.failed,
            durationMs: request.durationMs,
            errorCode: 'transcode_failed',
            errorMessage: 'ffmpeg exited with ${result.exitCode}. ${result.logTail}',
          ),
        );
        return;
      }
      if (await outputFile.exists()) await outputFile.delete();
      await tempFile.rename(request.outputPath);
      job.finish(
        TranscodeResult(outputPath: request.outputPath, state: EngineJobState.completed, durationMs: totalMs),
      );
    } catch (error) {
      await _deleteQuietly(tempPath);
      job.finish(
        TranscodeResult(
          outputPath: request.outputPath,
          state: isCancelRequested() ? EngineJobState.cancelled : EngineJobState.failed,
          durationMs: request.durationMs,
          errorCode: error is EngineException ? error.code : 'transcode_failed',
          errorMessage: error.toString(),
        ),
      );
    }
  }

  @override
  Future<void> dispose() async {
    // Nothing persistent is held; temporary files are removed after each use.
  }
}
