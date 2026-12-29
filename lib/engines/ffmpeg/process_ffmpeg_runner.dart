import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';

/// Runs the `ffmpeg` and `ffprobe` executables as child processes.
///
/// Used on desktop and in tests. Android and iOS use `FFmpegKitRunner`
/// instead, because mobile apps cannot spawn external processes.
class ProcessFfmpegRunner implements FfmpegRunner {
  ProcessFfmpegRunner({
    this.ffmpegExecutable = 'ffmpeg',
    this.ffprobeExecutable = 'ffprobe',
  });

  final String ffmpegExecutable;
  final String ffprobeExecutable;

  static const int _maxLogChars = 16 * 1024;

  @override
  Future<FfmpegResult> probe(List<String> args) async {
    final Process process;
    try {
      process = await Process.start(ffprobeExecutable, args);
    } on ProcessException catch (error) {
      throw EngineException('ffprobe_unavailable', 'Could not start ffprobe ("$ffprobeExecutable").', cause: error);
    }
    final output = StringBuffer();
    final logs = _TailBuffer(_maxLogChars);
    final outDone = process.stdout.transform(utf8.decoder).listen(output.write).asFuture<void>();
    final errDone = process.stderr.transform(utf8.decoder).listen(logs.add).asFuture<void>();
    final exitCode = await process.exitCode;
    await Future.wait([outDone, errDone]);
    return FfmpegResult(exitCode: exitCode, output: output.toString(), logs: logs.value);
  }

  @override
  FfmpegJob start(
    List<String> args, {
    void Function(FfmpegProgress progress)? onProgress,
    void Function(String line)? onLog,
  }) {
    final completer = Completer<FfmpegResult>();
    Process? process;
    var cancelRequested = false;
    var finished = false;

    Future<void> run() async {
      final Process started;
      try {
        started = await Process.start(ffmpegExecutable, ['-hide_banner', '-progress', 'pipe:1', ...args]);
      } on ProcessException catch (error) {
        if (!completer.isCompleted) {
          completer.complete(
            FfmpegResult(
              exitCode: null,
              logs: 'Could not start ffmpeg ("$ffmpegExecutable"): $error',
              cancelled: cancelRequested,
            ),
          );
        }
        return;
      }
      process = started;
      if (cancelRequested) {
        started.kill(ProcessSignal.sigterm);
      }

      final logs = _TailBuffer(_maxLogChars);
      final stderrDone = started.stderr.transform(utf8.decoder).listen((chunk) {
        logs.add(chunk);
        onLog?.call(chunk);
      }).asFuture<void>();

      final stdoutDone = started.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            // `-progress pipe:1` prints key=value blocks. out_time_us is in
            // microseconds; out_time_ms carries the same value on FFmpeg.
            if (line.startsWith('out_time_us=')) {
              final micros = int.tryParse(line.substring('out_time_us='.length).trim());
              if (micros != null && micros >= 0) onProgress?.call(FfmpegProgress(micros ~/ 1000));
            } else if (line.startsWith('out_time_ms=')) {
              final micros = int.tryParse(line.substring('out_time_ms='.length).trim());
              if (micros != null && micros >= 0) onProgress?.call(FfmpegProgress(micros ~/ 1000));
            }
          })
          .asFuture<void>();

      final exitCode = await started.exitCode;
      await Future.wait([stdoutDone, stderrDone]);
      finished = true;
      if (!completer.isCompleted) {
        completer.complete(
          FfmpegResult(exitCode: exitCode, logs: logs.value, cancelled: cancelRequested),
        );
      }
    }

    unawaited(run());

    return FfmpegJob(
      result: completer.future,
      onCancel: () {
        if (finished || cancelRequested) return;
        cancelRequested = true;
        process?.kill(ProcessSignal.sigterm);
      },
    );
  }
}

/// Keeps only the last [maxChars] characters added to it.
class _TailBuffer {
  _TailBuffer(this.maxChars);

  final int maxChars;
  final StringBuffer _buffer = StringBuffer();

  void add(String chunk) {
    _buffer.write(chunk);
    if (_buffer.length > maxChars * 2) {
      final text = _buffer.toString();
      _buffer
        ..clear()
        ..write(text.substring(text.length - maxChars));
    }
  }

  String get value {
    final text = _buffer.toString();
    if (text.length <= maxChars) return text;
    return text.substring(text.length - maxChars);
  }
}
