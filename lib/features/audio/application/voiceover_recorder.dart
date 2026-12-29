import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';

/// FFmpeg arguments that record the machine microphone to a mono 48 kHz
/// 16-bit WAV. [platform] is `Platform.operatingSystem` (`windows`, `macos`,
/// `linux`); [device] is the audio input name (`ZERON_MIC_DEVICE`).
List<String> microphoneRecordArgs({
  required String outputPath,
  required String platform,
  String? device,
  int maxDurationMs = 120000,
}) {
  final trimmed = device?.trim() ?? '';
  final input = switch (platform) {
    'windows' => ['-f', 'dshow', '-i', 'audio=${trimmed.isEmpty ? 'default' : trimmed}'],
    'macos' => ['-f', 'avfoundation', '-i', trimmed.isEmpty ? ':0' : trimmed],
    _ => ['-f', trimmed.isEmpty ? 'pulse' : trimmed, '-i', 'default'],
  };
  return [
    '-y',
    '-hide_banner',
    '-nostdin',
    '-loglevel',
    'error',
    ...input,
    '-t',
    (maxDurationMs / 1000).toStringAsFixed(3),
    '-vn',
    '-ac',
    '1',
    '-ar',
    '48000',
    '-c:a',
    'pcm_s16le',
    outputPath,
  ];
}

/// A running microphone recording. [levels] emits peak levels between 0 and 1.
class VoiceoverRecording {
  VoiceoverRecording({required this.levels, required this.stop, required this.cancel});

  final Stream<double> levels;

  /// Stops the recording and returns the WAV path, or null when nothing was
  /// recorded or the microphone failed.
  final Future<String?> Function() stop;

  /// Stops the recording and deletes the partial file.
  final Future<void> Function() cancel;
}

/// Records voice over from the machine microphone. A fake is used in tests.
abstract interface class VoiceoverRecorder {
  Future<VoiceoverRecording> start({required String outputPath, int maxDurationMs = 120000});
}

/// Default backend: an FFmpeg process on the system audio input. The partial
/// WAV is repaired on stop because stopping the process ends the file before
/// FFmpeg rewrites the RIFF sizes.
class FfmpegVoiceoverRecorder implements VoiceoverRecorder {
  FfmpegVoiceoverRecorder({
    required this.runner,
    this.platform,
    this.device,
    this.pollInterval = const Duration(milliseconds: 100),
  });

  final FfmpegRunner runner;
  final String? platform;
  final String? device;
  final Duration pollInterval;

  @override
  Future<VoiceoverRecording> start({required String outputPath, int maxDurationMs = 120000}) async {
    final file = File(outputPath);
    await file.parent.create(recursive: true);
    if (await file.exists()) await file.delete();
    final job = runner.start(
      microphoneRecordArgs(
        outputPath: outputPath,
        platform: platform ?? Platform.operatingSystem,
        device: device ?? Platform.environment['ZERON_MIC_DEVICE'],
        maxDurationMs: maxDurationMs,
      ),
    );
    final controller = StreamController<double>.broadcast();
    var stopped = false;
    var lastLevel = 0.0;
    Timer? poll;
    Future<void> pollLevels() async {
      if (stopped) return;
      try {
        final level = await readWavPeakLevel(outputPath);
        if (level != null) {
          lastLevel = level.clamp(0.0, 1.0).toDouble();
          if (!controller.isClosed) controller.add(lastLevel);
        }
      } catch (_) {
        // The file may be mid-write; the next poll tries again.
      }
    }

    final resultFuture = job.result;
    unawaited(
      resultFuture.then((result) async {
        poll?.cancel();
        if (stopped) return;
        stopped = true;
        if (result.success && await file.exists()) {
          await repairWavHeader(outputPath);
          if (!controller.isClosed) controller.add(0);
        } else {
          if (!controller.isClosed) controller.add(0);
        }
        if (!controller.isClosed) await controller.close();
      }),
    );
    poll = Timer.periodic(pollInterval, (_) => unawaited(pollLevels()));

    Future<String?> finish({required bool remove}) async {
      if (!stopped) {
        stopped = true;
        job.cancel();
        await resultFuture;
      }
      poll?.cancel();
      if (!controller.isClosed) await controller.close();
      if (remove) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        return null;
      }
      if (!await file.exists()) return null;
      final repaired = await repairWavHeader(outputPath);
      final size = await file.length();
      if (!repaired || size <= 44) return null;
      return outputPath;
    }

    return VoiceoverRecording(
      levels: controller.stream,
      stop: () => finish(remove: false),
      cancel: () async {
        await finish(remove: true);
      },
    );
  }
}

/// Peak level (0..1) of the last ~200 ms of a growing PCM16 mono WAV file, or
/// null when the file has no audio data yet.
Future<double?> readWavPeakLevel(String path) async {
  final file = File(path);
  if (!await file.exists()) return null;
  final bytes = await file.readAsBytes();
  if (bytes.length <= 44) return null;
  // Find the `data` chunk; FFmpeg writes a 44-byte canonical header.
  var dataStart = 44;
  for (var i = 12; i + 8 <= bytes.length - 8 && i < 256; i += 2) {
    if (bytes[i] == 0x64 && bytes[i + 1] == 0x61 && bytes[i + 2] == 0x74 && bytes[i + 3] == 0x61) {
      dataStart = i + 8;
      break;
    }
  }
  if (bytes.length - dataStart < 2) return null;
  final window = 4800 * 2; // 100 ms at 48 kHz mono 16-bit.
  final start = (bytes.length - window).clamp(dataStart, bytes.length - 2);
  final view = ByteData.sublistView(bytes);
  var peak = 0;
  for (var i = start; i + 1 < bytes.length; i += 2) {
    final sample = view.getInt16(i, Endian.little).abs();
    if (sample > peak) peak = sample;
  }
  return peak / 32768.0;
}

/// Rewrites the RIFF and data sizes of a PCM16 WAV whose header still holds
/// streaming placeholders. Returns false when the file is not a WAV file.
Future<bool> repairWavHeader(String path) async {
  final file = File(path);
  if (!await file.exists()) return false;
  final bytes = await file.readAsBytes();
  if (bytes.length < 44) return false;
  if (String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' || String.fromCharCodes(bytes.sublist(8, 12)) != 'WAVE') {
    return false;
  }
  var dataStart = -1;
  for (var i = 12; i + 8 <= bytes.length; i += 2) {
    if (bytes[i] == 0x64 && bytes[i + 1] == 0x61 && bytes[i + 2] == 0x74 && bytes[i + 3] == 0x61) {
      dataStart = i + 8;
      break;
    }
  }
  if (dataStart < 0) return false;
  final dataSize = bytes.length - dataStart;
  final view = ByteData.sublistView(bytes);
  view.setUint32(4, bytes.length - 8, Endian.little);
  view.setUint32(dataStart - 4, dataSize, Endian.little);
  await file.writeAsBytes(bytes, flush: true);
  return true;
}
