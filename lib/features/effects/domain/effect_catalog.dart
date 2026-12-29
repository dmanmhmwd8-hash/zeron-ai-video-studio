import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// How much of an effect the live preview shows.
///
/// * [full]: the preview runs the same idea as the export (blur, vignette,
///   light leak).
/// * [simplified]: the preview shows an approximation or nothing; the preview
///   is badged and the export applies the exact FFmpeg filter.
/// * [exportOnly]: the preview does not show it; the export applies it.
enum EffectPreviewSupport { full, simplified, exportOnly }

/// One real visual effect of the Phase 6 effects engine.
class EffectInfo {
  const EffectInfo({
    required this.type,
    required this.nameKey,
    required this.previewSupport,
    this.descriptionKey,
  });

  /// Stable id stored in `EffectInstance.effectType`.
  final String type;

  /// ARB key of the display name.
  final String nameKey;

  /// ARB key of a one-line description.
  final String? descriptionKey;
  final EffectPreviewSupport previewSupport;
}

/// The effects the export engine can really render with FFmpeg filters.
const List<EffectInfo> kEffectCatalog = [
  EffectInfo(
    type: 'blur',
    nameKey: 'effectBlur',
    descriptionKey: 'effectBlurHint',
    previewSupport: EffectPreviewSupport.full,
  ),
  EffectInfo(
    type: 'sharpen',
    nameKey: 'effectSharpen',
    descriptionKey: 'effectSharpenHint',
    previewSupport: EffectPreviewSupport.simplified,
  ),
  EffectInfo(
    type: 'vignette',
    nameKey: 'effectVignette',
    descriptionKey: 'effectVignetteHint',
    previewSupport: EffectPreviewSupport.full,
  ),
  EffectInfo(
    type: 'filmGrain',
    nameKey: 'effectFilmGrain',
    descriptionKey: 'effectFilmGrainHint',
    previewSupport: EffectPreviewSupport.simplified,
  ),
  EffectInfo(
    type: 'glitch',
    nameKey: 'effectGlitch',
    descriptionKey: 'effectGlitchHint',
    previewSupport: EffectPreviewSupport.simplified,
  ),
  EffectInfo(
    type: 'chromaticAberration',
    nameKey: 'effectChromatic',
    descriptionKey: 'effectChromaticHint',
    previewSupport: EffectPreviewSupport.simplified,
  ),
  EffectInfo(
    type: 'lightLeak',
    nameKey: 'effectLightLeak',
    descriptionKey: 'effectLightLeakHint',
    previewSupport: EffectPreviewSupport.full,
  ),
  EffectInfo(
    type: 'speedRamp',
    nameKey: 'effectSpeedRamp',
    descriptionKey: 'effectSpeedRampHint',
    previewSupport: EffectPreviewSupport.exportOnly,
  ),
  EffectInfo(
    type: 'mask',
    nameKey: 'effectMask',
    descriptionKey: 'effectMaskHint',
    previewSupport: EffectPreviewSupport.simplified,
  ),
];

EffectInfo? effectInfoFor(String type) {
  for (final info in kEffectCatalog) {
    if (info.type == type) return info;
  }
  return null;
}

EffectPreviewSupport effectPreviewSupportFor(String type) =>
    effectInfoFor(type)?.previewSupport ?? EffectPreviewSupport.exportOnly;

/// Reads a numeric parameter of [effect] with a default and range clamp.
double effectNumber(EffectInstance effect, String name, double fallback, double min, double max) {
  final raw = effect.params[name];
  final value = raw is num ? raw.toDouble() : (raw is String ? double.tryParse(raw) : null) ?? fallback;
  if (!value.isFinite) return fallback;
  return value.clamp(min, max).toDouble();
}

/// Reads a text / choice parameter of [effect].
String effectChoice(EffectInstance effect, String name, List<String> choices, String fallback) {
  final raw = effect.params[name];
  if (raw is String && choices.contains(raw)) return raw;
  return fallback;
}

