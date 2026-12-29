import 'dart:convert';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';

/// One stream of a media file as reported by `ffprobe -print_format json`.
class MediaStreamInfo {
  const MediaStreamInfo({
    required this.index,
    required this.codecType,
    this.codecName,
    this.codecLongName,
    this.width,
    this.height,
    this.fps,
    this.rotationDeg = 0,
    this.durationMs,
    this.bitRate,
    this.channels,
    this.channelLayout,
    this.sampleRate,
    this.frameCount,
    this.pixelFormat,
    this.language,
    this.isAttachedPicture = false,
  });

  final int index;

  /// `video`, `audio`, `subtitle` or `data`.
  final String codecType;
  final String? codecName;
  final String? codecLongName;
  final int? width;
  final int? height;

  /// Average frame rate for video streams.
  final double? fps;

  /// Rotation normalized to `0`, `90`, `180` or `270`.
  final int rotationDeg;
  final int? durationMs;
  final int? bitRate;
  final int? channels;
  final String? channelLayout;
  final int? sampleRate;
  final int? frameCount;
  final String? pixelFormat;
  final String? language;

  /// True for cover art embedded in an audio file.
  final bool isAttachedPicture;

  bool get isVideo => codecType == 'video';
  bool get isAudio => codecType == 'audio';

  /// Width and height after rotation is applied for display.
  int? get displayWidth {
    final w = width;
    final h = height;
    if (w == null || h == null) return w ?? h;
    return rotationDeg == 90 || rotationDeg == 270 ? h : w;
  }

  int? get displayHeight {
    final w = width;
    final h = height;
    if (w == null || h == null) return w ?? h;
    return rotationDeg == 90 || rotationDeg == 270 ? w : h;
  }

  Map<String, dynamic> toJson() => {
    'index': index,
    'codecType': codecType,
    'codecName': codecName,
    'codecLongName': codecLongName,
    'width': width,
    'height': height,
    'fps': fps,
    'rotationDeg': rotationDeg,
    'durationMs': durationMs,
    'bitRate': bitRate,
    'channels': channels,
    'channelLayout': channelLayout,
    'sampleRate': sampleRate,
    'frameCount': frameCount,
    'pixelFormat': pixelFormat,
    'language': language,
    'isAttachedPicture': isAttachedPicture,
  };
}

/// Technical facts about one media file, parsed from `ffprobe`.
class MediaProbeInfo {
  const MediaProbeInfo({
    required this.durationMs,
    required this.formatName,
    this.formatLongName,
    this.sizeBytes,
    this.bitRate,
    this.streams = const [],
    this.tags = const {},
  });

  final int durationMs;
  final String formatName;
  final String? formatLongName;
  final int? sizeBytes;

  /// Overall bit rate in bits per second.
  final int? bitRate;
  final List<MediaStreamInfo> streams;
  final Map<String, String> tags;

  /// Video streams that carry real picture (cover art excluded).
  List<MediaStreamInfo> get videoStreams =>
      [for (final s in streams) if (s.isVideo && !s.isAttachedPicture) s];

  /// All audio streams.
  List<MediaStreamInfo> get audioStreams => [for (final s in streams) if (s.isAudio) s];

  MediaStreamInfo? get primaryVideo => videoStreams.isEmpty ? null : videoStreams.first;
  MediaStreamInfo? get primaryAudio => audioStreams.isEmpty ? null : audioStreams.first;

  bool get hasVideo => videoStreams.isNotEmpty;
  bool get hasAudio => audioStreams.isNotEmpty;

  int? get width => primaryVideo?.displayWidth;
  int? get height => primaryVideo?.displayHeight;
  double? get fps => primaryVideo?.fps;
  int get rotationDeg => primaryVideo?.rotationDeg ?? 0;

  String? get videoCodec => primaryVideo?.codecName;
  String? get audioCodec => primaryAudio?.codecName;
  int? get audioChannels => primaryAudio?.channels;
  int? get audioSampleRate => primaryAudio?.sampleRate;

  int? get bitrateKbps => bitRate == null ? null : (bitRate! / 1000).round();

  Map<String, dynamic> toJson() => {
    'durationMs': durationMs,
    'formatName': formatName,
    'formatLongName': formatLongName,
    'sizeBytes': sizeBytes,
    'bitRate': bitRate,
    'streams': [for (final s in streams) s.toJson()],
    'tags': tags,
  };
}

