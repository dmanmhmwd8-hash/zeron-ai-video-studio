import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/audio/application/audio_filters.dart';
import 'package:zeron_ai_video_studio/features/audio/domain/audio_models.dart';

/// Before/after numbers of a real noise reduction run.
class NoiseReductionMeasurement {
  const NoiseReductionMeasurement({
    required this.before,
    required this.after,
    required this.processedPath,
  });

  final AudioStats before;

  /// Stats of the processed preview WAV (null values when the run failed).
  final AudioStats after;

  /// The processed preview WAV in the scratch folder.
  final String processedPath;

  double? get rmsDropDb {
    final a = before.rmsDb;
    final b = after.rmsDb;
    if (a == null || b == null) return null;
    return a - b;
  }

  double? get noiseFloorImprovementDb {
    final a = before.noiseFloorDb;
    final b = after.noiseFloorDb;
    if (a == null || b == null) return null;
    return a - b;
  }
}

/// Runs real FFmpeg measurements and renders the processed preview WAV.
class AudioMeasureService {
  AudioMeasureService({required this.runner, required this.scratchDirectory});

  final FfmpegRunner runner;
  final Directory scratchDirectory;
  int _counter = 0;

  Future<AudioStats> measure(String inputPath) async {
    final job = runner.start(astatsMeasureArgs(inputPath));
    final result = await job.result;
    if (!result.success) {
      throw EngineException(
        'audio_measure_failed',
        'FFmpeg could not measure the audio: ${result.logTail}',
      );
    }
    return parseAstats(result.logs);
  }

  Future<double?> integratedLoudness(String inputPath) async {
    final job = runner.start(ebur128MeasureArgs(inputPath));
    final result = await job.result;
    if (!result.success) return null;
    return parseIntegratedLufs(result.logs);
  }

  /// Renders [inputPath] through the audio processing chain to a WAV in the
  /// scratch folder and returns its path.
  Future<String> renderProcessed({
    required String inputPath,
    required AudioProcessSettings settings,
    int durationMs = 0,
    double gain = 1,
  }) async {
    await scratchDirectory.create(recursive: true);
    final output = p.join(
      scratchDirectory.path,
      'audio_preview_${DateTime.now().microsecondsSinceEpoch}_${++_counter}.wav',
    );
    final job = runner.start(
      audioProcessWavArgs(inputPath: inputPath, outputPath: output, settings: settings, durationMs: durationMs, gain: gain),
    );
    final result = await job.result;
    if (!result.success || !File(output).existsSync()) {
      throw EngineException(
        'audio_process_failed',
        'FFmpeg could not process the audio: ${result.logTail}',
      );
    }
    return output;
  }

  /// Measures [inputPath], processes it with the noise reduction chain and
  /// measures the result. Both numbers come from FFmpeg `astats`.
  Future<NoiseReductionMeasurement> compareNoiseReduction({
    required String inputPath,
    required NoiseReductionSettings settings,
    int durationMs = 0,
  }) async {
    final before = await measure(inputPath);
    final processed = await renderProcessed(
      inputPath: inputPath,
      settings: AudioProcessSettings(noiseReduction: settings),
      durationMs: durationMs,
    );
    final after = await measure(processed);
    return NoiseReductionMeasurement(before: before, after: after, processedPath: processed);
  }
}
