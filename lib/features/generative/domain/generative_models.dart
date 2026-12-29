import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Tools that a generative provider can offer.
enum GenerativeCapability {
  /// A colour background (gradient image) made from a text prompt.
  textToColorBackground,

  /// A reframe transform that fills the project frame from a source size.
  autoReframe,

  /// Cut markers at musical beats found in an audio file.
  beatSyncMarkers,

  /// The best thumbnail time of a video (sharpest, most detailed frame).
  thumbnailPicker,
}

/// A beat / onset found in an audio file.
class BeatMarker {
  const BeatMarker({required this.timeMs, this.strength = 0});

  final int timeMs;

  /// Onset strength relative to the average (higher = stronger beat).
  final double strength;

  factory BeatMarker.fromJson(JsonMap json, {String path = 'marker'}) => BeatMarker(
    timeMs: JsonRead.integer(json, 'timeMs', path),
    strength: JsonRead.number(json, 'strength', path, fallback: 0),
  );

  JsonMap toJson() => {'timeMs': timeMs, 'strength': strength};
}

/// Input of [GenerativeProvider.generate].
class GenerativeRequest {
  const GenerativeRequest({
    required this.capability,
    this.prompt = '',
    this.width = 1280,
    this.height = 720,
    this.mediaPath,
    this.durationMs = 0,
    this.sourceWidth,
    this.sourceHeight,
    this.outputDirectory,
  });

  final GenerativeCapability capability;

  /// Text prompt for text based tools (never leaves the device for local
  /// providers; cloud adapters only send it when the owner configured a key).
  final String prompt;
  final int width;
  final int height;

  /// Media file for analysis tools (never sent anywhere by local providers).
  final String? mediaPath;
  final int durationMs;

  /// Source dimensions for [GenerativeCapability.autoReframe].
  final int? sourceWidth;
  final int? sourceHeight;

  /// Folder for generated files (colour backgrounds, frames).
  final String? outputDirectory;
}

/// Output of [GenerativeProvider.generate].
class GenerativeResult {
  const GenerativeResult({
    required this.providerId,
    required this.capability,
    required this.summary,
    this.imagePath,
    this.colors = const [],
    this.transform,
    this.markers = const [],
    this.cutTimesMs = const [],
    this.thumbnailTimeMs,
    this.thumbnailScore,
    this.data = const {},
  });

  final String providerId;
  final GenerativeCapability capability;

  /// One line describing what was produced.
  final String summary;

  /// Generated image file (colour background).
  final String? imagePath;

  /// Colours used by a colour background (`#RRGGBB`).
  final List<String> colors;

  /// Reframe transform (auto reframe).
  final ClipTransform? transform;

  /// Beat markers with strength.
  final List<BeatMarker> markers;

  /// Cut times in milliseconds derived from [markers].
  final List<int> cutTimesMs;

  /// Best thumbnail time and its sharpness score.
  final int? thumbnailTimeMs;
  final double? thumbnailScore;
  final JsonMap data;
}

/// Availability of a provider.
class GenerativeProviderStatus {
  const GenerativeProviderStatus({
    required this.configured,
    required this.available,
    required this.reason,
  });

  /// True when the provider can run (local tools are always configured).
  final bool configured;

  /// True when [generate] will run.
  final bool available;

  /// Why the provider is unavailable or limited. Never empty when disabled.
  final String reason;
}

/// Contract of a generative tool provider.
///
/// Local providers run on the device (FFmpeg + Dart analysis). Cloud providers
/// stay disabled and make no network call until the owner connects a key.
abstract interface class GenerativeProvider {
  String get id;
  String get name;
  bool get isLocal;
  List<GenerativeCapability> get capabilities;
  GenerativeProviderStatus status();

  Future<GenerativeResult> generate(GenerativeRequest request);
}
