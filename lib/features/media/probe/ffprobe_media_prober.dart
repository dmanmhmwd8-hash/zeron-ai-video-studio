import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_commands.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffprobe_parser.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';

/// Reads metadata with the bundled `ffprobe` executable.
///
/// Used on desktop so import works for every container ffprobe understands,
/// including the ones the pure-Dart parsers do not (MKV, WebM, AVI, WAV,
/// FLAC, ...). The probe runs ffprobe as a child process and parses its JSON.
class FfprobeMediaProber implements MediaProber {
  FfprobeMediaProber({required this.runner, this.timeout = const Duration(seconds: 30)});

  final FfmpegRunner runner;
  final Duration timeout;

  /// Convenience constructor for tests and callers that only have an
  /// executable path. Builds a [ProcessFfmpegRunner] around it.
  factory FfprobeMediaProber.fromExecutable(String executablePath, {Duration timeout = const Duration(seconds: 30)}) {
    return FfprobeMediaProber(
      runner: ProcessFfmpegRunner(ffprobeExecutable: executablePath, ffmpegExecutable: executablePath),
      timeout: timeout,
    );
  }

  @override
  Future<MediaProbeResult> probe(String filePath, MediaType type) async {
    final result = await runner.probe(probeArgs(filePath));
    if (!result.success) {
      throw Exception('ffprobe could not read "$filePath" (exit ${result.exitCode}). ${result.logTail}');
    }
    final info = parseFfprobeJson(result.output);
    final video = info.primaryVideo;
    final audio = info.primaryAudio;
    int? width;
    int? height;
    double? fps;
    String? codec;
    if (type != MediaType.audio && video != null) {
      width = video.displayWidth;
      height = video.displayHeight;
      fps = video.fps;
      codec = video.codecName;
    } else if (audio != null) {
      codec = audio.codecName;
    }
    return MediaProbeResult(
      durationMs: info.durationMs > 0 ? info.durationMs : null,
      width: width,
      height: height,
      fps: fps,
      hasAudio: info.hasAudio,
      codec: codec,
    );
  }
}

