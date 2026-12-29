/// Argument builders for ffmpeg and ffprobe. Pure functions, no I/O, so the
/// exact command line can be unit tested.
library;

import 'dart:math' as math;

/// Sample rate used for waveform extraction (mono s16le PCM).
const int waveformSampleRateHz = 4000;

/// ffprobe arguments that print format and stream facts as JSON.
List<String> probeArgs(String filePath) => [
  '-v',
  'error',
  '-print_format',
  'json',
  '-show_format',
  '-show_streams',
  filePath,
];

String _seconds(int ms) => (ms / 1000).toStringAsFixed(3);

int _even(int value) => math.max(2, value - value % 2);

/// Scale filter that fits inside [width] x [height] keeping the aspect ratio
/// and produces even dimensions (needed by yuv420p encoders).
String fitScaleFilter(int width, int height) =>
    'scale=w=${_even(width)}:h=${_even(height)}:force_original_aspect_ratio=decrease:force_divisible_by=2';

/// Extracts one frame at [timeMs] as a JPEG that fits inside [width] x
/// [height]. The output path must end in `.jpg`.
List<String> frameExtractionArgs({
  required String inputPath,
  required int timeMs,
  required String outputPath,
  required int width,
  required int height,
}) {
  final safeTime = math.max(0, timeMs);
  return [
    '-y',
    '-hide_banner',
    '-nostdin',
    '-loglevel',
    'error',
    // `-ss` is only added for a positive time: seeking an image input to 0
    // makes ffmpeg produce no output file.
    if (safeTime > 0) ...['-ss', _seconds(safeTime)],
    '-i',
    inputPath,
    '-frames:v',
    '1',
    '-an',
    '-sn',
    '-vf',
    fitScaleFilter(width, height),
    '-q:v',
    '4',
    '-f',
    'image2',
    '-update',
    '1',
    outputPath,
  ];
}

/// Decodes the first audio stream to raw mono signed 16-bit little-endian PCM
/// at [sampleRate] Hz, written to [outputPath]. The caller streams that file
/// in an isolate to compute peaks and deletes it afterwards.
List<String> waveformPcmArgs({
  required String inputPath,
  required String outputPath,
  int sampleRate = waveformSampleRateHz,
}) {
  return [
    '-y',
    '-hide_banner',
    '-nostdin',
    '-loglevel',
    'error',
    '-i',
    inputPath,
    '-vn',
    '-sn',
    '-dn',
    '-ac',
    '1',
    '-ar',
    '$sampleRate',
    '-f',
    's16le',
    '-acodec',
    'pcm_s16le',
    outputPath,
  ];
}

/// Transcodes `[startMs, startMs + durationMs)` (or to the end when
/// [durationMs] is null) to an H.264/AAC MP4 at [outputPath].
///
/// Used for the trim/transcode job runner and, with a full range and
/// [maxEdge], for generating low-resolution preview proxies. [maxEdge] fits
/// the video inside a square of that size. [videoBitrateKbps] adds a bitrate
/// cap on top of CRF. When the source has no audio, or [includeAudio] is
/// false, the output has no audio track.
List<String> trimTranscodeArgs({
  required String inputPath,
  required String outputPath,
  required int startMs,
  int? durationMs,
  bool includeVideo = true,
  bool includeAudio = true,
  bool hasAudio = true,
  int? maxEdge,
  int? videoBitrateKbps,
  int? audioBitrateKbps = 128,
  int crf = 23,
  String preset = 'veryfast',
}) {
  final safeStart = math.max(0, startMs);
  final safeDuration = durationMs == null ? null : math.max(1, durationMs);
  final video = <String>[
    '-map',
    '0:v:0',
    if (maxEdge != null) ...['-vf', fitScaleFilter(maxEdge, maxEdge)],
    '-c:v',
    'libx264',
    '-preset',
    preset,
    '-crf',
    '$crf',
    '-pix_fmt',
    'yuv420p',
    if (videoBitrateKbps != null) ...['-maxrate', '${videoBitrateKbps}k', '-bufsize', '${videoBitrateKbps * 2}k'],
  ];

  final audio = <String>[
    if (includeAudio && hasAudio)
      ...['-map', '0:a:0?', '-c:a', 'aac', '-b:a', '${audioBitrateKbps ?? 128}k', '-ac', '2']
    else
      '-an',
  ];

  return [
    '-y',
    '-hide_banner',
    '-nostdin',
    '-loglevel',
    'error',
    if (safeStart > 0) ...['-ss', _seconds(safeStart)],
    if (safeDuration != null) ...['-t', _seconds(safeDuration)],
    '-i',
    inputPath,
    if (includeVideo) ...video else '-vn',
    ...audio,
    '-movflags',
    '+faststart',
    '-f',
    'mp4',
    outputPath,
  ];
}
