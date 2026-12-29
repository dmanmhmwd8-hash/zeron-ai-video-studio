import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';

/// Core format of a project: aspect ratio, frame rate and output resolution.
class ProjectSettings {
  const ProjectSettings({
    required this.aspectRatio,
    required this.fps,
    required this.resolution,
  });

  /// Frame rates offered for new projects.
  static const List<int> selectableFps = [24, 25, 30, 50, 60];

  /// Accepted frame rate range in the schema (the UI offers [selectableFps]).
  static const int minFps = 1;
  static const int maxFps = 240;

  final AspectRatioSpec aspectRatio;
  final int fps;
  final ResolutionSpec resolution;

  factory ProjectSettings.fromJson(JsonMap json, {String path = 'settings'}) {
    final aspectRaw = JsonRead.requireMap(json, 'aspectRatio', path);
    final resolutionRaw = JsonRead.requireMap(json, 'resolution', path);
    return ProjectSettings(
      aspectRatio: AspectRatioSpec.fromJson(aspectRaw, path: '$path.aspectRatio'),
      fps: JsonRead.integer(json, 'fps', path),
      resolution: ResolutionSpec.fromJson(resolutionRaw, path: '$path.resolution'),
    );
  }

  JsonMap toJson() => {
    'aspectRatio': aspectRatio.toJson(),
    'fps': fps,
    'resolution': resolution.toJson(),
  };
}

/// Container formats the export engine will support.
enum ExportContainer { mp4, mov, webm, mkv }

/// Video codecs the export engine will support.
enum VideoCodec { h264, hevc, vp9, av1 }

/// Audio codecs the export engine will support.
enum AudioCodec { aac, opus, mp3, pcmS16le }

/// Quality preset for export.
enum ExportQuality { draft, standard, high, maximum }

/// Export settings stored in the project document, so a project reopens with
/// the same output target. Phase 1 only persists these values; the export
/// engine arrives in a later phase.
class ExportSettings {
  const ExportSettings({
    this.container = ExportContainer.mp4,
    this.videoCodec = VideoCodec.h264,
    this.audioCodec = AudioCodec.aac,
    this.quality = ExportQuality.high,
    required this.width,
    required this.height,
    required this.fps,
    this.videoBitrateKbps,
    this.audioBitrateKbps = 192,
    this.audioSampleRate = 48000,
    this.audioChannels = 2,
    this.includeAudio = true,
    this.fileName,
  });

  /// Defaults derived from the project's own resolution and frame rate.
  factory ExportSettings.defaultsFor(ProjectSettings settings, {String? fileName}) {
    return ExportSettings(
      width: settings.resolution.width,
      height: settings.resolution.height,
      fps: settings.fps,
      fileName: fileName,
    );
  }

  static const int minAudioBitrateKbps = 8;
  static const int maxAudioBitrateKbps = 1536;
  static const int minVideoBitrateKbps = 100;
  static const int maxVideoBitrateKbps = 200000;

  final ExportContainer container;
  final VideoCodec videoCodec;
  final AudioCodec audioCodec;
  final ExportQuality quality;
  final int width;
  final int height;
  final int fps;

  /// Target video bitrate. Null lets the encoder choose from [quality].
  final int? videoBitrateKbps;
  final int audioBitrateKbps;
  final int audioSampleRate;

  /// 1 = mono, 2 = stereo, up to 8 channels.
  final int audioChannels;
  final bool includeAudio;

  /// Output file name without a path. Null means "use the project name".
  final String? fileName;

  ExportSettings copyWith({
    ExportContainer? container,
    VideoCodec? videoCodec,
    AudioCodec? audioCodec,
    ExportQuality? quality,
    int? width,
    int? height,
    int? fps,
    int? videoBitrateKbps,
    bool clearVideoBitrate = false,
    int? audioBitrateKbps,
    int? audioSampleRate,
    int? audioChannels,
    bool? includeAudio,
    String? fileName,
    bool clearFileName = false,
  }) {
    return ExportSettings(
      container: container ?? this.container,
      videoCodec: videoCodec ?? this.videoCodec,
      audioCodec: audioCodec ?? this.audioCodec,
      quality: quality ?? this.quality,
      width: width ?? this.width,
      height: height ?? this.height,
      fps: fps ?? this.fps,
      videoBitrateKbps: clearVideoBitrate ? null : (videoBitrateKbps ?? this.videoBitrateKbps),
      audioBitrateKbps: audioBitrateKbps ?? this.audioBitrateKbps,
      audioSampleRate: audioSampleRate ?? this.audioSampleRate,
      audioChannels: audioChannels ?? this.audioChannels,
      includeAudio: includeAudio ?? this.includeAudio,
      fileName: clearFileName ? null : (fileName ?? this.fileName),
    );
  }

  factory ExportSettings.fromJson(JsonMap json, {String path = 'exportSettings'}) {
    return ExportSettings(
      container: JsonRead.enumByName(
        ExportContainer.values,
        JsonRead.stringOrNull(json, 'container', path),
        '$path.container',
        fallback: ExportContainer.mp4,
      ),
      videoCodec: JsonRead.enumByName(
        VideoCodec.values,
        JsonRead.stringOrNull(json, 'videoCodec', path),
        '$path.videoCodec',
        fallback: VideoCodec.h264,
      ),
      audioCodec: JsonRead.enumByName(
        AudioCodec.values,
        JsonRead.stringOrNull(json, 'audioCodec', path),
        '$path.audioCodec',
        fallback: AudioCodec.aac,
      ),
      quality: JsonRead.enumByName(
        ExportQuality.values,
        JsonRead.stringOrNull(json, 'quality', path),
        '$path.quality',
        fallback: ExportQuality.high,
      ),
      width: JsonRead.integer(json, 'width', path),
      height: JsonRead.integer(json, 'height', path),
      fps: JsonRead.integer(json, 'fps', path),
      videoBitrateKbps: JsonRead.integerOrNull(json, 'videoBitrateKbps', path),
      audioBitrateKbps: JsonRead.integer(json, 'audioBitrateKbps', path, fallback: 192),
      audioSampleRate: JsonRead.integer(json, 'audioSampleRate', path, fallback: 48000),
      audioChannels: JsonRead.integer(json, 'audioChannels', path, fallback: 2),
      includeAudio: JsonRead.boolean(json, 'includeAudio', path, fallback: true),
      fileName: JsonRead.stringOrNull(json, 'fileName', path),
    );
  }

  JsonMap toJson() => {
    'container': container.name,
    'videoCodec': videoCodec.name,
    'audioCodec': audioCodec.name,
    'quality': quality.name,
    'width': width,
    'height': height,
    'fps': fps,
    'videoBitrateKbps': videoBitrateKbps,
    'audioBitrateKbps': audioBitrateKbps,
    'audioSampleRate': audioSampleRate,
    'audioChannels': audioChannels,
    'includeAudio': includeAudio,
    'fileName': fileName,
  };
}
