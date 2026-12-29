/// Result of one ffmpeg or ffprobe execution.
class FfmpegResult {
  const FfmpegResult({
    required this.exitCode,
    this.output = '',
    this.logs = '',
    this.cancelled = false,
  });

  /// Process exit code, or null when the tool did not start.
  final int? exitCode;

  /// Standard output (ffprobe JSON, for example).
  final String output;

  /// Last lines of the log output, for diagnostics.
  final String logs;

  /// True when the run was stopped through [FfmpegJob.cancel].
  final bool cancelled;

  /// True when the tool ran and returned exit code 0.
  bool get success => !cancelled && exitCode == 0;

  /// Last lines of logs, trimmed for error messages.
  String get logTail {
    final trimmed = logs.trim();
    if (trimmed.length <= 600) return trimmed;
    return trimmed.substring(trimmed.length - 600);
  }
}

/// Progress of a running ffmpeg job.
class FfmpegProgress {
  const FfmpegProgress(this.timeMs);

  /// Output timestamp reported by ffmpeg, in milliseconds. Negative when
  /// ffmpeg has not reported a timestamp yet.
  final int timeMs;
}

/// A running ffmpeg process/session.
class FfmpegJob {
  FfmpegJob({required this.result, required this.onCancel});

  /// Completes when ffmpeg exits. Never completes with an error: failures are
  /// reported through [FfmpegResult.exitCode] and [FfmpegResult.cancelled].
  final Future<FfmpegResult> result;

  /// Stops ffmpeg. Called by [cancel].
  final void Function() onCancel;

  /// Requests cancellation. The result then has `cancelled` set once ffmpeg
  /// has stopped.
  void cancel() => onCancel();
}

/// The bridge between the engine and the ffmpeg binaries.
///
/// Two implementations exist: [ProcessFfmpegRunner] for desktop and tests
/// (real `ffmpeg`/`ffprobe` executables) and `FFmpegKitRunner` for Android and
/// iOS (the `ffmpeg_kit_flutter_new_min_gpl` native libraries).
abstract interface class FfmpegRunner {
  /// Runs ffprobe with [args] and returns its standard output.
  Future<FfmpegResult> probe(List<String> args);

  /// Starts ffmpeg with [args]. Must return immediately; progress and
  /// completion arrive through the returned job.
  FfmpegJob start(
    List<String> args, {
    void Function(FfmpegProgress progress)? onProgress,
    void Function(String line)? onLog,
  });
}
