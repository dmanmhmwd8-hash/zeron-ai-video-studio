part of 'studio_screens.dart';
// -----------------------------------------------------------------------------
// Effects studio
// -----------------------------------------------------------------------------

class _EffectParamSpec {
  const _EffectParamSpec(this.name, this.labelKey, this.min, this.max, {this.divisions, this.choice});
  final String name;
  final String labelKey;
  final double min;
  final double max;
  final int? divisions;
  final List<String>? choice;
}

const Map<String, List<_EffectParamSpec>> _effectParams = {
  'blur': [_EffectParamSpec('radius', 'effectParamRadius', 0.5, 40, divisions: 79)],
  'sharpen': [_EffectParamSpec('amount', 'effectParamAmount', 0, 2, divisions: 40)],
  'vignette': [_EffectParamSpec('strength', 'effectParamStrength', 0.05, 1, divisions: 19)],
  'filmGrain': [_EffectParamSpec('strength', 'effectParamStrength', 1, 60, divisions: 59)],
  'glitch': [_EffectParamSpec('strength', 'effectParamStrength', 0.05, 1, divisions: 19)],
  'chromaticAberration': [_EffectParamSpec('shift', 'effectParamShift', 0.5, 30, divisions: 59)],
  'lightLeak': [_EffectParamSpec('intensity', 'effectParamIntensity', 0.05, 1, divisions: 19)],
  'speedRamp': [
    _EffectParamSpec('startSpeed', 'effectParamStartSpeed', 0.25, 4, divisions: 15),
    _EffectParamSpec('endSpeed', 'effectParamEndSpeed', 0.25, 4, divisions: 15),
  ],
  'mask': [
    _EffectParamSpec('shape', 'effectParamShape', 0, 0, choice: ['circle', 'rectangle']),
    _EffectParamSpec('feather', 'effectParamFeather', 0.005, 0.4, divisions: 39),
  ],
};

String _effectName(AppLocalizations l10n, String type) => switch (type) {
  'blur' => l10n.effectBlur,
  'sharpen' => l10n.effectSharpen,
  'vignette' => l10n.effectVignette,
  'filmGrain' => l10n.effectFilmGrain,
  'glitch' => l10n.effectGlitch,
  'chromaticAberration' => l10n.effectChromatic,
  'lightLeak' => l10n.effectLightLeak,
  'speedRamp' => l10n.effectSpeedRamp,
  'mask' => l10n.effectMask,
  _ => type,
};

String _effectHint(AppLocalizations l10n, String type) => switch (type) {
  'blur' => l10n.effectBlurHint,
  'sharpen' => l10n.effectSharpenHint,
  'vignette' => l10n.effectVignetteHint,
  'filmGrain' => l10n.effectFilmGrainHint,
  'glitch' => l10n.effectGlitchHint,
  'chromaticAberration' => l10n.effectChromaticHint,
  'lightLeak' => l10n.effectLightLeakHint,
  'speedRamp' => l10n.effectSpeedRampHint,
  'mask' => l10n.effectMaskHint,
  _ => '',
};

String _presetName(AppLocalizations l10n, String id) => switch (id) {
  'cinematic' => l10n.effectPresetCinematic,
  'dreamy' => l10n.effectPresetDreamy,
  'vhs' => l10n.effectPresetVhs,
  'noir' => l10n.effectPresetNoir,
  'punch' => l10n.effectPresetPunch,
  'slowMotion' => l10n.effectPresetSlowMotion,
  'rampIn' => l10n.effectPresetRampIn,
  'rampOut' => l10n.effectPresetRampOut,
  'portraitMask' => l10n.effectPresetPortraitMask,
  _ => id,
};

/// Effects studio: adds real visual effects and presets to a clip, edits
/// their parameters and shows which effects are simplified in the preview.
class EffectsStudioScreen extends StatefulWidget {
  const EffectsStudioScreen({super.key, required this.projectId, this.autosaveDebounce = const Duration(milliseconds: 700)});

  final String projectId;
  final Duration autosaveDebounce;

  @override
  State<EffectsStudioScreen> createState() => _EffectsStudioScreenState();
}

