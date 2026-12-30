import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/generative/application/beat_detection.dart';
import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Frame size used for the thumbnail sharpness analysis.
const int kThumbnailSampleWidth = 64;
const int kThumbnailSampleHeight = 36;

/// FFmpeg arguments that write one gray 64x36 raw frame at [timeMs].
List<String> thumbnailGrayFrameArgs({required String inputPath, required int timeMs, required String outputPath}) => [
  '-y',
  '-hide_banner',
  '-nostdin',
  '-loglevel',
  'error',
  if (timeMs > 0) ...['-ss', (timeMs / 1000).toStringAsFixed(3)],
  '-i',
  inputPath,
  '-frames:v',
  '1',
  '-vf',
  'scale=$kThumbnailSampleWidth:$kThumbnailSampleHeight,format=gray',
  '-f',
  'rawvideo',
  outputPath,
];

/// Extra scale so a clip that was fitted inside the frame (contain) covers it.
///
/// The export fits each clip inside the canvas and then scales by the clip
/// transform. For a source of [sourceWidth] x [sourceHeight] that must fill
/// [targetWidth] x [targetHeight], the cover scale is the larger ratio divided
/// by the smaller one.
double autoReframeScale({
  required int sourceWidth,
  required int sourceHeight,
  required int targetWidth,
  required int targetHeight,
}) {
  if (sourceWidth <= 0 || sourceHeight <= 0 || targetWidth <= 0 || targetHeight <= 0) return 1;
  final rx = targetWidth / sourceWidth;
  final ry = targetHeight / sourceHeight;
  final minR = rx < ry ? rx : ry;
  final maxR = rx > ry ? rx : ry;
  if (minR <= 0) return 1;
  return (maxR / minR).clamp(1.0, 20.0).toDouble();
}

/// Transform that fills the target frame with a centred crop of the source.
ClipTransform autoReframeTransform({
  required int sourceWidth,
  required int sourceHeight,
  required int targetWidth,
  required int targetHeight,
}) {
  final scale = autoReframeScale(
    sourceWidth: sourceWidth,
    sourceHeight: sourceHeight,
    targetWidth: targetWidth,
    targetHeight: targetHeight,
  );
  return ClipTransform(scaleX: scale, scaleY: scale);
}

