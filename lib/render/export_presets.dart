import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';

/// Long edges offered by the export screen: 480p, 720p, 1080p, 1440p and 4K.
const List<int> exportLongEdges = [480, 720, 1080, 1440, 2160];

/// Frame rates offered by the export screen.
const List<int> exportFpsOptions = [24, 25, 30, 50, 60];

/// Output pixel size for [ratio] with the given [longEdge] (the larger side).
/// Both sides are rounded to even numbers, which every encoder needs.
({int width, int height}) exportDimensionsFor(
  AspectRatioSpec ratio,
  int longEdge,
) {
  final rw = math.max(1, ratio.width);
  final rh = math.max(1, ratio.height);
  int even(num v) => math.max(16, (v / 2).round() * 2);
  if (rw >= rh) {
    return (width: even(longEdge), height: even(longEdge * rh / rw));
  }
  return (width: even(longEdge * rw / rh), height: even(longEdge));
}

/// Encoder details for a supported container/codec combination.
class ExportCodecSupport {
  const ExportCodecSupport({
    required this.supported,
    this.videoEncoder = '',
    this.audioEncoder = '',
    this.muxer = '',
    this.extension = '',
    this.reason,
  });

  final bool supported;
  final String videoEncoder;
  final String audioEncoder;

  /// FFmpeg `-f` value.
  final String muxer;
  final String extension;
  final String? reason;
}

/// Which combinations the export engine really encodes.
///
/// Verified by running them with the bundled FFmpeg (see
/// `test/export_engine_test.dart`):
///
/// * MP4 with H.264 + AAC
/// * MP4 with HEVC (libx265) + AAC
/// * WebM with VP9 (libvpx-vp9) + Opus (libopus)
///
/// MOV, MKV, AV1, MP3 and PCM are declared in the project model for later
/// phases and are rejected with a clear message.
ExportCodecSupport exportSupportFor(ExportSettings settings) {
  final container = settings.container;
  final video = settings.videoCodec;
  final audio = settings.audioCodec;
  if (container == ExportContainer.mp4 &&
      video == VideoCodec.h264 &&
      audio == AudioCodec.aac) {
    return const ExportCodecSupport(
      supported: true,
      videoEncoder: 'libx264',
      audioEncoder: 'aac',
      muxer: 'mp4',
      extension: 'mp4',
    );
  }
  if (container == ExportContainer.mp4 &&
      video == VideoCodec.hevc &&
      audio == AudioCodec.aac) {
    return const ExportCodecSupport(
      supported: true,
      videoEncoder: 'libx265',
      audioEncoder: 'aac',
      muxer: 'mp4',
      extension: 'mp4',
    );
  }
  if (container == ExportContainer.webm &&
      video == VideoCodec.vp9 &&
      audio == AudioCodec.opus) {
    return const ExportCodecSupport(
      supported: true,
      videoEncoder: 'libvpx-vp9',
      audioEncoder: 'libopus',
      muxer: 'webm',
      extension: 'webm',
    );
  }
  return ExportCodecSupport(
    supported: false,
    reason:
        '${container.name}/${video.name}/${audio.name} is not supported yet. Use MP4 (H.264 + AAC), MP4 (HEVC + AAC) or WebM (VP9 + Opus).',
  );
}

/// Settings errors as stable codes: `unsupported_codec`, `invalid_dimensions`,
/// `invalid_fps`, `invalid_video_bitrate`, `invalid_audio_bitrate`,
/// `invalid_audio_sample_rate`, `invalid_audio_channels`.
List<String> validateExportSettings(ExportSettings settings) {
  final errors = <String>[];
  if (!exportSupportFor(settings).supported) errors.add('unsupported_codec');
  final w = settings.width;
  final h = settings.height;
  if (w < 16 || h < 16 || w > 7680 || h > 7680 || w.isOdd || h.isOdd) {
    errors.add('invalid_dimensions');
  }
  if (!exportFpsOptions.contains(settings.fps)) errors.add('invalid_fps');
  final vb = settings.videoBitrateKbps;
  if (vb != null &&
      (vb < ExportSettings.minVideoBitrateKbps ||
          vb > ExportSettings.maxVideoBitrateKbps)) {
    errors.add('invalid_video_bitrate');
  }
  if (settings.audioBitrateKbps < ExportSettings.minAudioBitrateKbps ||
      settings.audioBitrateKbps > ExportSettings.maxAudioBitrateKbps) {
    errors.add('invalid_audio_bitrate');
  }
  if (settings.audioSampleRate != 44100 && settings.audioSampleRate != 48000) {
    errors.add('invalid_audio_sample_rate');
  }
  if (settings.audioChannels < 1 || settings.audioChannels > 8) {
    errors.add('invalid_audio_channels');
  }
  return errors;
}

/// Constant Rate Factor for a quality preset (lower is better quality).
int crfForQuality(ExportQuality quality) => switch (quality) {
  ExportQuality.draft => 30,
  ExportQuality.standard => 26,
  ExportQuality.high => 22,
  ExportQuality.maximum => 18,
};

/// x264/x265 speed preset for a quality preset.
String presetForQuality(ExportQuality quality) => switch (quality) {
  ExportQuality.draft => 'ultrafast',
  ExportQuality.standard => 'veryfast',
  ExportQuality.high => 'medium',
  ExportQuality.maximum => 'slow',
};

/// Bitrate estimate used when the user leaves the bitrate on "auto" (the
/// encoder itself runs in constant-quality CRF mode).
int autoVideoBitrateKbps(ExportSettings settings) {
  final pixels = settings.width * settings.height;
  final fps = settings.fps <= 0 ? 30 : settings.fps;
  final base = switch (settings.quality) {
    ExportQuality.draft => 2500.0,
    ExportQuality.standard => 4500.0,
    ExportQuality.high => 7000.0,
    ExportQuality.maximum => 12000.0,
  };
  final scaled = base * (pixels / (1920 * 1080)) * (fps / 30);
  final codecFactor = settings.videoCodec == VideoCodec.vp9
      ? 0.75
      : (settings.videoCodec == VideoCodec.hevc ? 0.8 : 1.0);
  return math.max(300, (scaled * codecFactor).round());
}

/// Video bitrate the export is expected to use, in kbit/s.
int effectiveVideoBitrateKbps(ExportSettings settings) =>
    settings.videoBitrateKbps ?? autoVideoBitrateKbps(settings);

/// Estimated output size in bytes for [durationMs] of timeline.
int estimateExportSizeBytes(ExportSettings settings, int durationMs) {
  if (durationMs <= 0) return 0;
  final videoKbps = effectiveVideoBitrateKbps(settings);
  final audioKbps = settings.includeAudio ? settings.audioBitrateKbps : 0;
  return ((videoKbps + audioKbps) * 1000 / 8 * (durationMs / 1000)).round();
}

/// Formats a byte count for the UI ("12.3 MB").
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

/// Safe file name for an export of [projectName] with [extension].
String exportFileNameFor(String projectName, String extension) {
  final cleaned = projectName
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'\s+'), '_');
  final base = cleaned.isEmpty ? 'export' : cleaned;
  return '$base.$extension';
}