class _EffectsStudioScreenState extends State<EffectsStudioScreen> {
  StudioController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final controller = _createController(context, widget.projectId, widget.autosaveDebounce);
    _controller = controller;
    controller.load();
  }

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.flushAndDispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = _controller;
    if (controller == null) {
      return Scaffold(appBar: AppBar(title: Text(l10n.effectsStudioTitle)), body: const Center(child: CircularProgressIndicator()));
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _StudioScaffold(
        screenKey: const ValueKey('effectsScreen'),
        title: l10n.effectsStudioTitle,
        controller: controller,
        projectId: widget.projectId,
        children: (context, l10n, project, theme) {
          final clips = controller.visualClips(project);
          if (clips.isEmpty) {
            return [_card(key: const ValueKey('effectsEmpty'), child: Text(l10n.effectsNoClips))];
          }
          return [
            _clipCard(context, l10n, controller, clips, theme),
            const SizedBox(height: AppSpacing.sm),
            _presetCard(context, l10n, controller, theme),
            const SizedBox(height: AppSpacing.sm),
            _addCard(context, l10n, controller, theme),
            const SizedBox(height: AppSpacing.sm),
            _effectsList(context, l10n, controller, theme),
          ];
        },
      ),
    );
  }

  Widget _clipCard(BuildContext context, AppLocalizations l10n, StudioController controller, List<TimelineClip> clips, ThemeData theme) {
    final selected = clips.any((c) => c.id == controller.selectedClipId) ? controller.selectedClipId : clips.first.id;
    final effects = selected == clips.first.id && controller.selectedClipId != clips.first.id ? const <EffectInstance>[] : controller.selectedEffects;
    final simplified = [
      for (final e in effects)
        if (e.enabled && effectPreviewSupportFor(e.effectType) != EffectPreviewSupport.full) _effectName(l10n, e.effectType),
    ];
    return _card(
      key: const ValueKey('effectsClipCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.effectsAppliesTo, style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary)),
          DropdownButton<String>(
            key: const ValueKey('effectsClip'),
            value: selected,
            isExpanded: true,
            items: [for (final clip in clips) DropdownMenuItem(value: clip.id, child: Text(clip.label ?? clip.id))],
            onChanged: controller.selectClip,
          ),
          if (simplified.isNotEmpty)
            Text(
              l10n.effectsPreviewNote(simplified.join(', ')),
              key: const ValueKey('effectsPreviewNote'),
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning),
            ),
        ],
      ),
    );
  }

  Widget _presetCard(BuildContext context, AppLocalizations l10n, StudioController controller, ThemeData theme) {
    return _card(
      key: const ValueKey('effectsPresetsCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, l10n.effectsPresets),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final preset in kEffectPresets)
                ActionChip(
                  key: ValueKey('effectsPreset-${preset.id}'),
                  label: Text(_presetName(l10n, preset.id)),
                  onPressed: () => controller.applyPreset(preset.id),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _addCard(BuildContext context, AppLocalizations l10n, StudioController controller, ThemeData theme) {
    return _card(
      key: const ValueKey('effectsAddCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, l10n.effectsAddTitle),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final info in kEffectCatalog)
                ActionChip(
                  key: ValueKey('effectsAdd-${info.type}'),
                  avatar: const Icon(Symbols.auto_awesome_rounded, size: 16),
                  label: Text(_effectName(l10n, info.type)),
                  onPressed: () => controller.addEffect(info.type),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _effectsList(BuildContext context, AppLocalizations l10n, StudioController controller, ThemeData theme) {
    final effects = controller.selectedEffects;
    if (effects.isEmpty) {
      return _card(key: const ValueKey('effectsNone'), child: Text(l10n.effectsNone, style: theme.textTheme.bodySmall));
    }
    return Column(
      key: const ValueKey('effectsList'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _sectionTitle(context, l10n.effectsAppliesTo)),
            TextButton.icon(
              key: const ValueKey('effectsClear'),
              onPressed: controller.clearEffects,
              icon: const Icon(Symbols.delete_sweep_rounded, size: 18),
              label: Text(l10n.effectsClear),
            ),
          ],
        ),
        for (final effect in effects) ...[
          _card(
            key: ValueKey('effectsItem-${effect.id}'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(_effectName(l10n, effect.effectType), style: theme.textTheme.titleSmall)),
                    Switch(
                      key: ValueKey('effectsEnabled-${effect.id}'),
                      value: effect.enabled,
                      onChanged: (value) => controller.toggleEffect(effect.id, value),
                    ),
                    IconButton(
                      key: ValueKey('effectsRemove-${effect.id}'),
                      tooltip: l10n.effectsRemove,
                      onPressed: () => controller.removeEffect(effect.id),
                      icon: const Icon(Symbols.close_rounded, size: 18),
                    ),
                  ],
                ),
                Text(_effectHint(l10n, effect.effectType), style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textTertiary)),
                if (effectPreviewSupportFor(effect.effectType) != EffectPreviewSupport.full)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      l10n.editorPreviewSimplified,
                      key: ValueKey('effectsBadge-${effect.id}'),
                      style: theme.textTheme.labelSmall?.copyWith(color: AppColors.warning),
                    ),
                  ),
                const SizedBox(height: AppSpacing.xs),
                ..._paramRows(context, l10n, controller, effect, theme),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
        ],
      ],
    );
  }

  List<Widget> _paramRows(BuildContext context, AppLocalizations l10n, StudioController controller, EffectInstance effect, ThemeData theme) {
    final specs = _effectParams[effect.effectType] ?? const <_EffectParamSpec>[];
    final rows = <Widget>[];
    for (final spec in specs) {
      final label = switch (spec.labelKey) {
        'effectParamRadius' => l10n.effectParamRadius,
        'effectParamAmount' => l10n.effectParamAmount,
        'effectParamStrength' => l10n.effectParamStrength,
        'effectParamShift' => l10n.effectParamShift,
        'effectParamIntensity' => l10n.effectParamIntensity,
        'effectParamShape' => l10n.effectParamShape,
        'effectParamFeather' => l10n.effectParamFeather,
        'effectParamStartSpeed' => l10n.effectParamStartSpeed,
        'effectParamEndSpeed' => l10n.effectParamEndSpeed,
        _ => spec.labelKey,
      };
      if (spec.choice != null) {
        final current = effectChoice(effect, spec.name, spec.choice!, spec.choice!.first);
        rows.add(
          Row(
            children: [
              SizedBox(width: 128, child: Text(label, style: theme.textTheme.bodySmall)),
              SegmentedButton<String>(
                key: ValueKey('effectsShape-${effect.id}'),
                segments: [
                  for (final choice in spec.choice!)
                    ButtonSegment(
                      value: choice,
                      label: Text(choice == 'rectangle' ? l10n.effectShapeRectangle : l10n.effectShapeCircle),
                    ),
                ],
                selected: {current},
                showSelectedIcon: false,
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) controller.updateEffectParams(effect.id, {spec.name: selection.first});
                },
              ),
            ],
          ),
        );
        continue;
      }
      final value = effectNumber(effect, spec.name, (spec.min + spec.max) / 2, spec.min, spec.max);
      rows.add(
        _SliderRow(
          key: ValueKey('effectsParam-${effect.id}-${spec.name}'),
          label: label,
          value: value,
          min: spec.min,
          max: spec.max,
          divisions: spec.divisions,
          onChanged: (v) {
            final rounded = (spec.divisions != null && spec.divisions! >= 10) ? (v * 10).roundToDouble() / 10 : v;
            controller.updateEffectParams(effect.id, {spec.name: rounded.clamp(spec.min, spec.max)});
          },
        ),
      );
    }
    return rows;
  }
}

