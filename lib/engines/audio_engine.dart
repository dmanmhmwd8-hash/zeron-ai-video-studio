import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// Normalized waveform peaks for drawing an audio clip.
class AudioWaveform {
  const AudioWaveform({
    required this.mediaId,
    required this.durationMs,
    required this.peaks,
    required this.sampleRate,
  });

  final String mediaId;
  final int durationMs;

  /// Peak amplitude per bucket, each value between 0 and 1.
  final List<double> peaks;
  final int sampleRate;
}

/// Loudness at one point of the timeline.
class AudioLevels {
  const AudioLevels({
    required this.peakDb,
    required this.rmsDb,
    this.isClipping = false,
  });

  final double peakDb;
  final double rmsDb;
  final bool isClipping;
}

/// PCM audio produced by a mixdown, ready for the encoder.
class AudioMixdown {
  const AudioMixdown({
    required this.pcm16Bytes,
    required this.sampleRate,
    required this.channels,
    required this.startMs,
    required this.durationMs,
  });

  /// Interleaved signed 16-bit little-endian samples.
  final List<int> pcm16Bytes;
  final int sampleRate;
  final int channels;
  final int startMs;
  final int durationMs;
}

/// Waveforms, levels, mixing, fades and loudness for audio tracks.
///
/// Phase 1 defines the contract only. The real mixer arrives with the FFmpeg
/// audio engine in a later phase.
abstract interface class AudioEngine {
  /// Opens the project's audio sources and prepares the mixer graph.
  Future<void> prepare(Project project);

  /// Computes waveform peaks for one audio (or video) source.
  Future<AudioWaveform> loadWaveform({
    required String mediaId,
    required String filePath,
    int buckets = 300,
  });

  /// Meter values at [timelineMs], used in the audio mixer.
  Future<AudioLevels> levelsAt(Project project, int timelineMs);

  /// Mixes `[startMs, endMs)` to PCM 16-bit using the project's audio
  /// settings and the enabled audio and video clips.
  Future<AudioMixdown> mixdown(
    Project project, {
    required int startMs,
    required int endMs,
  });

  /// Releases decoders and native buffers.
  Future<void> release();
}
