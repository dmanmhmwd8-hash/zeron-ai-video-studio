import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';

/// Aspect ratio presets offered when a project is created.
enum AspectRatioPreset {
  portrait9x16,
  landscape16x9,
  square1x1,
  portrait4x5,
  cinema21x9,
  custom,
}

/// An aspect ratio stored as two whole numbers in ratio units, for example
/// `9:16` or `4:5`. Custom ratios are stored the same way, so the timeline and
/// render phases never need a separate code path.
class AspectRatioSpec {
  const AspectRatioSpec({required this.width, required this.height});

  /// Returns the fixed ratio for [preset]. Throws for [AspectRatioPreset.custom].
  factory AspectRatioSpec.fromPreset(AspectRatioPreset preset) {
    final spec = presetSpecs[preset];
    if (spec == null) {
      throw ArgumentError.value(preset, 'preset', 'Custom ratio has no fixed value');
    }
    return spec;
  }

  /// The largest ratio unit accepted. Keeps derived pixel sizes sane.
  static const int maxRatioUnit = 999;

  static const AspectRatioSpec portrait9x16 = AspectRatioSpec(width: 9, height: 16);
  static const AspectRatioSpec landscape16x9 = AspectRatioSpec(width: 16, height: 9);
  static const AspectRatioSpec square1x1 = AspectRatioSpec(width: 1, height: 1);
  static const AspectRatioSpec portrait4x5 = AspectRatioSpec(width: 4, height: 5);
  static const AspectRatioSpec cinema21x9 = AspectRatioSpec(width: 21, height: 9);

  static const Map<AspectRatioPreset, AspectRatioSpec> presetSpecs = {
    AspectRatioPreset.portrait9x16: portrait9x16,
    AspectRatioPreset.landscape16x9: landscape16x9,
    AspectRatioPreset.square1x1: square1x1,
    AspectRatioPreset.portrait4x5: portrait4x5,
    AspectRatioPreset.cinema21x9: cinema21x9,
  };

  final int width;
  final int height;

  double get ratio => width / height;
  bool get isLandscape => width > height;
  bool get isSquare => width == height;
  bool get isPortrait => height > width;

  /// Human-readable ratio, for example `9:16`.
  String get label => '$width:$height';

  bool get isValid =>
      width >= 1 &&
      height >= 1 &&
      width <= maxRatioUnit &&
      height <= maxRatioUnit;

  /// The preset that matches this ratio exactly, or [AspectRatioPreset.custom].
  AspectRatioPreset get preset {
    for (final entry in presetSpecs.entries) {
      if (entry.value.width == width && entry.value.height == height) {
        return entry.key;
      }
    }
    return AspectRatioPreset.custom;
  }

  AspectRatioSpec copyWith({int? width, int? height}) =>
      AspectRatioSpec(width: width ?? this.width, height: height ?? this.height);

  factory AspectRatioSpec.fromJson(JsonMap json, {String path = 'aspectRatio'}) {
    return AspectRatioSpec(
      width: JsonRead.integer(json, 'width', path),
      height: JsonRead.integer(json, 'height', path),
    );
  }

  JsonMap toJson() => {'width': width, 'height': height};

  @override
  bool operator ==(Object other) =>
      other is AspectRatioSpec && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'AspectRatioSpec($label)';
}
