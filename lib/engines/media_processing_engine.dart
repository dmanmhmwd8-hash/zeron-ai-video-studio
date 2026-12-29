import 'dart:typed_data';

import 'package:zeron_ai_video_studio/engines/ffmpeg/ffprobe_parser.dart';
import 'package:zeron_ai_video_studio/engines/impl/transcode_job.dart';

/// One decoded image extracted from a media file.
class ExtractedFrame {
  const ExtractedFrame({
    required this.bytes,
    required this.width,
    required this.height,
    this.isPng = false,
  });

  /// Encoded image bytes (JPEG for frames extracted by FFmpeg).
  final Uint8List bytes;

  /// Requested bounding box; the actual image fits inside it and keeps the
  /// source aspect ratio.
  final int width;
  final int height;
  final bool isPng;
}

/// Downsampled audio peaks plus the duration derived from the PCM stream.
class WaveformPeaksResult {
  const WaveformPeaksResult({
    required this.peaks,
    required this.durationMs,
    required this.sampleRate,
    required this.buckets,
  });

  /// Peak amplitude per bucket between 0 and 1.
  final List<double> peaks;
  final int durationMs;
  final int sampleRate;
  final int buckets;
}

/// What to transcode: a time range of [inputPath] into [outputPath] (MP4,
/// H.264/AAC). When [durationMs] is null the range runs to the end of the
/// source. [maxEdge] fits the picture inside a square of that size.
class TranscodeRequest {
  const TranscodeRequest({
    required this.inputPath,
    required this.outputPath,
    this.startMs = 0,
    this.durationMs,
    this.includeVideo = true,
    this.includeAudio = true,
    this.hasAudio = true,
    this.maxEdge,
    this.videoBitrateKbps,
    this.audioBitrateKbps = 128,
    this.crf = 23,
    this.preset = 'veryfast',
  });

  final String inputPath;
  final String outputPath;
  final int startMs;
  final int? durationMs;
  final bool includeVideo;
  final bool includeAudio;
  final bool hasAudio;
  final int? maxEdge;
  final int? videoBitrateKbps;
  final int? audioBitrateKbps;
  final int crf;
  final String preset;
}

/// On-device media processing behind the editor: probing, frame and
/// thumbnail extraction, waveform peaks, and transcoding.
///
/// Every method runs FFmpeg outside the UI isolate (child process on desktop,
/// native libraries on mobile); waveform peak reduction runs in its own Dart
/// isolate. Nothing here touches the network.
abstract interface class MediaProcessingEngine {
  /// Reads technical facts about [filePath] with ffprobe.
  Future<MediaProbeInfo> probe(String filePath);

  /// Extracts the frame at [timeMs], scaled to fit [width] x [height].
  Future<ExtractedFrame> extractFrame({
    required String filePath,
    required int timeMs,
    required int width,
    required int height,
  });

  /// Extracts [count] evenly spaced frames between [startMs] and [endMs].
  Future<List<ExtractedFrame>> extractThumbnailStrip({
    required String filePath,
    required int startMs,
    required int endMs,
    required int count,
    required int width,
    required int height,
  });

  /// Decodes the audio of [filePath] to a temporary PCM file, reduces it to
  /// [buckets] peaks in a background isolate and deletes the PCM file.
  Future<WaveformPeaksResult> extractWaveform({
    required String filePath,
    required int buckets,
    int sampleRate,
  });

  /// Starts a cancellable trim/transcode job and returns immediately.
  TranscodeJob startTranscode(TranscodeRequest request);

  /// Releases temporary resources.
  Future<void> dispose();
}
