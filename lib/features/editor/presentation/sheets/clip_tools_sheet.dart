import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/features/editor/application/editor_workspace_controller.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/editor_labels.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/timeline/keyframe_eval.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_transitions.dart';

/// Bottom sheet with the Phase 3 clip tools: precise trim, speed and pitch,
/// transform and crop, colour, transition to the next clip and keyframes.
/// Every change goes through the timeline commands, so undo/redo works and
/// autosave stores it.
class ClipToolsSheet extends StatefulWidget {
  const ClipToolsSheet({super.key, required this.controller, required this.clipId, required this.onRun});

  final EditorWorkspaceController controller;
  final String clipId;
  final void Function(VoidCallback action) onRun;

  @override
  State<ClipToolsSheet> createState() => _ClipToolsSheetState();
}

class _ClipToolsSheetState extends State<ClipToolsSheet> {
  final TextEditingController _trimIn = TextEditingController();
  final TextEditingController _trimOut = TextEditingController();
  final Map<String, double> _pending = {};
  String _keyframeProperty = KeyframeProperties.opacity;
  bool _trimInitialized = false;

  EditorWorkspaceController get _controller => widget.controller;

  TimelineClip? get _clip {
    final project = _controller.project;
    if (project == null) return null;
    return findClip(project, widget.clipId)?.clip;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_trimInitialized) return;
    final clip = _clip;
    if (clip == null) return;
    _trimInitialized = true;
    _trimIn.text = '${clip.startInSourceMs}';
    _trimOut.text = '${clip.startInSourceMs + clip.durationMs}';
  }

  @override
  void dispose() {
    _trimIn.dispose();
    _trimOut.dispose();
    super.dispose();
  }

  double _val(String key, double actual) => _pending[key] ?? actual;

  void _apply(VoidCallback action) {
    _pending.removeWhere((_, _) => true);
    widget.onRun(action);
  }

  // ---------------------------------------------------------------------------
  // Trim
  // ---------------------------------------------------------------------------

  void _nudgeTrim(TimelineClip clip, {required bool isIn, required int direction}) {
    final frame = math.max(1, frameDurationMs(clip.timelineDurationMs <= 0 ? 30 : (_controller.project?.settings.fps ?? 30)));
    final step = math.max(1, (frame * clip.speed).round());
    final field = isIn ? _trimIn : _trimOut;
    final current = int.tryParse(field.text) ?? (isIn ? clip.startInSourceMs : clip.startInSourceMs + clip.durationMs);
    field.text = '${math.max(0, current + direction * step)}';
  }

  void _applyTrim(TimelineClip clip) {
    final inMs = int.tryParse(_trimIn.text.trim());
    final outMs = int.tryParse(_trimOut.text.trim());
    if (inMs == null || outMs == null) return;
    final sourceStart = inMs;
    final sourceEnd = outMs;
    if (sourceEnd <= sourceStart) return;
    final speed = clip.speed <= 0 ? 1.0 : clip.speed;
    final newTimelineStart = clip.timelineStartMs + ((sourceStart - clip.startInSourceMs) / speed).round();
    final newDuration = math.max(1, ((sourceEnd - sourceStart) / speed).round());
    _apply(
      () => _controller.trimClip(
        clip.id,
        newTimelineStartMs: newTimelineStart,
        newTimelineEndMs: newTimelineStart + newDuration,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Transform helpers
  // ---------------------------------------------------------------------------

  void _setTransform(TimelineClip clip, ClipTransform next) {
    _apply(() => _controller.setClipTransform(clip.id, next));
  }

  ClipCrop _cropForAspect(ClipCrop current, double frameAspect, double targetAspect) {
    final visibleW = current.visibleWidthFraction;
    final visibleH = current.visibleHeightFraction;
    final currentAspect = (visibleW * frameAspect) / math.max(0.01, visibleH);
    if (currentAspect > targetAspect) {
      // Too wide: crop left and right.
      final newW = (visibleH * targetAspect / frameAspect).clamp(0.1, 1.0);
      final trim = (visibleW - newW) / 2;
      return current.copyWith(left: (current.left + trim).clamp(0.0, 0.45), right: (current.right + trim).clamp(0.0, 0.45));
    }
    final newH = (visibleW * frameAspect / targetAspect).clamp(0.1, 1.0);
    final trim = (visibleH - newH) / 2;
    return current.copyWith(top: (current.top + trim).clamp(0.0, 0.45), bottom: (current.bottom + trim).clamp(0.0, 0.45));
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final project = _controller.project;
        final location = project == null ? null : findClip(project, widget.clipId);
        if (project == null || location == null) return const SizedBox.shrink();
        final clip = location.clip;
        final track = location.track;
        final locked = track.locked;
        final isVisual = clip.sourceRef != null || clip.textStyle != null || clip.subtitleStyle != null;
        final isAudio = track.type == TrackType.audio || track.type == TrackType.video;
        final width = MediaQuery.sizeOf(context).width;
        final frame = Size(project.settings.resolution.width.toDouble(), project.settings.resolution.height.toDouble());

        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.88),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.md + MediaQuery.viewInsetsOf(context).bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.editorTools, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  clipText(clip).isNotEmpty ? clipText(clip) : (clip.label ?? ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: AppSpacing.sm),

                // ---- Trim ----------------------------------------------------
                _sectionTitle(theme, l10n.editorTrim),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('toolsTrimIn'),
                        controller: _trimIn,
                        enabled: !locked,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: l10n.editorTrimIn, isDense: true),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('toolsTrimInPrev'),
                      tooltip: l10n.editorFrameStep,
                      onPressed: locked ? null : () => _nudgeTrim(clip, isIn: true, direction: -1),
                      icon: const Icon(Symbols.chevron_left_rounded),
                    ),
                    IconButton(
                      key: const ValueKey('toolsTrimInNext'),
                      tooltip: l10n.editorFrameStep,
                      onPressed: locked ? null : () => _nudgeTrim(clip, isIn: true, direction: 1),
                      icon: const Icon(Symbols.chevron_right_rounded),
                    ),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('toolsTrimOut'),
                        controller: _trimOut,
                        enabled: !locked,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: l10n.editorTrimOut, isDense: true),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('toolsTrimOutPrev'),
                      tooltip: l10n.editorFrameStep,
                      onPressed: locked ? null : () => _nudgeTrim(clip, isIn: false, direction: -1),
                      icon: const Icon(Symbols.chevron_left_rounded),
                    ),
                    IconButton(
                      key: const ValueKey('toolsTrimOutNext'),
                      tooltip: l10n.editorFrameStep,
                      onPressed: locked ? null : () => _nudgeTrim(clip, isIn: false, direction: 1),
                      icon: const Icon(Symbols.chevron_right_rounded),
                    ),
                  ],
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.tonal(
                    key: const ValueKey('toolsTrimApply'),
                    onPressed: locked ? null : () => _applyTrim(clip),
                    child: Text(l10n.editorTrimApply),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),

                // ---- Speed and pitch ----------------------------------------
                _sectionTitle(theme, l10n.editorSpeed),
                _slider(
                  context,
                  key: 'toolsSpeedSlider',
                  label: l10n.editorSpeedValue(formatSpeed(clip.speed)),
                  value: _val('speed', clip.speed).clamp(editorMinSpeed, editorMaxSpeed).toDouble(),
                  min: editorMinSpeed,
                  max: editorMaxSpeed,
                  divisions: 75,
                  enabled: !locked,
                ),
                Text(l10n.editorSpeedPitch, style: theme.textTheme.labelMedium),
                const SizedBox(height: AppSpacing.xxs),
                Wrap(
                  spacing: AppSpacing.xs,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('toolsPitchPreserve'),
                      label: Text(l10n.editorPitchPreserve),
                      selected: clipPitchMode(clip) == pitchModePreserve,
                      onSelected: locked ? null : (_) => _apply(() => _controller.setClipPitchMode(clip.id, pitchModePreserve)),
                    ),
                    ChoiceChip(
                      key: const ValueKey('toolsPitchChange'),
                      label: Text(l10n.editorPitchChange),
                      selected: clipPitchMode(clip) == pitchModeChange,
                      onSelected: locked ? null : (_) => _apply(() => _controller.setClipPitchMode(clip.id, pitchModeChange)),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),

                // ---- Transform and crop -------------------------------------
                _sectionTitle(theme, l10n.editorTransform),
                Text(l10n.editorTransformHint, style: theme.textTheme.bodySmall),
                _slider(
                  context,
                  key: 'toolsPositionX',
                  label: '${l10n.editorPositionX}: ${_val('px', clip.transform.positionX).toStringAsFixed(2)}',
                  value: _val('px', clip.transform.positionX).clamp(-1.0, 1.0).toDouble(),
                  min: -1,
                  max: 1,
                  divisions: 40,
                  enabled: !locked,
                  onDone: (v) => _setTransform(clip, clip.transform.copyWith(positionX: v)),
                ),
                _slider(
                  context,
                  key: 'toolsPositionY',
                  label: '${l10n.editorPositionY}: ${_val('py', clip.transform.positionY).toStringAsFixed(2)}',
                  value: _val('py', clip.transform.positionY).clamp(-1.0, 1.0).toDouble(),
                  min: -1,
                  max: 1,
                  divisions: 40,
                  enabled: !locked,
                  onDone: (v) => _setTransform(clip, clip.transform.copyWith(positionY: v)),
                ),
                _slider(
                  context,
                  key: 'toolsScale',
                  label: '${l10n.editorScale}: ${_val('scale', clip.transform.scaleX.abs()).toStringAsFixed(2)}×',
                  value: _val('scale', clip.transform.scaleX.abs()).clamp(0.2, 3.0).toDouble(),
                  min: 0.2,
                  max: 3,
                  divisions: 56,
                  enabled: !locked,
                  onDone: (v) {
                    final signX = clip.transform.scaleX.isNegative ? -1.0 : 1.0;
                    final signY = clip.transform.scaleY.isNegative ? -1.0 : 1.0;
                    _setTransform(clip, clip.transform.copyWith(scaleX: v * signX, scaleY: v * signY));
                  },
                ),
                _slider(
                  context,
                  key: 'toolsRotation',
                  label: '${l10n.editorRotation}: ${_val('rot', clip.transform.rotationDeg).round()}°',
                  value: _val('rot', clip.transform.rotationDeg).clamp(-180.0, 180.0).toDouble(),
                  min: -180,
                  max: 180,
                  divisions: 72,
                  enabled: !locked,
                  onDone: (v) => _setTransform(clip, clip.transform.copyWith(rotationDeg: v)),
                ),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('toolsFlipH'),
                      onPressed: locked ? null : () => _setTransform(clip, clip.transform.copyWith(scaleX: -clip.transform.scaleX)),
                      icon: const Icon(Symbols.flip_rounded, size: 18),
                      label: Text(l10n.editorFlipH),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('toolsFlipV'),
                      onPressed: locked ? null : () => _setTransform(clip, clip.transform.copyWith(scaleY: -clip.transform.scaleY)),
                      icon: const Icon(Symbols.flip_rounded, size: 18),
                      label: Text(l10n.editorFlipV),
                    ),
                    ActionChip(
                      key: const ValueKey('toolsTransformReset'),
                      label: Text(l10n.editorCropReset),
                      onPressed: locked ? null : () => _setTransform(clip, ClipTransform.identity),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(l10n.editorCropPreset, style: theme.textTheme.labelMedium),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  children: [
                    for (final preset in const [('none', null, 1.0), ('9:16', 9 / 16, 9 / 16), ('1:1', 1.0, 1.0), ('4:5', 4 / 5, 4 / 5), ('16:9', 16 / 9, 16 / 9)])
                      ActionChip(
                        key: ValueKey('toolsCrop-${preset.$1}'),
                        label: Text(preset.$2 == null ? l10n.editorCropNone : preset.$1),
                        onPressed: locked
                            ? null
                            : () {
                                if (preset.$2 == null) {
                                  _setTransform(clip, clip.transform.copyWith(crop: ClipCrop.none));
                                } else {
                                  final frameAspect = frame.width / math.max(1.0, frame.height);
                                  _setTransform(clip, clip.transform.copyWith(crop: _cropForAspect(clip.transform.crop, frameAspect, preset.$3)));
                                }
                              },
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),

                // ---- Colour ---------------------------------------------------
                if (isVisual) ...[
                  _sectionTitle(theme, l10n.editorColor),
                  _colorSlider(context, clip, l10n, 'exposure', l10n.editorColorExposure, (c) => c.exposure, (c, v) => c.copyWith(exposure: v), -1, 1, locked),
                  _colorSlider(context, clip, l10n, 'contrast', l10n.editorColorContrast, (c) => c.contrast, (c, v) => c.copyWith(contrast: v), -1, 1, locked),
                  _colorSlider(context, clip, l10n, 'saturation', l10n.editorColorSaturation, (c) => c.saturation, (c, v) => c.copyWith(saturation: v), -1, 1, locked),
                  _colorSlider(context, clip, l10n, 'temperature', l10n.editorColorTemperature, (c) => c.temperature, (c, v) => c.copyWith(temperature: v), -1, 1, locked),
                  _colorSlider(context, clip, l10n, 'tint', l10n.editorColorTint, (c) => c.tint, (c, v) => c.copyWith(tint: v), -1, 1, locked),
                  _colorSlider(context, clip, l10n, 'sharpen', l10n.editorColorSharpen, (c) => c.sharpen, (c, v) => c.copyWith(sharpen: v), 0, 1, locked),
                  _colorSlider(context, clip, l10n, 'vignette', l10n.editorColorVignette, (c) => c.vignette, (c, v) => c.copyWith(vignette: v), 0, 1, locked),
                  Text(l10n.editorColorPresets, style: theme.textTheme.labelMedium),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xxs,
                    children: [
                      for (final preset in _colorPresets)
                        ActionChip(
                          key: ValueKey('toolsColorPreset-${preset.$1}'),
                          label: Text(_colorPresetLabel(l10n, preset.$1)),
                          onPressed: locked ? null : () => _apply(() => _controller.setClipColor(clip.id, preset.$2)),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(l10n.editorColorPreviewNote, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textTertiary)),
                  const SizedBox(height: AppSpacing.sm),
                ],

                // ---- Transition -----------------------------------------------
                _sectionTitle(theme, l10n.editorTransition),
                ..._transitionSection(context, clip, track, l10n, locked, theme, width),
                const SizedBox(height: AppSpacing.sm),

                // ---- Keyframes ------------------------------------------------
                _sectionTitle(theme, l10n.editorKeyframes),
                Text(l10n.editorKeyframeApplied, style: theme.textTheme.bodySmall),
                const SizedBox(height: AppSpacing.xxs),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DropdownButton<String>(
                      key: const ValueKey('toolsKeyframeProperty'),
                      value: _keyframeProperty,
                      items: [
                        for (final p in [...KeyframeProperties.common, if (isVisual) ...KeyframeProperties.color, if (!isAudio) KeyframeProperties.volume])
                          if (p != KeyframeProperties.volume || isAudio)
                            DropdownMenuItem(value: p, child: Text(_keyframeLabel(l10n, p))),
                      ],
                      onChanged: locked ? null : (v) => setState(() => _keyframeProperty = v ?? KeyframeProperties.opacity),
                    ),
                    FilledButton.tonalIcon(
                      key: const ValueKey('toolsKeyframeAdd'),
                      onPressed: locked ? null : () => _addKeyframeAtPlayhead(clip),
                      icon: const Icon(Symbols.add_rounded, size: 18),
                      label: Text(l10n.editorKeyframeAdd),
                    ),
                  ],
                ),
                if (clip.keyframes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                    child: Text(l10n.editorKeyframeNone, style: theme.textTheme.bodySmall),
                  )
                else
                  for (final k in clip.keyframes)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${_keyframeLabel(l10n, k.property)} · ${formatEditorTime(k.timeMs)} · ${k.value.toStringAsFixed(2)}',
                              style: theme.textTheme.labelMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            key: ValueKey('toolsKeyframeEarlier-${k.id}'),
                            visualDensity: VisualDensity.compact,
                            tooltip: '−100 ms',
                            onPressed: locked ? null : () => _apply(() => _controller.moveKeyframe(clip.id, k.id, k.timeMs - 100)),
                            icon: const Icon(Symbols.chevron_left_rounded, size: 18),
                          ),
                          IconButton(
                            key: ValueKey('toolsKeyframeLater-${k.id}'),
                            visualDensity: VisualDensity.compact,
                            tooltip: '+100 ms',
                            onPressed: locked ? null : () => _apply(() => _controller.moveKeyframe(clip.id, k.id, k.timeMs + 100)),
                            icon: const Icon(Symbols.chevron_right_rounded, size: 18),
                          ),
                          TextButton(
                            key: ValueKey('toolsKeyframeInterp-${k.id}'),
                            onPressed: locked ? null : () => _cycleInterpolation(clip, k),
                            child: Text(_interpLabel(l10n, k.interpolation)),
                          ),
                          IconButton(
                            key: ValueKey('toolsKeyframeRemove-${k.id}'),
                            visualDensity: VisualDensity.compact,
                            tooltip: l10n.editorKeyframeRemove,
                            onPressed: locked ? null : () => _apply(() => _controller.removeKeyframe(clip.id, k.id)),
                            icon: const Icon(Symbols.delete_outline_rounded, size: 18),
                          ),
                        ],
                      ),
                    ),
                const SizedBox(height: AppSpacing.sm),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sectionTitle(ThemeData theme, String text) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxs),
    child: Text(text, style: theme.textTheme.titleSmall),
  );

  /// Slider with a local pending value; the command runs once on release.
  Widget _slider(
    BuildContext context, {
    required String key,
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required bool enabled,
    void Function(double value)? onDone,
  }) {
    return Row(
      children: [
        Expanded(
          child: Slider(
            key: ValueKey('$key-slider'),
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: label,
            onChanged: !enabled ? null : (v) => setState(() => _pending[key] = v),
            onChangeEnd: !enabled
                ? null
                : (v) {
                    setState(() => _pending.remove(key));
                    if (onDone != null) {
                      onDone(v);
                    } else if (key == 'toolsSpeedSlider') {
                      _apply(() => _controller.setClipSpeed(widget.clipId, v));
                    }
                  },
          ),
        ),
        SizedBox(
          width: 118,
          child: Text(label, style: Theme.of(context).textTheme.labelSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }

  Widget _colorSlider(
    BuildContext context,
    TimelineClip clip,
    AppLocalizations l10n,
    String field,
    String label,
    double Function(ColorAdjustments c) read,
    ColorAdjustments Function(ColorAdjustments c, double v) write,
    double min,
    double max,
    bool locked,
  ) {
    final base = clip.color ?? const ColorAdjustments();
    final key = 'toolsColor-$field';
    final actual = read(base);
    return _slider(
      context,
      key: key,
      label: '$label: ${_val(key, actual).toStringAsFixed(2)}',
      value: _val(key, actual).clamp(min, max).toDouble(),
      min: min,
      max: max,
      divisions: 40,
      enabled: !locked,
      onDone: (v) => _apply(() => _controller.setClipColor(clip.id, write(base, v))),
    );
  }

  // ---------------------------------------------------------------------------
  // Transitions
  // ---------------------------------------------------------------------------

  List<Widget> _transitionSection(
    BuildContext context,
    TimelineClip clip,
    TimelineTrack track,
    AppLocalizations l10n,
    bool locked,
    ThemeData theme,
    double width,
  ) {
    TimelineClip? next;
    for (final candidate in track.clips) {
      if (candidate.id != clip.id && clipsAreAdjacent(clip, candidate)) {
        next = candidate;
        break;
      }
    }
    if (next == null) {
      return [Text(l10n.editorTransitionNeedsNeighbour, style: theme.textTheme.bodySmall)];
    }
    final to = next;
    TransitionInstance? existing;
    for (final t in track.transitions) {
      if (t.fromClipId == clip.id && t.toClipId == to.id) existing = t;
    }
    final currentKind = existing == null ? null : transitionKindFromId(existing.transitionType);
    final maxDur = math.max(minTransitionMs, math.min(maxTransitionMs, math.min(clip.timelineDurationMs, to.timelineDurationMs)));
    final durKey = 'toolsTransitionMs';
    final actualDur = (existing?.durationMs ?? 500).clamp(minTransitionMs, maxDur).toDouble();
    final displayDur = _val(durKey, actualDur).clamp(minTransitionMs.toDouble(), maxDur.toDouble()).toDouble();

    void choose(TransitionKind? kind) {
      if (kind == null) {
        _apply(() => _controller.removeTransition(trackId: track.id, fromClipId: clip.id, toClipId: to.id));
      } else {
        final ms = _pending[durKey]?.round() ?? existing?.durationMs ?? 500;
        _apply(
          () => _controller.setTransition(
            trackId: track.id,
            fromClipId: clip.id,
            toClipId: to.id,
            transitionId: transitionKindId(kind),
            durationMs: ms,
          ),
        );
      }
    }

    return [
      Wrap(
        spacing: AppSpacing.xs,
        runSpacing: AppSpacing.xxs,
        children: [
          ChoiceChip(
            key: const ValueKey('toolsTransition-none'),
            label: Text(l10n.editorTransitionNone),
            selected: existing == null,
            onSelected: locked ? null : (_) => choose(null),
          ),
          for (final kind in TransitionKind.values)
            ChoiceChip(
              key: ValueKey('toolsTransition-${transitionKindId(kind)}'),
              label: Text(_transitionLabel(l10n, kind)),
              selected: currentKind == kind,
              onSelected: locked ? null : (_) => choose(kind),
            ),
        ],
      ),
      if (existing != null)
        _slider(
          context,
          key: durKey,
          label: '${l10n.editorTransitionDuration}: ${formatEditorTime(displayDur.round())}',
          value: displayDur,
          min: minTransitionMs.toDouble(),
          max: maxDur.toDouble(),
          divisions: math.max(1, ((maxDur - minTransitionMs) / 100).round()),
          enabled: !locked,
          onDone: (v) => _apply(
            () => _controller.setTransition(
              trackId: track.id,
              fromClipId: clip.id,
              toClipId: to.id,
              transitionId: existing!.transitionType,
              durationMs: v.round(),
            ),
          ),
        ),
    ];
  }

  // ---------------------------------------------------------------------------
  // Keyframes
  // ---------------------------------------------------------------------------

  void _addKeyframeAtPlayhead(TimelineClip clip) {
    final local = (_controller.playheadMs - clip.timelineStartMs).clamp(0, math.max(0, clip.timelineDurationMs - 1)).toInt();
    _apply(() => _controller.upsertKeyframe(clip.id, property: _keyframeProperty, timeMs: local));
  }

  void _cycleInterpolation(TimelineClip clip, Keyframe k) {
    final next = switch (k.interpolation) {
      KeyframeInterpolation.linear => KeyframeInterpolation.easeInOut,
      KeyframeInterpolation.easeInOut => KeyframeInterpolation.step,
      _ => KeyframeInterpolation.linear,
    };
    final updated = [for (final other in clip.keyframes) other.id == k.id ? other.copyWith(interpolation: next) : other];
    _apply(() => _controller.setClipKeyframes(clip.id, updated));
  }

  String _interpLabel(AppLocalizations l10n, KeyframeInterpolation i) => switch (i) {
    KeyframeInterpolation.linear => l10n.editorKeyframeLinear,
    KeyframeInterpolation.step => l10n.editorKeyframeStep,
    _ => l10n.editorKeyframeEaseInOut,
  };

  String _keyframeLabel(AppLocalizations l10n, String property) => switch (property) {
    KeyframeProperties.opacity => l10n.editorOpacity,
    KeyframeProperties.volume => l10n.editorVolume,
    KeyframeProperties.positionX => l10n.editorPositionX,
    KeyframeProperties.positionY => l10n.editorPositionY,
    KeyframeProperties.scaleX => l10n.editorScale,
    KeyframeProperties.scaleY => l10n.editorScale,
    KeyframeProperties.rotation => l10n.editorRotation,
    KeyframeProperties.exposure => l10n.editorColorExposure,
    KeyframeProperties.contrast => l10n.editorColorContrast,
    KeyframeProperties.saturation => l10n.editorColorSaturation,
    KeyframeProperties.temperature => l10n.editorColorTemperature,
    KeyframeProperties.tint => l10n.editorColorTint,
    KeyframeProperties.highlights => l10n.editorKeyframeProperty,
    KeyframeProperties.shadows => l10n.editorKeyframeProperty,
    KeyframeProperties.vibrance => l10n.editorKeyframeProperty,
    KeyframeProperties.fade => l10n.editorKeyframeProperty,
    KeyframeProperties.vignette => l10n.editorColorVignette,
    KeyframeProperties.sharpen => l10n.editorColorSharpen,
    _ => property,
  };

  String _transitionLabel(AppLocalizations l10n, TransitionKind kind) => switch (kind) {
    TransitionKind.crossDissolve => l10n.editorTransitionCrossDissolve,
    TransitionKind.fadeToBlack => l10n.editorTransitionFadeToBlack,
    TransitionKind.slide => l10n.editorTransitionSlide,
    TransitionKind.wipe => l10n.editorTransitionWipe,
    TransitionKind.zoom => l10n.editorTransitionZoom,
  };

  static const List<(String, ColorAdjustments?)> _colorPresets = [
    ('none', null),
    ('warm', ColorAdjustments(temperature: 0.35, saturation: 0.1, contrast: 0.08)),
    ('cool', ColorAdjustments(temperature: -0.35, saturation: 0.05)),
    ('vivid', ColorAdjustments(saturation: 0.45, contrast: 0.2, exposure: 0.05)),
    ('mono', ColorAdjustments(saturation: -1, contrast: 0.15)),
    ('cinematic', ColorAdjustments(contrast: 0.2, saturation: -0.15, temperature: -0.1, vignette: 0.35)),
    ('faded', ColorAdjustments(fade: 0.3, contrast: -0.15, saturation: -0.1, exposure: 0.05)),
  ];

  String _colorPresetLabel(AppLocalizations l10n, String id) => switch (id) {
    'warm' => l10n.editorColorPresetWarm,
    'cool' => l10n.editorColorPresetCool,
    'vivid' => l10n.editorColorPresetVivid,
    'mono' => l10n.editorColorPresetMono,
    'cinematic' => l10n.editorColorPresetCinematic,
    'faded' => l10n.editorColorPresetFaded,
    _ => l10n.editorColorPresetNone,
  };
}
