part of 'editor_screen.dart';
class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 24,
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
      color: AppColors.outlineSoft,
    );
  }
}

class _SaveIndicator extends StatelessWidget {
  const _SaveIndicator({required this.saveState});

  final EditorSaveState saveState;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.textSecondary);
    final Widget child;
    switch (saveState) {
      case EditorSaveState.idle:
        child = const SizedBox.shrink();
      case EditorSaveState.saving:
        child = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Symbols.sync_rounded, size: 15, color: AppColors.textSecondary),
            const SizedBox(width: 4),
            Text(l10n.editorSaving, style: style),
          ],
        );
      case EditorSaveState.saved:
        child = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Symbols.check_circle_rounded, size: 15, color: AppColors.success),
            const SizedBox(width: 4),
            Text(l10n.editorSaved, style: style),
          ],
        );
      case EditorSaveState.failed:
        child = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Symbols.error_rounded, size: 15, color: AppColors.error),
            const SizedBox(width: 4),
            Text(l10n.editorSaveFailed, style: style?.copyWith(color: AppColors.error)),
          ],
        );
    }
    return Padding(
      key: const ValueKey('editorSaveState'),
      padding: const EdgeInsets.only(right: AppSpacing.xs),
      child: child,
    );
  }
}

/// Bottom sheet with the editable properties of one clip and its track.
class _ClipInspectorSheet extends StatefulWidget {
  const _ClipInspectorSheet({required this.controller, required this.clipId, required this.onRun});

  final EditorWorkspaceController controller;
  final String clipId;
  final void Function(VoidCallback action) onRun;

  @override
  State<_ClipInspectorSheet> createState() => _ClipInspectorSheetState();
}

class _ClipInspectorSheetState extends State<_ClipInspectorSheet> {
  TextEditingController? _textController;
  double? _volume;
  double? _opacity;

  @override
  void initState() {
    super.initState();
    final clip = _clip();
    if (clip != null) {
      _volume = clip.volume;
      _opacity = clip.opacity;
      if (_hasText(clip)) _textController = TextEditingController(text: clipText(clip));
    }
  }

  @override
  void dispose() {
    _textController?.dispose();
    super.dispose();
  }

  TimelineClip? _clip() {
    final project = widget.controller.project;
    if (project == null) return null;
    return findClip(project, widget.clipId)?.clip;
  }

  bool _hasText(TimelineClip clip) =>
      clip.textStyle != null || clip.subtitleStyle != null || clip.extensions['text'] is String;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final project = controller.project;
        final location = project == null ? null : findClip(project, widget.clipId);
        if (project == null || location == null) return const SizedBox.shrink();
        final clip = location.clip;
        final track = location.track;
        final trackIndex = project.tracks.indexOf(track);
        final locked = track.locked;
        final hasText = _hasText(clip);

        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.md + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.editorClipSettings, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  clipText(clip).isNotEmpty ? clipText(clip) : (clip.label ?? ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: AppSpacing.sm),

