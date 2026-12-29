import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';

/// Resolution presets offered when a project is created.
///
/// [shortEdge] is the target size of the smaller frame side. The other side
/// follows from the aspect ratio, so `1080p` gives 1080×1920 for 9:16,
/// 1920×1080 for 16:9 and 1080×1080 for 1:1.
enum ResolutionPreset {
  p480(480, '480p'),
  p720(720, '720p'),
  p1080(1080, '1080p'),
  p1440(1440, '1440p'),
  p4k(2160, '4K'),
  custom(0, 'custom');

  const ResolutionPreset(this.shortEdge, this.jsonName);

  final int shortEdge;

  /// Stable name used in project JSON.
  final String jsonName;

  static ResolutionPreset? fromJsonName(String? name) {
    for (final preset in ResolutionPreset.values) {
      if (preset.jsonName == name) return preset;
    }
    return null;
  }

  /// Presets a user can pick for a new project.
  static const List<ResolutionPreset> selectable = [p480, p720, p1080, p1440, p4k];
}

/// A concrete output resolution: the preset it came from plus the exact pixel
/// size. Both are stored so later phases never need to recompute the size.
class ResolutionSpec {
  const ResolutionSpec({
    required this.preset,
    required this.width,
    required this.height,
  });

  /// Maximum frame side in pixels. 8K wide is far beyond what phones encode.
  static const int maxSide = 8192;

  final ResolutionPreset preset;
  final int width;
  final int height;

  /// Computes the pixel size for [aspectRatio] and [preset]. Both sides are
  /// rounded to even numbers because most video codecs require even sizes.
  factory ResolutionSpec.forRatio(AspectRatioSpec aspectRatio, ResolutionPreset preset) {
    if (preset == ResolutionPreset.custom) {
      throw ArgumentError.value(preset, 'preset', 'Custom resolution has no fixed short edge');
    }
    if (!aspectRatio.isValid) {
      throw ArgumentError.value(aspectRatio, 'aspectRatio', 'Invalid aspect ratio');
    }
    final shortEdge = preset.shortEdge;
    int even(double value) {
      final rounded = (value / 2).round() * 2;
      return rounded < 2 ? 2 : rounded;
    }

    if (aspectRatio.width >= aspectRatio.height) {
      // Landscape or square: the height is the short edge.
      return ResolutionSpec(
        preset: preset,
        width: even(shortEdge * aspectRatio.width / aspectRatio.height),
        height: shortEdge,
      );
    }
    return ResolutionSpec(
      preset: preset,
      width: shortEdge,
      height: even(shortEdge * aspectRatio.height / aspectRatio.width),
    );
  }

  String get label => preset == ResolutionPreset.custom
      ? '${width}x$height'
      : preset.jsonName;

  bool get isValid =>
      width > 0 &&
      height > 0 &&
      width.isEven &&
      height.isEven &&
      width <= maxSide &&
      height <= maxSide;

  double get aspectRatio => width / height;

  factory ResolutionSpec.fromJson(JsonMap json, {String path = 'resolution'}) {
    final presetName = JsonRead.string(json, 'preset', path);
    final width = JsonRead.integer(json, 'width', path);
    final height = JsonRead.integer(json, 'height', path);
    return ResolutionSpec(
      preset: ResolutionPreset.fromJsonName(presetName) ??
          (throw ProjectFormatException(
            'Unknown resolution preset "$presetName"',
            path: '$path.preset',
          )),
      width: width,
      height: height,
    );
  }

  JsonMap toJson() => {
    'preset': preset.jsonName,
    'width': width,
    'height': height,
  };

  @override
  bool operator ==(Object other) =>
      other is ResolutionSpec &&
      other.preset == preset &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(preset, width, height);

  @override
  String toString() => 'ResolutionSpec($label ${width}x$height)';
}
