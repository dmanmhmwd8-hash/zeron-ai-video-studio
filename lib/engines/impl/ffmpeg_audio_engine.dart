import 'package:zeron_ai_video_studio/engines/audio_engine.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// [AudioEngine] over FFmpeg PCM decoding.
///
/// Implemented in Phase 2: [loadWaveform] (FFmpeg decodes to a temporary PCM
/// file, peaks are reduced in a background isolate).
///
/// Not implemented yet: [levelsAt] and [mixdown] throw
/// [EngineException] with code `not_implemented`. Audio mixing and metering
/// belong to the export phase; nothing in the UI presents them as working.
class FfmpegAudioEngine implements AudioEngine {
  FfmpegAudioEngine({required this.processing, this.sampleRate = 4000});

  final MediaProcessingEngine processing;
  final int sampleRate;

  @override
  Future<void> prepare(Project project) async {
    // Sources are resolved per call; no persistent native graph yet.
  }

  @override
  Future<AudioWaveform> loadWaveform({
    required String mediaId,
    required String filePath,
    int buckets = 300,
  }) async {
    final result = await processing.extractWaveform(
      filePath: filePath,
      buckets: buckets,
      sampleRate: sampleRate,
    );
    return AudioWaveform(
      mediaId: mediaId,
      durationMs: result.durationMs,
      peaks: result.peaks,
      sampleRate: result.sampleRate,
    );
  }

  @override
  Future<AudioLevels> levelsAt(Project project, int timelineMs) async {
    throw const EngineException(
      'not_implemented',
      'Audio metering (levelsAt) is not implemented in Phase 2.',
    );
  }

  @override
  Future<AudioMixdown> mixdown(
    Project project, {
    required int startMs,
    required int endMs,
  }) async {
    throw const EngineException(
      'not_implemented',
      'Audio mixdown is not implemented in Phase 2.',
    );
  }

  @override
  Future<void> release() async {}
}
