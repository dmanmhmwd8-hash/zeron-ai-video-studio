import 'dart:async';
import 'dart:io';

import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/render/export_presets.dart';

/// What video encoders the bundled FFmpeg on this machine can really run.
///
/// Detection is done at runtime: list the encoders FFmpeg reports, then run a
/// real 0.2 s encode. A build that lists `h264_nvenc` but has no NVIDIA GPU or
/// no working driver fails the real encode and is treated as CPU only.
class EncoderCapability {
  const EncoderCapability({
    required this.h264Nvenc,
    required this.hevcNvenc,
    this.probed = true,
    this.note,
  });

  /// Result before detection ran: the guaranteed CPU path.
  static const EncoderCapability cpuOnly = EncoderCapability(
    h264Nvenc: false,
    hevcNvenc: false,
    probed: false,
    note: 'not probed',
  );

  final bool h264Nvenc;
  final bool hevcNvenc;

  /// True when [EncoderDetector.detect] ran (even when it found no NVENC).
  final bool probed;
  final String? note;

  bool get hasNvenc => h264Nvenc || hevcNvenc;

  /// Short label for the UI: which encoder the next H.264 export will use.
  String get label => h264Nvenc ? 'h264_nvenc' : 'libx264';
}

/// Probes the bundled FFmpeg for working NVENC encoders.
class EncoderDetector {
  const EncoderDetector({
    required this.ffmpegExecutable,
    this.timeout = const Duration(seconds: 20),
  });

  final String ffmpegExecutable;
  final Duration timeout;

  Future<EncoderCapability> detect() async {
    final List<String> encoders;
    try {
      final list = await Process.run(
        ffmpegExecutable,
        const ['-hide_banner', '-encoders'],
      ).timeout(timeout);
      if (list.exitCode != 0) {
        return EncoderCapability(
          h264Nvenc: false,
          hevcNvenc: false,
          note: 'ffmpeg -encoders exit ${list.exitCode}',
        );
      }
      encoders = '${list.stdout}'.split('\n');
    } catch (error) {
      return EncoderCapability(
        h264Nvenc: false,
        hevcNvenc: false,
        note: 'ffmpeg -encoders failed: $error',
      );
    }

    bool listed(String name) => encoders.any((l) => l.contains(' $name '));

    final candidates = <String>[
      if (listed('h264_nvenc')) 'h264_nvenc',
      if (listed('hevc_nvenc')) 'hevc_nvenc',
    ];
    final working = <String>{};
    for (final name in candidates) {
      if (await _testEncode(name)) working.add(name);
    }
    return EncoderCapability(
      h264Nvenc: working.contains('h264_nvenc'),
      hevcNvenc: working.contains('hevc_nvenc'),
      note: candidates.isEmpty
          ? 'no nvenc encoder listed in this ffmpeg build'
          : 'listed ${candidates.join(",")}; working ${working.isEmpty ? "none" : working.join(",")}',
    );
  }

  /// Runs a real short encode with [encoder]; true only on exit code 0.
  Future<bool> _testEncode(String encoder) async {
    try {
      final result = await Process.run(
        ffmpegExecutable,
        [
          '-y', '-hide_banner', '-loglevel', 'error',
          '-f', 'lavfi', '-i', 'color=c=black:s=256x256:r=25:d=0.2',
          '-c:v', encoder, '-pix_fmt', 'yuv420p',
          '-f', 'null', '-',
        ],
      ).timeout(timeout);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}

/// The video encoder that will really run for [settings] on this machine.
/// Returns `null` when the default encoder of the settings is already used, so
/// the FFmpeg arguments stay identical on CPU-only machines.
String? videoEncoderOverrideFor(ExportSettings settings, EncoderCapability capability) {
  if (settings.container == ExportContainer.mp4) {
    if (settings.videoCodec == VideoCodec.h264 && capability.h264Nvenc) {
      return 'h264_nvenc';
    }
    if (settings.videoCodec == VideoCodec.hevc && capability.hevcNvenc) {
      return 'hevc_nvenc';
    }
  }
  return null;
}

/// Human-readable encoder name that will be used for [settings].
String effectiveVideoEncoderFor(ExportSettings settings, EncoderCapability capability) {
  final override = videoEncoderOverrideFor(settings, capability);
  if (override != null) return override;
  return exportSupportFor(settings).videoEncoder;
}

/// The three real export presets offered on top of [ExportQuality].
/// fast = draft, balanced = standard, quality = high.
enum ExportSpeedPreset { fast, balanced, quality }

ExportQuality qualityForSpeedPreset(ExportSpeedPreset preset) => switch (preset) {
  ExportSpeedPreset.fast => ExportQuality.draft,
  ExportSpeedPreset.balanced => ExportQuality.standard,
  ExportSpeedPreset.quality => ExportQuality.high,
};

/// NVENC speed preset for a speed preset (p1 fastest .. p7 slowest).
String nvencPresetFor(ExportQuality quality) => switch (quality) {
  ExportQuality.draft => 'p1',
  ExportQuality.standard => 'p4',
  ExportQuality.high => 'p6',
  ExportQuality.maximum => 'p7',
};

/// Constant-quality value for NVENC (`-cq`), close to the x264 CRF values.
int nvencCqFor(ExportQuality quality) => crfForQuality(quality);
