import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Value kinds an effect parameter can hold.
enum EffectParameterType { number, integer, boolean, color, text, choice }

/// Describes one parameter of an effect.
class EffectParameterDefinition {
  const EffectParameterDefinition({
    required this.name,
    required this.type,
    required this.defaultValue,
    this.min,
    this.max,
    this.choices = const [],
  });

  final String name;
  final EffectParameterType type;
  final Object? defaultValue;
  final double? min;
  final double? max;

  /// Allowed values when [type] is [EffectParameterType.choice].
  final List<String> choices;
}

/// Category shown in the effects browser.
enum EffectCategory { blur, light, color, distortion, stylize, keying, transition }

/// Describes one effect the engine can apply.
class EffectDefinition {
  const EffectDefinition({
    required this.type,
    required this.category,
    required this.parameters,
    this.supportsKeyframes = false,
  });

  /// Stable identifier stored in `EffectInstance.effectType`.
  final String type;
  final EffectCategory category;
  final List<EffectParameterDefinition> parameters;
  final bool supportsKeyframes;
}

/// Describes one transition the engine can render.
class TransitionDefinition {
  const TransitionDefinition({
    required this.type,
    required this.defaultDurationMs,
    this.parameters = const [],
  });

  /// Stable identifier stored in `TransitionInstance.transitionType`.
  final String type;
  final int defaultDurationMs;
  final List<EffectParameterDefinition> parameters;
}

/// Where an effect is attached.
enum EffectScope { project, track, clip }

/// An effect with its parameters resolved for one point in time.
class ResolvedEffect {
  const ResolvedEffect({
    required this.instanceId,
    required this.definition,
    required this.scope,
    required this.params,
    this.progress,
  });

  final String instanceId;
  final EffectDefinition definition;
  final EffectScope scope;

  /// Parameter values after keyframe interpolation.
  final Map<String, dynamic> params;

  /// Progress between 0 and 1 for transition-like effects, otherwise null.
  final double? progress;
}

/// The catalog of visual effects and transitions, and their evaluation.
///
/// Phase 1 defines the contract only. The GPU/FFmpeg effect implementation
/// arrives with the effects phase; it reads [EffectInstance] objects from the
/// project and resolves them with [resolveAt].
abstract interface class EffectsEngine {
  /// Every effect the engine can render.
  List<EffectDefinition> get catalog;

  /// Every transition the engine can render.
  List<TransitionDefinition> get transitions;

  EffectDefinition? definitionFor(String effectType);

  /// Effects active at [timelineMs], ordered from the bottom layer to the
  /// top layer, with parameters interpolated from keyframes.
  List<ResolvedEffect> resolveAt(Project project, int timelineMs);

  /// Same as [resolveAt] but for one specific effect instance, which is
  /// useful for previewing an effect while the user edits its parameters.
  ResolvedEffect? resolveInstance(
    Project project,
    EffectInstance instance, {
    required EffectScope scope,
    required int localMs,
  });
}
