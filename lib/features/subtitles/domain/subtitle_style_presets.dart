import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Style id of the standard subtitle style.
const String kDefaultSubtitleStyleId = 'default';

/// One built-in subtitle style. The three presets are real styles: applying a
/// preset writes the style into `project.extensions.subtitleStyles` and points
/// the cues at it.
class SubtitleStylePreset {
  const SubtitleStylePreset({required this.id, required this.nameKey, required this.style});

  final String id;

  /// ARB key of the preset name.
  final String nameKey;
  final SubtitleStyleSpec style;
}

abstract final class SubtitleStylePresets {
  /// Standard: white text with a black outline and a soft box, bottom centre.
  static const SubtitleStylePreset standard = SubtitleStylePreset(
    id: kDefaultSubtitleStyleId,
    nameKey: 'subtitlePresetStandard',
    style: SubtitleStyleSpec(
      fontSize: 26,
      fontWeight: 600,
      color: '#FFFFFFFF',
      outlineColor: '#FF000000',
      outlineWidth: 3,
      backgroundColor: '#99000000',
      backgroundBox: true,
      position: SubtitlePosition.bottom,
      alignment: SubtitleAlignment.center,
      marginVertical: 0.08,
      shadow: 1,
      shadowColor: '#CC000000',
    ),
  );

  /// Boxed: bold white text in a dark rounded-look box, no outline.
  static const SubtitleStylePreset boxed = SubtitleStylePreset(
    id: 'boxed',
    nameKey: 'subtitlePresetBoxed',
    style: SubtitleStyleSpec(
      fontSize: 26,
      fontWeight: 700,
      color: '#FFFFFFFF',
      outlineColor: '#00000000',
      outlineWidth: 0,
      backgroundColor: '#D9101418',
      backgroundBox: true,
      position: SubtitlePosition.bottom,
      alignment: SubtitleAlignment.center,
      marginVertical: 0.10,
      shadow: 0,
    ),
  );

  /// Karaoke: yellow per-word highlight that follows the word timings.
  static const SubtitleStylePreset karaoke = SubtitleStylePreset(
    id: 'karaoke',
    nameKey: 'subtitlePresetKaraoke',
    style: SubtitleStyleSpec(
      fontSize: 28,
      fontWeight: 700,
      color: '#FFFFFFFF',
      karaoke: true,
      karaokeHighlightColor: '#FFFFD400',
      outlineColor: '#FF000000',
      outlineWidth: 4,
      backgroundColor: '#66000000',
      backgroundBox: false,
      position: SubtitlePosition.bottom,
      alignment: SubtitleAlignment.center,
      marginVertical: 0.08,
      shadow: 2,
    ),
  );

  static const List<SubtitleStylePreset> all = [standard, boxed, karaoke];

  static SubtitleStylePreset? byId(String? id) {
    for (final preset in all) {
      if (preset.id == id) return preset;
    }
    return null;
  }
}

/// Adds the three preset styles to [project] when they are missing. Existing
/// styles with the same name are kept (the user may have changed them).
Project ensurePresetStyles(Project project) {
  final styles = project.extensions.subtitleStyles;
  final missing = <String, SubtitleStyleSpec>{};
  for (final preset in SubtitleStylePresets.all) {
    if (!styles.containsKey(preset.id) && !(preset.id == kDefaultSubtitleStyleId && styles.containsKey('default'))) {
      missing[preset.id] = preset.style;
    }
  }
  if (missing.isEmpty) return project;
  return project.copyWith(
    extensions: project.extensions.copyWith(subtitleStyles: {...styles, ...missing}),
  );
}

/// Style for [styleId]: the named style in the project, else the built-in
/// preset with that name, else the standard preset.
SubtitleStyleSpec resolveSubtitleStyle(Project project, String? styleId) {
  if (styleId != null) {
    final named = project.extensions.subtitleStyles[styleId];
    if (named != null) return named;
    final preset = SubtitleStylePresets.byId(styleId);
    if (preset != null) return preset.style;
  }
  final fallback = project.extensions.subtitleStyles[kDefaultSubtitleStyleId];
  return fallback ?? SubtitleStyleSpec.standard;
}

/// Replaces (or adds) a named style in the project.
Project writeSubtitleStyle(Project project, String styleId, SubtitleStyleSpec style) {
  final styles = {...project.extensions.subtitleStyles, styleId: style};
  return project.copyWith(
    extensions: project.extensions.copyWith(subtitleStyles: styles),
  );
}

/// Project extension helpers for subtitle settings that are not style values.
const String kSubtitleBurnInKey = 'subtitleBurnIn';

bool subtitleBurnInEnabled(Project project) {
  final value = project.extensions.custom[kSubtitleBurnInKey];
  return value is bool ? value : true;
}

Project setSubtitleBurnIn(Project project, bool enabled) {
  final custom = <String, dynamic>{...project.extensions.custom, kSubtitleBurnInKey: enabled};
  return project.copyWith(extensions: project.extensions.copyWith(custom: custom));
}