// -----------------------------------------------------------------------------
// Generative studio
// -----------------------------------------------------------------------------

/// Generative tools screen: the local on-device provider (colour background,
/// auto reframe, beat markers, thumbnail picker) and the optional cloud
/// adapters, which stay disabled and make no network call until a key exists.
class GenerativeStudioScreen extends StatefulWidget {
  const GenerativeStudioScreen({super.key, required this.projectId, this.autosaveDebounce = const Duration(milliseconds: 700)});

  final String projectId;
  final Duration autosaveDebounce;

  @override
  State<GenerativeStudioScreen> createState() => _GenerativeStudioScreenState();
}

class _GenerativeStudioScreenState extends State<GenerativeStudioScreen> {
  StudioController? _controller;
  final TextEditingController _prompt = TextEditingController();
  TextDirection _promptDirection = TextDirection.ltr;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final controller = _createController(context, widget.projectId, widget.autosaveDebounce);
    _controller = controller;
    controller.load();
  }

  @override
  void dispose() {
    _prompt.dispose();
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.flushAndDispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = _controller;
    if (controller == null) {
      return Scaffold(appBar: AppBar(title: Text(l10n.generativeStudioTitle)), body: const Center(child: CircularProgressIndicator()));
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _StudioScaffold(
        screenKey: const ValueKey('generativeScreen'),
        title: l10n.generativeStudioTitle,
        controller: controller,
        projectId: widget.projectId,
        children: (context, l10n, project, theme) => [
          _promptCard(context, l10n, controller, theme),
          const SizedBox(height: AppSpacing.sm),
          _localToolsCard(context, l10n, controller, theme),
          const SizedBox(height: AppSpacing.sm),
          _providersCard(context, l10n, controller, theme),
          if (controller.generativeResult != null || controller.generativeError != null) ...[
            const SizedBox(height: AppSpacing.sm),
            _resultCard(context, l10n, controller, theme),
          ],
        ],
      ),
    );
  }

  Widget _promptCard(BuildContext context, AppLocalizations l10n, StudioController controller, ThemeData theme) {
    return _card(
      key: const ValueKey('generativePromptCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, l10n.generativePrompt),
          const SizedBox(height: AppSpacing.xs),
          Directionality(
            textDirection: _promptDirection,
            child: TextField(
              key: const ValueKey('generativePrompt'),
              controller: _prompt,
              textDirection: _promptDirection,
              decoration: InputDecoration(hintText: l10n.generativePromptHint, isDense: true),
              onChanged: (value) {
                final next = textDirectionFor(value);
                if (next != _promptDirection) setState(() => _promptDirection = next);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _localToolsCard(BuildContext context, AppLocalizations l10n, StudioController controller, ThemeData theme) {
    final provider = controller.localProvider;
    final status = controller.providerStatus(provider);
    final busy = controller.generating;
    final clip = controller.selectedClip;
    return _card(
      key: const ValueKey('generativeToolsCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Symbols.computer_rounded, size: 18),
              const SizedBox(width: AppSpacing.xs),
              Expanded(child: Text(provider.name, style: theme.textTheme.titleSmall)),
            ],
          ),
          const SizedBox(height: 4),
          Text(status.reason, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textTertiary)),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              FilledButton.tonalIcon(
                key: const ValueKey('generativeColorBg'),
                onPressed: busy ? null : () => unawaited(controller.runGenerative(GenerativeCapability.textToColorBackground, prompt: _prompt.text)),
                icon: const Icon(Symbols.gradient_rounded, size: 18),
                label: Text(l10n.generativeColorBg),
              ),
              FilledButton.tonalIcon(
                key: const ValueKey('generativeReframe'),
                onPressed: busy || clip == null ? null : () => unawaited(controller.runGenerative(GenerativeCapability.autoReframe)),
                icon: const Icon(Symbols.crop_rounded, size: 18),
                label: Text(l10n.generativeReframe),
              ),
              FilledButton.tonalIcon(
                key: const ValueKey('generativeBeats'),
                onPressed: busy || clip == null ? null : () => unawaited(controller.runGenerative(GenerativeCapability.beatSyncMarkers)),
                icon: const Icon(Symbols.graphic_eq_rounded, size: 18),
                label: Text(l10n.generativeBeats),
              ),
              FilledButton.tonalIcon(
                key: const ValueKey('generativeThumbnail'),
                onPressed: busy || clip == null ? null : () => unawaited(controller.runGenerative(GenerativeCapability.thumbnailPicker)),
                icon: const Icon(Symbols.image_rounded, size: 18),
                label: Text(l10n.generativeThumbnail),
              ),
            ],
          ),
          if (busy) ...[
            const SizedBox(height: AppSpacing.xs),
            const LinearProgressIndicator(),
          ],
        ],
      ),
    );
  }

  Widget _providersCard(BuildContext context, AppLocalizations l10n, StudioController controller, ThemeData theme) {
    return _card(
      key: const ValueKey('generativeProvidersCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, l10n.generativeProviders),
          const SizedBox(height: AppSpacing.xs),
          for (final provider in controller.providers) _providerRow(context, l10n, controller, provider, theme),
        ],
      ),
    );
  }

  Widget _providerRow(BuildContext context, AppLocalizations l10n, StudioController controller, GenerativeProvider provider, ThemeData theme) {
    final status = controller.providerStatus(provider);
    return Padding(
      key: ValueKey('generativeProvider-${provider.id}'),
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(provider.isLocal ? Symbols.computer_rounded : Symbols.cloud_rounded, size: 16),
              const SizedBox(width: AppSpacing.xs),
              Expanded(child: Text(provider.name, style: theme.textTheme.bodyMedium)),
              Text(
                provider.isLocal ? l10n.generativeOnDevice : l10n.generativeCloud,
                style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary),
              ),
            ],
          ),
          Text(
            status.reason,
            key: ValueKey('generativeProviderStatus-${provider.id}'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: status.available ? AppColors.textSecondary : AppColors.textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _resultCard(BuildContext context, AppLocalizations l10n, StudioController controller, ThemeData theme) {
    final result = controller.generativeResult;
    return _card(
      key: const ValueKey('generativeResultCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, l10n.generativeResult),
          const SizedBox(height: AppSpacing.xs),
          if (controller.generativeError != null)
            Text(
              controller.generativeError!,
              key: const ValueKey('generativeError'),
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
            ),
          if (result != null) ...[
            Text(result.summary, key: const ValueKey('generativeResult'), style: theme.textTheme.bodySmall),
            if (result.capability == GenerativeCapability.beatSyncMarkers && controller.markers.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                l10n.generativeApplyBeats,
                style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary),
              ),
              const SizedBox(height: AppSpacing.xs),
              FilledButton.icon(
                key: const ValueKey('generativeApplyBeats'),
                onPressed: controller.applyBeatMarkers,
                icon: const Icon(Symbols.content_cut_rounded, size: 18),
                label: Text(l10n.generativeApplyBeats),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