                // Speed.
                Text(l10n.editorSpeed, style: theme.textTheme.titleSmall),
                const SizedBox(height: AppSpacing.xxs),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  children: [
                    for (final speed in const [0.5, 1.0, 1.5, 2.0])
                      ChoiceChip(
                        key: ValueKey('editorSpeed-${formatSpeed(speed)}'),
                        label: Text(l10n.editorSpeedValue(formatSpeed(speed))),
                        selected: (clip.speed - speed).abs() < 0.001,
                        onSelected: locked ? null : (_) => widget.onRun(() => controller.setClipSpeed(widget.clipId, speed)),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),

                // Volume.
                Row(
                  children: [
                    Text(l10n.editorVolume, style: theme.textTheme.titleSmall),
                    Expanded(
                      child: Slider(
                        key: const ValueKey('editorVolumeSlider'),
                        value: (_volume ?? clip.volume).clamp(0.0, 2.0).toDouble(),
                        min: 0,
                        max: 2,
                        divisions: 40,
                        label: '${(_volume ?? clip.volume).toStringAsFixed(2)}×',
                        onChanged: locked ? null : (v) => setState(() => _volume = (v * 20).round() / 20),
                        onChangeEnd: locked
                            ? null
                            : (v) {
                                final value = (v * 20).round() / 20;
                                setState(() => _volume = value);
                                widget.onRun(() => controller.setClipVolume(widget.clipId, value));
                              },
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${(_volume ?? clip.volume).toStringAsFixed(2)}×',
                        textAlign: TextAlign.end,
                        style: theme.textTheme.labelMedium,
                      ),
                    ),
                  ],
                ),

                // Opacity.
                Row(
                  children: [
                    Text(l10n.editorOpacity, style: theme.textTheme.titleSmall),
                    Expanded(
                      child: Slider(
                        key: const ValueKey('editorOpacitySlider'),
                        value: (_opacity ?? clip.opacity).clamp(0.0, 1.0).toDouble(),
                        min: 0,
                        max: 1,
                        divisions: 20,
                        onChanged: locked ? null : (v) => setState(() => _opacity = (v * 20).round() / 20),
                        onChangeEnd: locked
                            ? null
                            : (v) {
                                final value = (v * 20).round() / 20;
                                setState(() => _opacity = value);
                                widget.onRun(() => controller.setClipOpacity(widget.clipId, value));
                              },
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${((_opacity ?? clip.opacity) * 100).round()}%',
                        textAlign: TextAlign.end,
                        style: theme.textTheme.labelMedium,
                      ),
                    ),
                  ],
                ),

                SwitchListTile(
                  key: const ValueKey('editorClipEnabled'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.editToggleClip, style: theme.textTheme.titleSmall),
                  value: clip.enabled,
                  onChanged: locked ? null : (value) => widget.onRun(() => controller.setClipEnabled(widget.clipId, value)),
                ),

                // Text content.
                if (hasText) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(l10n.editorTextLabel, style: theme.textTheme.titleSmall),
                  const SizedBox(height: AppSpacing.xxs),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('editorClipText'),
                          controller: _textController,
                          enabled: !locked,
                          maxLines: 2,
                          minLines: 1,
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(hintText: l10n.editorAddTextHint),
                          onSubmitted: (value) => widget.onRun(() => controller.setClipText(widget.clipId, value.trim())),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      FilledButton(
                        key: const ValueKey('editorClipTextApply'),
                        onPressed: locked
                            ? null
                            : () {
                                final value = _textController?.text.trim() ?? '';
                                widget.onRun(() => controller.setClipText(widget.clipId, value));
                              },
                        child: Text(l10n.editorApply),
                      ),
                    ],
                  ),
                ],

                const SizedBox(height: AppSpacing.md),
                const Divider(),
                const SizedBox(height: AppSpacing.sm),

                // Track actions.
                Row(
                  children: [
                    Expanded(
                      child: Text(track.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                    ),
                    IconButton(
                      key: const ValueKey('editorMoveTrackUp'),
                      tooltip: l10n.editorMoveTrackUp,
                      onPressed: trackIndex > 0 ? () => widget.onRun(() => controller.moveTrack(track.id, -1)) : null,
                      icon: const Icon(Symbols.keyboard_arrow_up_rounded),
                    ),
                    IconButton(
                      key: const ValueKey('editorMoveTrackDown'),
                      tooltip: l10n.editorMoveTrackDown,
                      onPressed: trackIndex < project.tracks.length - 1
                          ? () => widget.onRun(() => controller.moveTrack(track.id, 1))
                          : null,
                      icon: const Icon(Symbols.keyboard_arrow_down_rounded),
                    ),
                    TextButton.icon(
                      key: const ValueKey('editorRemoveTrack'),
                      onPressed: () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (dialogContext) => AlertDialog(
                            title: Text(l10n.editorRemoveTrackTitle),
                            content: Text(l10n.editorRemoveTrackBody),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(dialogContext).pop(false),
                                child: Text(l10n.actionCancel),
                              ),
                              FilledButton(
                                key: const ValueKey('editorRemoveTrackConfirm'),
                                onPressed: () => Navigator.of(dialogContext).pop(true),
                                child: Text(l10n.editorRemoveTrack),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true && context.mounted) {
                          Navigator.of(context).pop();
                          widget.onRun(() => controller.removeTrack(track.id));
                        }
                      },
                      icon: const Icon(Symbols.delete_outline_rounded, size: 18),
                      label: Text(l10n.editorRemoveTrack),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Prompt for the text of a new text clip. Owns its [TextEditingController] so
/// it lives exactly as long as the dialog route, including the exit animation.
class _AddTextDialog extends StatefulWidget {
  const _AddTextDialog({required this.l10n});

  final AppLocalizations l10n;

  @override
  State<_AddTextDialog> createState() => _AddTextDialogState();
}

class _AddTextDialogState extends State<_AddTextDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text(l10n.editorAddTextTitle),
      content: TextField(
        key: const ValueKey('editorAddTextField'),
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(hintText: l10n.editorAddTextHint),
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.actionCancel)),
        FilledButton(
          key: const ValueKey('editorAddTextConfirm'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(l10n.editorApply),
        ),
      ],
    );
  }
}