/// Two deterministic gradient colours derived from a prompt. The same prompt
/// always gives the same colours; different prompts give different colours.
List<String> paletteForPrompt(String prompt) {
  final trimmed = prompt.trim().toLowerCase();
  if (trimmed.isEmpty) return const ['#1B2A4A', '#3E5C8A'];
  var hash = 0x811C9DC5;
  for (final unit in trimmed.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  final baseHue = (hash % 360).toDouble();
  final spread = 35.0 + ((hash >> 9) % 90);
  final secondHue = (baseHue + spread) % 360;
  final sat1 = 0.45 + ((hash >> 5) % 30) / 100.0;
  final val1 = 0.30 + ((hash >> 13) % 25) / 100.0;
  final sat2 = 0.55 + ((hash >> 17) % 30) / 100.0;
  final val2 = 0.60 + ((hash >> 21) % 35) / 100.0;
  return [_hexFromHsv(baseHue, sat1, val1), _hexFromHsv(secondHue, sat2, val2)];
}

String _hexFromHsv(double hue, double sat, double val) {
  final c = val * sat;
  final h = (hue % 360) / 60.0;
  final x = c * (1 - ((h % 2) - 1).abs());
  double r = 0, g = 0, b = 0;
  if (h < 1) {
    r = c;
    g = x;
  } else if (h < 2) {
    r = x;
    g = c;
  } else if (h < 3) {
    g = c;
    b = x;
  } else if (h < 4) {
    g = x;
    b = c;
  } else if (h < 5) {
    r = x;
    b = c;
  } else {
    r = c;
    b = x;
  }
  final m = val - c;
  String two(double v) => ((v + m) * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${two(r)}${two(g)}${two(b)}'.toUpperCase();
}

/// FFmpeg arguments that render a gradient colour background PNG from two
/// `#RRGGBB` colours.
List<String> colorBackgroundArgs({
  required String color0Hex,
  required String color1Hex,
  required int width,
  required int height,
  required String outputPath,
}) {
  String lavfi(String hex) => '0x${hex.replaceFirst('#', '')}';
  return [
    '-y',
    '-hide_banner',
    '-nostdin',
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'gradients=s=${width}x$height:c0=${lavfi(color0Hex)}:c1=${lavfi(color1Hex)}:nb_colors=2',
    '-frames:v',
    '1',
    outputPath,
  ];
}

/// The built-in offline provider. Every capability runs on this device:
/// FFmpeg filters (colour background, PCM decode, frame extraction) and Dart
/// analysis (beat onset detection, sharpness scoring, reframe math). It makes
/// no network call and sends no media anywhere.
class LocalGenerativeProvider implements GenerativeProvider {
  LocalGenerativeProvider({required this.runner, required this.scratchDirectory});

  final FfmpegRunner runner;
  final Directory scratchDirectory;
  int _counter = 0;

  @override
  String get id => 'local';

  @override
  String get name => 'On-device tools';

  @override
  bool get isLocal => true;

  @override
  List<GenerativeCapability> get capabilities => GenerativeCapability.values;

  @override
  GenerativeProviderStatus status() => const GenerativeProviderStatus(
    configured: true,
    available: true,
    reason: 'Runs fully on this device with FFmpeg and local analysis. Nothing is uploaded.',
  );

  String _tempPath(String prefix, String extension) {
    _counter++;
    return p.join(scratchDirectory.path, '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_counter$extension');
  }

  Future<void> _ensureScratch() => scratchDirectory.create(recursive: true);

  Future<void> _run(List<String> args, String what) async {
    final job = runner.start(args);
    final result = await job.result;
    if (!result.success) {
      throw EngineException('generation_failed', 'FFmpeg could not $what: ${result.logTail}');
    }
  }

  @override
  Future<GenerativeResult> generate(GenerativeRequest request) async {
    if (!capabilities.contains(request.capability)) {
      throw EngineException('unsupported_generation', 'The local provider cannot do ${request.capability.name}.');
    }
    switch (request.capability) {
      case GenerativeCapability.textToColorBackground:
        return _colorBackground(request);
      case GenerativeCapability.autoReframe:
        return _autoReframe(request);
      case GenerativeCapability.beatSyncMarkers:
        return _beats(request);
      case GenerativeCapability.thumbnailPicker:
        return _thumbnail(request);
    }
  }

  Future<GenerativeResult> _colorBackground(GenerativeRequest request) async {
    await _ensureScratch();
    final colors = paletteForPrompt(request.prompt);
    final folder = request.outputDirectory ?? scratchDirectory.path;
    await Directory(folder).create(recursive: true);
    var hash = 0;
    for (final unit in request.prompt.codeUnits) {
      hash = (hash * 31 + unit) & 0x7FFFFFFF;
    }
    final output = p.join(folder, 'generated_bg_${hash.toRadixString(16)}.png');
    await _run(
      colorBackgroundArgs(
        color0Hex: colors[0],
        color1Hex: colors[1],
        width: request.width.clamp(16, 8192),
        height: request.height.clamp(16, 8192),
        outputPath: output,
      ),
      'render the background',
    );
    if (!File(output).existsSync()) {
      throw const EngineException('generation_failed', 'FFmpeg did not write the background image.');
    }
    return GenerativeResult(
      providerId: id,
      capability: request.capability,
      summary: 'Gradient background ${colors[0]} to ${colors[1]} (${request.width}x${request.height}).',
      imagePath: output,
      colors: colors,
      data: {'width': request.width, 'height': request.height},
    );
  }

  Future<GenerativeResult> _autoReframe(GenerativeRequest request) async {
    final sw = request.sourceWidth ?? 0;
    final sh = request.sourceHeight ?? 0;
    if (sw <= 0 || sh <= 0) {
      throw const EngineException('invalid_request', 'The source size is unknown. Add a video or image clip first.');
    }
    final transform = autoReframeTransform(
      sourceWidth: sw,
      sourceHeight: sh,
      targetWidth: request.width,
      targetHeight: request.height,
    );
    final scale = transform.scaleX;
    return GenerativeResult(
      providerId: id,
      capability: request.capability,
      summary: 'Reframed ${sw}x$sh to fill ${request.width}x${request.height} (scale ${scale.toStringAsFixed(2)}x, centred).',
      transform: transform,
      data: {'scale': scale},
    );
  }

  Future<GenerativeResult> _beats(GenerativeRequest request) async {
    final path = request.mediaPath;
    if (path == null || !File(path).existsSync()) {
      throw const EngineException('media_not_found', 'Choose an audio or video clip for beat detection.');
    }
    await _ensureScratch();
    final pcmPath = _tempPath('beats', '.pcm');
    try {
      await _run(beatPcmArgs(inputPath: path, outputPath: pcmPath), 'decode the audio for beat detection');
      final bytes = await File(pcmPath).readAsBytes();
      final markers = detectBeatsFromPcm16(bytes);
      return GenerativeResult(
        providerId: id,
        capability: request.capability,
        summary: 'Found ${markers.length} beats.',
        markers: markers,
        cutTimesMs: [for (final m in markers) m.timeMs],
        data: {'count': markers.length},
      );
    } finally {
      try {
        final f = File(pcmPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<GenerativeResult> _thumbnail(GenerativeRequest request) async {
    final path = request.mediaPath;
    if (path == null || !File(path).existsSync()) {
      throw const EngineException('media_not_found', 'Choose a video clip for the thumbnail picker.');
    }
    if (request.durationMs <= 0) {
      throw const EngineException('invalid_request', 'The clip has no duration for the thumbnail picker.');
    }
    await _ensureScratch();
    final samples = <int>[];
    const count = 8;
    for (var i = 0; i < count; i++) {
      final t = (request.durationMs * (i + 0.5) / count).round();
      samples.add(t.clamp(0, request.durationMs - 1));
    }
    var bestTime = samples.first;
    var bestScore = -1.0;
    for (final timeMs in samples) {
      final out = _tempPath('thumb', '.gray');
      await _run(thumbnailGrayFrameArgs(inputPath: path, timeMs: timeMs, outputPath: out), 'extract a test frame');
      try {
        final file = File(out);
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        final sharpness = laplacianVariance(bytes, kThumbnailSampleWidth, kThumbnailSampleHeight);
        final brightness = meanBrightness(bytes);
        // Prefer sharp frames that are not too dark or too bright.
        final brightnessPenalty = (brightness - 128).abs() / 128.0;
        final score = sharpness * (1.0 - brightnessPenalty.clamp(0.0, 0.9));
        if (score > bestScore) {
          bestScore = score;
          bestTime = timeMs;
        }
      } finally {
        try {
          final f = File(out);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    return GenerativeResult(
      providerId: id,
      capability: request.capability,
      summary: 'Best thumbnail at ${(bestTime / 1000).toStringAsFixed(1)} s (sharpness ${bestScore.toStringAsFixed(0)}).',
      thumbnailTimeMs: bestTime,
      thumbnailScore: bestScore < 0 ? 0 : bestScore,
      data: {'timeMs': bestTime, 'score': bestScore},
    );
  }
}
