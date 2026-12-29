import 'dart:async';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_session.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/statistics.dart';

import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';

/// Runs ffmpeg and ffprobe through the native `ffmpeg-kit` libraries on
/// Android and iOS (package `ffmpeg_kit_flutter_new_min_gpl`, FFmpeg 9.1
/// "min-gpl" build with libx264, x265, xvidcore and the core FFmpeg
/// encoders/decoders).
///
/// The Dart API is identical to the original ffmpeg-kit: arguments are the
/// same lists the command builder produces for the desktop runner.
class FFmpegKitRunner implements FfmpegRunner {
  FFmpegKitRunner();

  @override
  Future<FfmpegResult> probe(List<String> args) async {
    final FFprobeSession session = await FFprobeKit.executeWithArguments(args);
    final returnCode = await session.getReturnCode();
    final output = await session.getOutput() ?? '';
    final logs = await getAllLogs(session);
    return FfmpegResult(exitCode: returnCode?.getValue(), output: output, logs: logs);
  }

  Future<String> getAllLogs(FFprobeSession session) async {
    try {
      return await session.getAllLogsAsString() ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  FfmpegJob start(
    List<String> args, {
    void Function(FfmpegProgress progress)? onProgress,
    void Function(String line)? onLog,
  }) {
    final completer = Completer<FfmpegResult>();
    int? sessionId;
    var cancelRequested = false;
    var finished = false;

    void requestCancel() {
      final id = sessionId;
      if (id != null) {
        unawaited(FFmpegKit.cancel(id));
      }
    }

    unawaited(
      FFmpegKit.executeWithArgumentsAsync(
        args,
        (FFmpegSession session) async {
          finished = true;
          final returnCode = await session.getReturnCode();
          final cancelled = cancelRequested || ReturnCode.isCancel(returnCode);
          String logs;
          try {
            logs = await session.getAllLogsAsString() ?? '';
          } catch (_) {
            logs = '';
          }
          if (!completer.isCompleted) {
            completer.complete(
              FfmpegResult(
                exitCode: returnCode?.getValue(),
                logs: logs,
                cancelled: cancelled,
              ),
            );
          }
        },
        null,
        (Statistics statistics) {
          final timeMs = statistics.getTime();
          if (timeMs >= 0) onProgress?.call(FfmpegProgress(timeMs));
        },
      ).then((FFmpegSession session) {
        sessionId = session.getSessionId();
        // The user pressed cancel before the session id was known.
        if (cancelRequested && !finished) requestCancel();
      }),
    );

    return FfmpegJob(
      result: completer.future,
      onCancel: () {
        if (finished || cancelRequested) return;
        cancelRequested = true;
        requestCancel();
      },
    );
  }
}