/// Parses the JSON printed by
/// `ffprobe -v error -print_format json -show_format -show_streams <file>`.
///
/// Throws [EngineException] with code `probe_parse_failed` when the text is
/// not valid ffprobe output.
MediaProbeInfo parseFfprobeJson(String jsonText) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonText);
  } on FormatException catch (error) {
    throw EngineException('probe_parse_failed', 'ffprobe output is not valid JSON.', cause: error);
  }
  if (decoded is! Map<String, dynamic>) {
    throw const EngineException('probe_parse_failed', 'ffprobe output is not a JSON object.');
  }

  final format = decoded['format'];
  final formatMap = format is Map<String, dynamic> ? format : const <String, dynamic>{};
  final rawStreams = decoded['streams'];
  final streams = <MediaStreamInfo>[];
  if (rawStreams is List) {
    for (final raw in rawStreams) {
      if (raw is! Map<String, dynamic>) continue;
      streams.add(_parseStream(raw));
    }
  }

  var durationMs = _secondsToMs(_toDouble(formatMap['duration']));
  if (durationMs == null || durationMs <= 0) {
    var maxStream = 0;
    for (final s in streams) {
      final d = s.durationMs ?? 0;
      if (d > maxStream) maxStream = d;
    }
    durationMs = maxStream > 0 ? maxStream : 0;
  }

  var bitRate = _toInt(formatMap['bit_rate']);
  if (bitRate == null || bitRate <= 0) {
    var sum = 0;
    for (final s in streams) {
      sum += s.bitRate ?? 0;
    }
    bitRate = sum > 0 ? sum : null;
  }

  final tags = <String, String>{};
  final rawFormatTags = formatMap['tags'];
  if (rawFormatTags is Map) {
    rawFormatTags.forEach((key, value) {
      if (value != null) tags['$key'] = '$value';
    });
  }

  return MediaProbeInfo(
    durationMs: durationMs,
    formatName: (formatMap['format_name'] as String?) ?? '',
    formatLongName: formatMap['format_long_name'] as String?,
    sizeBytes: _toInt(formatMap['size']),
    bitRate: bitRate,
    streams: streams,
    tags: tags,
  );
}

MediaStreamInfo _parseStream(Map<String, dynamic> raw) {
  final codecType = (raw['codec_type'] as String?) ?? 'data';
  final disposition = raw['disposition'];
  final attachedPic = disposition is Map && _toInt(disposition['attached_pic']) == 1;
  final tags = raw['tags'];
  final tagMap = tags is Map ? tags : const {};

  var rotation = 0;
  final rotateTag = _toDouble(tagMap['rotate']);
  if (rotateTag != null) rotation = rotateTag.round();
  final sideData = raw['side_data_list'];
  if (sideData is List) {
    for (final entry in sideData) {
      if (entry is Map && entry['rotation'] != null) {
        final value = _toDouble(entry['rotation']);
        if (value != null) {
          rotation = value.round();
          break;
        }
      }
    }
  }
  rotation = ((rotation % 360) + 360) % 360;

  double? fps;
  if (codecType == 'video') {
    fps = _parseRational(raw['avg_frame_rate']) ?? _parseRational(raw['r_frame_rate']);
    if (fps != null && (fps <= 0 || fps > 1000)) fps = null;
  }

  final durationSec = _toDouble(raw['duration']);
  int? durationMs = _secondsToMs(durationSec);
  if (durationMs == null && codecType == 'video') {
    final frames = _toInt(raw['nb_frames']);
    if (frames != null && frames > 0 && fps != null && fps > 0) {
      durationMs = (frames * 1000 / fps).round();
    }
  }

  final language = tagMap['language'];
  return MediaStreamInfo(
    index: _toInt(raw['index']) ?? 0,
    codecType: codecType,
    codecName: raw['codec_name'] as String?,
    codecLongName: raw['codec_long_name'] as String?,
    width: _toInt(raw['width']),
    height: _toInt(raw['height']),
    fps: fps,
    rotationDeg: rotation,
    durationMs: durationMs,
    bitRate: _toInt(raw['bit_rate']),
    channels: _toInt(raw['channels']),
    channelLayout: raw['channel_layout'] as String?,
    sampleRate: _toInt(raw['sample_rate']) ?? _toInt(raw['sample_rate']?.toString()),
    frameCount: _toInt(raw['nb_frames']),
    pixelFormat: raw['pix_fmt'] as String?,
    language: language is String ? language : null,
    isAttachedPicture: attachedPic,
  );
}

int? _secondsToMs(double? seconds) {
  if (seconds == null || !seconds.isFinite || seconds < 0) return null;
  return (seconds * 1000).round();
}

int? _toInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

double? _toDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

double? _parseRational(Object? value) {
  if (value is! String || value.isEmpty) return null;
  final parts = value.split('/');
  if (parts.length == 1) return double.tryParse(parts[0]);
  if (parts.length != 2) return null;
  final numerator = double.tryParse(parts[0]);
  final denominator = double.tryParse(parts[1]);
  if (numerator == null || denominator == null || denominator == 0) return null;
  return numerator / denominator;
}