/// A named effect preset: one or more effects added together.
class EffectPreset {
  const EffectPreset({required this.id, required this.nameKey, required this.effects});

  final String id;
  final String nameKey;
  final List<EffectPresetItem> effects;
}

class EffectPresetItem {
  const EffectPresetItem(this.type, [this.params = const {}]);

  final String type;
  final JsonMap params;
}

/// Library of effect presets. Each one is a real chain of the effects above.
const List<EffectPreset> kEffectPresets = [
  EffectPreset(
    id: 'cinematic',
    nameKey: 'effectPresetCinematic',
    effects: [
      EffectPresetItem('vignette', {'strength': 0.6}),
      EffectPresetItem('filmGrain', {'strength': 10}),
    ],
  ),
  EffectPreset(
    id: 'dreamy',
    nameKey: 'effectPresetDreamy',
    effects: [
      EffectPresetItem('blur', {'radius': 6}),
      EffectPresetItem('lightLeak', {'intensity': 0.5}),
    ],
  ),
  EffectPreset(
    id: 'vhs',
    nameKey: 'effectPresetVhs',
    effects: [
      EffectPresetItem('chromaticAberration', {'shift': 4}),
      EffectPresetItem('glitch', {'strength': 0.5}),
      EffectPresetItem('filmGrain', {'strength': 18}),
    ],
  ),
  EffectPreset(
    id: 'noir',
    nameKey: 'effectPresetNoir',
    effects: [
      EffectPresetItem('filmGrain', {'strength': 22}),
      EffectPresetItem('vignette', {'strength': 0.75}),
    ],
  ),
  EffectPreset(
    id: 'punch',
    nameKey: 'effectPresetPunch',
    effects: [
      EffectPresetItem('sharpen', {'amount': 0.6}),
    ],
  ),
  EffectPreset(
    id: 'slowMotion',
    nameKey: 'effectPresetSlowMotion',
    effects: [
      EffectPresetItem('speedRamp', {'startSpeed': 0.5, 'endSpeed': 0.5}),
    ],
  ),
  EffectPreset(
    id: 'rampIn',
    nameKey: 'effectPresetRampIn',
    effects: [
      EffectPresetItem('speedRamp', {'startSpeed': 0.5, 'endSpeed': 2.0}),
    ],
  ),
  EffectPreset(
    id: 'rampOut',
    nameKey: 'effectPresetRampOut',
    effects: [
      EffectPresetItem('speedRamp', {'startSpeed': 2.0, 'endSpeed': 0.5}),
    ],
  ),
  EffectPreset(
    id: 'portraitMask',
    nameKey: 'effectPresetPortraitMask',
    effects: [
      EffectPresetItem('mask', {'shape': 'circle', 'feather': 0.08}),
    ],
  ),
];

EffectPreset? effectPresetFor(String id) {
  for (final preset in kEffectPresets) {
    if (preset.id == id) return preset;
  }
  return null;
}

/// Builds [EffectInstance] objects for [preset] with ids from [newId].
List<EffectInstance> effectInstancesForPreset(EffectPreset preset, String Function() newId) {
  return [
    for (final item in preset.effects)
      EffectInstance(id: newId(), effectType: item.type, params: Map<String, Object?>.from(item.params)),
  ];
}

/// Default parameters of one effect instance of [type].
JsonMap defaultEffectParams(String type) => switch (type) {
  'blur' => {'radius': 6.0},
  'sharpen' => {'amount': 0.5},
  'vignette' => {'strength': 0.5},
  'filmGrain' => {'strength': 14.0},
  'glitch' => {'strength': 0.5},
  'chromaticAberration' => {'shift': 4.0},
  'lightLeak' => {'intensity': 0.5},
  'speedRamp' => {'startSpeed': 0.5, 'endSpeed': 2.0},
  'mask' => {'shape': 'circle', 'feather': 0.08},
  _ => const {},
};
