import 'dart:io';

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
  FfprobeMediaProber({
    required this.runner,
    this.timeout = const Duration(seconds: 30),
    this.cache = true,
  });

  final FfmpegRunner runner;
  final Duration timeout;

  /// Phase 14: reuse probe results for the same file (path + size + mtime).
  /// Each ffprobe run is a child process; the media library and the editor
  /// probe the same file again and again.
  final bool cache;

  static final Map<String, MediaProbeResult> _cache = {};
  static const int _cacheLimit = 64;

  /// Measured cache counters (tests print them).
  static int cacheHits = 0;
  static int cacheMisses = 0;

  static void clearCache() {
    _cache.clear();
    cacheHits = 0;
    cacheMisses = 0;
  }

  static String? _keyFor(String filePath, MediaType type) {
    try {
      final stat = File(filePath).statSync();
      return '$filePath|${stat.size}|${stat.modified.millisecondsSinceEpoch}|${type.name}';
    } catch (_) {
      return null;
    }
  }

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
    final key = cache ? _keyFor(filePath, type) : null;
    if (key != null) {
      final hit = _cache[key];
      if (hit != null) {
        cacheHits++;
        return hit;
      }
    }
    cacheMisses++;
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
    final probed = MediaProbeResult(
      durationMs: info.durationMs > 0 ? info.durationMs : null,
      width: width,
      height: height,
      fps: fps,
      hasAudio: info.hasAudio,
      codec: codec,
    );
    if (key != null) {
      if (_cache.length >= _cacheLimit) _cache.remove(_cache.keys.first);
      _cache[key] = probed;
    }
    return probed;
  }
}
