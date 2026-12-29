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
                const SizedBox(height: AppSpacing.sm),
                FilledButton.tonalIcon(
                  key: const ValueKey('toolsApplyTrim'),
                  onPressed: locked ? null : () => _applyTrim(clip),
                  icon: const Icon(Symbols.check_rounded, size: 18),
                  label: Text(l10n.editorApply),
                ),
                const SizedBox(height: AppSpacing.md),

                // ---- Speed and pitch -----------------------------------------
                _sectionTitle(theme, l10n.editorSpeed),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  children: [
                    for (final speed in const [0.5, 1.0, 1.5, 2.0])
                      ChoiceChip(
                        key: ValueKey('toolsSpeed-${formatSpeed(speed)}'),
                        label: Text(l10n.editorSpeedValue(formatSpeed(speed))),
                        selected: (clip.speed - speed).abs() < 0.001,
                        onSelected: locked ? null : (_) => _controller.setClipSpeed(clip.id, speed),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                SegmentedButton<String>(
                  key: const ValueKey('toolsPitchMode'),
                  segments: [
                    ButtonSegment(value: 'preserve', label: Text(l10n.editorPitchPreserve)),
                    ButtonSegment(value: 'change', label: Text(l10n.editorPitchChange)),
                  ],
                  selected: {clip.pitchMode},
                  onSelectionChanged: locked ? null : (selection) => _controller.setClipPitchMode(clip.id, selection.first),
                ),
                const SizedBox(height: AppSpacing.md),

                // ---- Transform ----------------------------------------------
                _sectionTitle(theme, l10n.editorTransform),
                _sliderRow(
                  l10n.editorPositionX,
                  _val('posX', clip.transform.positionX),
                  -1,
                  1,
                  (v) => setState(() => _pending['posX'] = v),
                  (v) => _setTransform(clip, clip.transform.copyWith(positionX: v)),
                  locked,
                ),
                _sliderRow(
                  l10n.editorPositionY,
                  _val('posY', clip.transform.positionY),
                  -1,
                  1,
                  (v) => setState(() => _pending['posY'] = v),
                  (v) => _setTransform(clip, clip.transform.copyWith(positionY: v)),
                  locked,
                ),
                _sliderRow(
                  l10n.editorScale,
                  _val('scale', clip.transform.scaleX),
                  0.1,
                  4,
                  (v) => setState(() => _pending['scale'] = v),
                  (v) => _setTransform(clip, clip.transform.copyWith(scaleX: v, scaleY: v)),
                  locked,
                ),
                _sliderRow(
                  l10n.editorRotation,
                  _val('rotation', clip.transform.rotationDeg.toDouble()),
                  -180,
                  180,
                  (v) => setState(() => _pending['rotation'] = v),
                  (v) => _setTransform(clip, clip.transform.copyWith(rotationDeg: v.round())),
                  locked,
                ),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  children: [
                    for (final preset in const [('16:9', 16 / 9), ('9:16', 9 / 16), ('1:1', 1.0), ('4:3', 4 / 3)])
                      ActionChip(
                        key: ValueKey('toolsCrop-${preset.$1}'),
                        label: Text(preset.$1),
                        onPressed: locked ? null : () => _setTransform(clip, clip.transform.copyWith(crop: _cropForAspect(clip.transform.crop, frame.width / frame.height, preset.$2))),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),

                // ---- Colour --------------------------------------------------
                _sectionTitle(theme, l10n.editorColor),
                _sliderRow(
                  l10n.editorExposure,
                  _val('exposure', (clip.color?.exposure ?? 0)),
                  -2,
                  2,
                  (v) => setState(() => _pending['exposure'] = v),
                  (v) => _controller.setClipColor(clip.id, (clip.color ?? ColorAdjustments.neutral).copyWith(exposure: v)),
                  locked,
                ),
                _sliderRow(
                  l10n.editorContrast,
                  _val('contrast', (clip.color?.contrast ?? 0)),
                  -1,
                  1,
                  (v) => setState(() => _pending['contrast'] = v),
                  (v) => _controller.setClipColor(clip.id, (clip.color ?? ColorAdjustments.neutral).copyWith(contrast: v)),
                  locked,
                ),
                _sliderRow(
                  l10n.editorSaturation,
                  _val('saturation', (clip.color?.saturation ?? 0)),
                  -1,
                  1,
                  (v) => setState(() => _pending['saturation'] = v),
                  (v) => _controller.setClipColor(clip.id, (clip.color ?? ColorAdjustments.neutral).copyWith(saturation: v)),
                  locked,
                ),
                const SizedBox(height: AppSpacing.md),

                // ---- Transition ---------------------------------------------
                _sectionTitle(theme, l10n.editorTransition),
                Builder(
                  builder: (context) {
                    final project = _controller.project;
                    final location = project == null ? null : findClip(project, widget.clipId);
                    final track = location?.track;
                    final nextClip = track == null ? null : _nextClip(track, clip);
                    if (nextClip == null) return Text(l10n.editorNoNextClip, style: theme.textTheme.bodySmall);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButton<String>(
                          key: const ValueKey('toolsTransitionType'),
                          value: _transitionFor(track!, clip, nextClip)?.effectId,
                          items: [
                            for (final effect in kTransitionEffects)
                              DropdownMenuItem(value: effect.id, child: Text(effect.label)),
                          ],
                          onChanged: locked ? null : (id) {
                            if (id == null) return;
                            _controller.setTransition(
                              trackId: track.id,
                              fromClipId: clip.id,
                              toClipId: nextClip.id,
                              transitionId: id,
                              durationMs: _transitionFor(track, clip, nextClip)?.durationMs ?? 500,
                            );
                          },
                        ),
                        Slider(
                          key: const ValueKey('toolsTransitionDuration'),
                          value: (_transitionFor(track, clip, nextClip)?.durationMs ?? 500).toDouble(),
                          min: 100,
                          max: 2000,
                          divisions: 19,
                          label: '${_transitionFor(track, clip, nextClip)?.durationMs ?? 500} ms',
                          onChanged: locked ? null : (v) {
                            final id = _transitionFor(track, clip, nextClip)?.effectId ?? kTransitionEffects.first.id;
                            _controller.setTransition(
                              trackId: track.id,
                              fromClipId: clip.id,
                              toClipId: nextClip.id,
                              transitionId: id,
                              durationMs: v.round(),
                            );
                          },
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: AppSpacing.md),

                // ---- Keyframes ----------------------------------------------
                _sectionTitle(theme, l10n.editorKeyframes),
                DropdownButton<String>(
                  key: const ValueKey('toolsKeyframeProperty'),
                  value: _keyframeProperty,
                  items: [
                    for (final property in KeyframeProperties.all)
                      DropdownMenuItem(value: property, child: Text(property)),
                  ],
                  onChanged: locked ? null : (value) => setState(() => _keyframeProperty = value ?? _keyframeProperty),
                ),
                const SizedBox(height: AppSpacing.xs),
                FilledButton.tonalIcon(
                  key: const ValueKey('toolsAddKeyframe'),
                  onPressed: locked ? null : () => _controller.upsertKeyframe(clip.id, property: _keyframeProperty, timeMs: 0),
                  icon: const Icon(Symbols.add_rounded, size: 18),
                  label: Text(l10n.editorAddKeyframe),
                ),
                const SizedBox(height: AppSpacing.sm),
                for (final keyframe in clip.keyframes)
                  ListTile(
                    title: Text('${keyframe.property} @ ${keyframe.timeMs} ms'),
                    subtitle: Text('value: ${keyframe.value?.toStringAsFixed(3) ?? '-'}'),
                    trailing: IconButton(
                      icon: const Icon(Symbols.delete_rounded),
                      onPressed: locked ? null : () => _controller.removeKeyframe(clip.id, keyframe.id),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  TimelineClip? _nextClip(TimelineTrack track, TimelineClip clip) {
    final index = track.clips.indexWhere((c) => c.id == clip.id);
    if (index < 0 || index + 1 >= track.clips.length) return null;
    return track.clips[index + 1];
  }

  TransitionInstance? _transitionFor(TimelineTrack track, TimelineClip from, TimelineClip to) {
    return track.transitions.firstWhere(
      (t) => t.fromClipId == from.id && t.toClipId == to.id,
      orElse: () => TransitionInstance(id: '', fromClipId: from.id, toClipId: to.id, effectId: kTransitionEffects.first.id, durationMs: 500),
    );
  }

  Widget _sectionTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
      child: Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
    );
  }

  Widget _sliderRow(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
    ValueChanged<double> onChangeEnd,
    bool locked,
  ) {
    return Row(
      children: [
        SizedBox(width: 84, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            onChanged: locked ? null : onChanged,
            onChangeEnd: locked ? null : onChangeEnd,
          ),
        ),
        SizedBox(width: 44, child: Text(value.toStringAsFixed(2), textAlign: TextAlign.end, style: Theme.of(context).textTheme.labelSmall)),
      ],
    );
  }
}
