import 'dart:async';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/core/platform/window_channel.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/impl/proxy_service.dart';
import 'package:zeron_ai_video_studio/features/desktop/application/editor_shortcuts.dart';
import 'package:zeron_ai_video_studio/features/desktop/presentation/desktop_menu_bar.dart';
import 'package:zeron_ai_video_studio/features/editor/application/editor_playback_controller.dart';
import 'package:zeron_ai_video_studio/features/editor/application/editor_workspace_controller.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/editor_labels.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/player/player_panel.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/sheets/clip_tools_sheet.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/timeline/timeline_geometry.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/timeline/timeline_view.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/l10n_masks/mask_localizations.dart';
import 'package:zeron_ai_video_studio/l10n_quality/quality_localizations.dart';
import 'package:zeron_ai_video_studio/l10n_style/style_localizations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

/// The editing workspace: preview player on top, multi-track timeline below.
///
/// Every timeline edit goes through [EditorWorkspaceController] commands, so
/// undo and redo work and each edit is autosaved through the project
/// repository. Reopening the project restores the exact timeline.
class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  EditorWorkspaceController? _controller;
  EditorPlaybackController? _playback;
  bool _fullscreen = false;
  bool _unavailable = false;
  double _timelineFraction = 0.45;
  String? _lastWindowTitle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null || _unavailable) return;
    final deps = context.read<AppDependencies>();
    final storage = context.read<StorageManager>();
    final repository = context.read<ProjectRepository>();
    final processing = deps.mediaProcessing;
    final previewCache = deps.previewCache;
    final waveformCache = deps.waveformCache;
    final playerFactory = deps.playerFactory;
    if (processing == null || previewCache == null || waveformCache == null || playerFactory == null) {
      _unavailable = true;
      return;
    }
    final proxyService = ProxyService(
      processing: processing,
      proxyPathFor: (projectId, mediaId) => p.join(storage.proxiesDirectory(projectId).path, '$mediaId.mp4'),
    );
    final controller = EditorWorkspaceController(
      projectId: widget.projectId,
      repository: repository,
      storage: storage,
      processing: processing,
      previewCache: previewCache,
      waveformCache: waveformCache,
      proxyService: proxyService,
      trackNameBuilder: (type, number) {
        final l10n = AppLocalizations.of(context);
        return l10n.editorTrackDefaultName(trackTypeLabel(l10n, type), number);
      },
    );
    final playback = EditorPlaybackController(workspace: controller, player: playerFactory());
    controller.onProjectChanged = playback.onProjectChanged;
    controller.onPreviewSourceChanged = playback.onPreviewSourceChanged;
    controller.onProxyFailed = (_) {
      if (!mounted) return;
      showAppSnackBar(context, AppLocalizations.of(context).editorProxyFailed);
    };
    _controller = controller;
    _playback = playback;
    unawaited(controller.load());
  }

  @override
  void dispose() {
    _playback?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _leave() async {
    final controller = _controller;
    if (controller != null) {
      try {
        await controller.flushEdits();
      } catch (_) {}
    }
    if (mounted) context.pop();
  }

  void _showEditError(EngineException error) {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    showAppSnackBar(context, editErrorText(l10n, error.code));
  }

  void _run(VoidCallback action) {
    try {
      action();
    } on EngineException catch (error) {
      _showEditError(error);
    }
  }

  void _onSeek(int ms) {
    final playback = _playback;
    if (playback == null) return;
    unawaited(playback.seekFromUser(ms));
  }

  void _onMoveClip(String clipId, String toTrackId, int timelineStartMs) {
    final controller = _controller;
    if (controller == null) return;
    _run(() => controller.moveClip(clipId, toTrackId: toTrackId, timelineStartMs: timelineStartMs));
  }

  void _onTrimClip(String clipId, {int? newStartMs, int? newEndMs}) {
    final controller = _controller;
    if (controller == null) return;
    _run(() => controller.trimClip(clipId, newTimelineStartMs: newStartMs, newTimelineEndMs: newEndMs));
  }

  void _onTrackButton(String trackId, TrackButtonKind kind) {
    final controller = _controller;
    if (controller == null) return;
    _run(() {
      switch (kind) {
        case TrackButtonKind.mute:
          controller.toggleTrackMuted(trackId);
        case TrackButtonKind.solo:
          controller.toggleTrackSolo(trackId);
        case TrackButtonKind.lock:
          controller.toggleTrackLocked(trackId);
      }
    });
  }

  Future<void> _openAddMediaSheet() async {
    final controller = _controller;
    final project = controller?.project;
    if (controller == null || project == null) return;
    final l10n = AppLocalizations.of(context);
    final media = project.mediaSources;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.editorAddMediaTitle, style: Theme.of(sheetContext).textTheme.titleMedium),
                const SizedBox(height: AppSpacing.sm),
                if (media.isEmpty)
                  EmptyState(
                    icon: Symbols.perm_media_rounded,
                    title: l10n.editorNoMediaTitle,
                    body: l10n.editorNoMediaBody,
                    compact: true,
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final source in media)
                          ListTile(
                            key: ValueKey('editorAddMedia-${source.id}'),
                            leading: Icon(_mediaIcon(source.type)),
                            title: Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(_mediaSubtitle(source)),
                            trailing: const Icon(Symbols.add_rounded),
                            onTap: () {
                              Navigator.of(sheetContext).pop();
                              _run(() => controller.addMediaToTimeline(source));
                            },
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  IconData _mediaIcon(MediaType type) => switch (type) {
    MediaType.video => Symbols.movie_rounded,
    MediaType.image => Symbols.image_rounded,
    MediaType.audio => Symbols.music_note_rounded,
  };

  String _mediaSubtitle(MediaSource source) {
    final typeLabel = switch (source.type) {
      MediaType.video => AppLocalizations.of(context).editorTrackVideo,
      MediaType.image => AppLocalizations.of(context).editorTrackImage,
      MediaType.audio => AppLocalizations.of(context).editorTrackAudio,
    };
    final duration = source.durationMs;
    if (duration != null && duration > 0) {
      return '$typeLabel · ${formatEditorTime(duration)}';
    }
    return typeLabel;
  }

  Future<void> _openAddTextDialog() async {
    final controller = _controller;
    if (controller == null) return;
    final l10n = AppLocalizations.of(context);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _AddTextDialog(l10n: l10n),
    );
    if (value == null || !mounted) return;
    _run(() => controller.addTextClip(text: value.isEmpty ? l10n.editorDefaultText : value));
  }

  Future<void> _openClipTools() async {
    final controller = _controller;
    final clip = controller?.singleSelectedClip;
    if (controller == null || clip == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => ClipToolsSheet(controller: controller, clipId: clip.id, onRun: _run),
    );
  }

  Future<void> _openExport() async {
    final controller = _controller;
    if (controller == null) return;
    await context.push(AppRoutes.exportFor(widget.projectId));
  }

  Future<void> _openClipInspector() async {
    final controller = _controller;
    final clip = controller?.singleSelectedClip;
    if (controller == null || clip == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _ClipInspectorSheet(
        controller: controller,
        clipId: clip.id,
        onRun: _run,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = _controller;
    final playback = _playback;

    if (_unavailable || controller == null || playback == null) {
      return Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: () => context.pop()),
          title: Text(l10n.editorTitle),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Symbols.videocam_off_rounded, size: 40, color: AppColors.textTertiary),
                const SizedBox(height: AppSpacing.sm),
                Text(l10n.editorUnavailableTitle, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  l10n.editorUnavailableBody,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([controller, playback]),
      builder: (context, _) {
        final project = controller.project;
        if (controller.isLoading && project == null) {
          return Scaffold(
            appBar: AppBar(
              leading: BackButton(onPressed: () => context.pop()),
              title: Text(l10n.editorTitle),
            ),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        if (project == null || controller.loadFailed) {
          return Scaffold(
            appBar: AppBar(
              leading: BackButton(onPressed: () => context.pop()),
              title: Text(l10n.editorTitle),
            ),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Symbols.error_rounded, size: 40, color: AppColors.error),
                    const SizedBox(height: AppSpacing.sm),
                    Text(l10n.editorLoadFailedTitle, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      l10n.editorLoadFailedBody,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    FilledButton.tonalIcon(
                      onPressed: () => unawaited(controller.load()),
                      icon: const Icon(Symbols.refresh_rounded, size: 18),
                      label: Text(l10n.actionRetry),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        if (_fullscreen) {
          return Scaffold(
            backgroundColor: Colors.black,
            body: SafeArea(
              child: EditorPlayerPanel(
                controller: controller,
                playback: playback,
                fullscreen: true,
                onTogglePlay: () => unawaited(playback.togglePlay()),
                onStepFrame: (direction) => unawaited(playback.stepFrame(direction)),
                onSeek: _onSeek,
                onToggleMute: () => unawaited(playback.toggleMute()),
                onToggleFullscreen: () => setState(() => _fullscreen = false),
              ),
            ),
          );
        }

        _syncWindowTitle(project.name);
        final scaffold = Scaffold(
          appBar: AppBar(
            leading: BackButton(onPressed: _leave),
            title: Text(project.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              _SaveIndicator(saveState: controller.saveState),
              IconButton(
                key: const ValueKey('editorOpenSubtitles'),
                tooltip: l10n.editorSubtitles,
                onPressed: () => context.push(AppRoutes.subtitlesFor(widget.projectId)),
                icon: const Icon(Symbols.subtitles_rounded),
              ),
              IconButton(
                key: const ValueKey('editorOpenAudio'),
                tooltip: l10n.editorAudio,
                onPressed: () => context.push(AppRoutes.audioFor(widget.projectId)),
                icon: const Icon(Symbols.graphic_eq_rounded),
              ),
              IconButton(
                key: const ValueKey('editorOpenEffects'),
                tooltip: l10n.editorEffects,
                onPressed: () => context.push(AppRoutes.effectsFor(widget.projectId)),
                icon: const Icon(Symbols.auto_awesome_rounded),
              ),
              IconButton(
                key: const ValueKey('editorOpenGenerative'),
                tooltip: l10n.editorGenerative,
                onPressed: () => context.push(AppRoutes.aiToolsFor(widget.projectId)),
                icon: const Icon(Symbols.auto_fix_high_rounded),
              ),
              IconButton(
                key: const ValueKey('editorOpenScenes'),
                tooltip: l10n.scenesTitle,
                onPressed: () => context.push(AppRoutes.scenesFor(widget.projectId)),
                icon: const Icon(Symbols.movie_rounded),
              ),
              IconButton(
                key: const ValueKey('editorOpenCameraSwitch'),
                tooltip: l10n.cameraSwitchTitle,
                onPressed: () => context.push(AppRoutes.cameraSwitchFor(widget.projectId)),
                icon: const Icon(Symbols.video_camera_front_rounded),
              ),
              IconButton(
                key: const ValueKey('editorOpenMasks'),
                tooltip: MaskLocalizations.of(context).masksOpen,
                onPressed: () => context.push(AppRoutes.masksFor(widget.projectId)),
                icon: const Icon(Symbols.blur_on_rounded),
              ),
              IconButton(
                key: const ValueKey('editorOpenQuality'),
                tooltip: QualityLocalizations.of(context).qualityOpen,
                onPressed: () => context.push(AppRoutes.qualityFor(widget.projectId)),
                icon: const Icon(Symbols.palette_rounded),
              ),
              IconButton(
                key: const ValueKey('editorOpenStyle'),
                tooltip: StyleLocalizations.of(context).styleOpen,
                onPressed: () => context.push(AppRoutes.styleFor(widget.projectId)),
                icon: const Icon(Symbols.school_rounded),
              ),
              IconButton(
                key: const ValueKey('editorOpenAiDirector'),
                tooltip: 'المخرج الذكي',
                onPressed: () => context.push(AppRoutes.aiDirectorFor(widget.projectId)),
                icon: const Icon(Icons.movie_creation_rounded),
              ),
              IconButton(
                key: const ValueKey('editorUndo'),
                tooltip: controller.undoLabelKey == null ? l10n.editorUndo : '${l10n.editorUndo} — ${_editLabel(l10n, controller.undoLabelKey!)}',
                onPressed: controller.canUndo ? controller.undo : null,
                icon: const Icon(Symbols.undo_rounded),
              ),
              IconButton(
                key: const ValueKey('editorRedo'),
                tooltip: controller.redoLabelKey == null ? l10n.editorRedo : '${l10n.editorRedo} — ${_editLabel(l10n, controller.redoLabelKey!)}',
                onPressed: controller.canRedo ? controller.redo : null,
                icon: const Icon(Symbols.redo_rounded),
              ),
              const SizedBox(width: AppSpacing.xxs),
            ],
          ),
          body: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 840;
                final player = EditorPlayerPanel(
                  controller: controller,
                  playback: playback,
                  onTogglePlay: () => unawaited(playback.togglePlay()),
                  onStepFrame: (direction) => unawaited(playback.stepFrame(direction)),
                  onSeek: _onSeek,
                  onToggleMute: () => unawaited(playback.toggleMute()),
                  onToggleFullscreen: () => setState(() => _fullscreen = true),
                );
                final timelinePanel = _buildTimelinePanel(context, controller);
                final timeline = isDesktopUi
                    ? GestureDetector(
                        key: const ValueKey('editorTimelineContextTarget'),
                        behavior: HitTestBehavior.translucent,
                        onSecondaryTapDown: (details) => _showTimelineMenu(context, controller, details.globalPosition),
                        child: timelinePanel,
                      )
                    : timelinePanel;
                if (wide && isDesktopUi) {
                  final fraction = _timelineFraction.clamp(0.28, 0.68);
                  return Row(
                    children: [
                      Expanded(flex: ((1 - fraction) * 1000).round(), child: player),
                      MouseRegion(
                        cursor: SystemMouseCursors.resizeColumn,
                        child: GestureDetector(
                          key: const ValueKey('editorPanelResizer'),
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragUpdate: (details) => setState(() {
                            _timelineFraction = (_timelineFraction + details.delta.dx / constraints.maxWidth).clamp(0.28, 0.68);
                          }),
                          child: Container(
                            width: 7,
                            color: AppColors.outlineSoft.withValues(alpha: 0.6),
                            alignment: Alignment.center,
                            child: Container(width: 1, height: 36, color: AppColors.textTertiary),
                          ),
                        ),
                      ),
                      Expanded(flex: (fraction * 1000).round(), child: timeline),
                    ],
                  );
                }
                if (wide) {
                  return Row(
                    children: [
                      Expanded(flex: 5, child: player),
                      const VerticalDivider(width: 1, color: AppColors.outlineSoft),
                      Expanded(flex: 4, child: timeline),
                    ],
                  );
                }
                final timelineHeight = (constraints.maxHeight * 0.42).clamp(210.0, 340.0).toDouble();
                return Column(
                  children: [
                    Expanded(child: player),
                    SizedBox(height: timelineHeight, child: timeline),
                  ],
                );
              },
            ),
          ),
        );
        if (!isDesktopUi) return scaffold;
        return CallbackShortcuts(
          bindings: {
            for (final entry in editorShortcutActivators().entries) entry.key: () => _handleDesktopAction(entry.value),
          },
          child: Focus(
            autofocus: true,
            child: Column(
              children: [
                DesktopMenuBar(actions: _menuActions(context, controller, playback)),
                Expanded(child: scaffold),
              ],
            ),
          ),
        );
      },
    );
  }

  void _syncWindowTitle(String projectName) {
    if (!isDesktopUi) return;
    final title = desktopWindowTitle(projectName);
    if (_lastWindowTitle == title) return;
    _lastWindowTitle = title;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(DesktopWindowChannel.setTitle(title));
    });
  }

  DesktopMenuActions _menuActions(BuildContext context, EditorWorkspaceController controller, EditorPlaybackController playback) {
    final hasSelection = controller.selectedClips.isNotEmpty;
    return DesktopMenuActions(
      onImport: _openAddMediaSheet,
      onExport: () => unawaited(_openExport()),
      onUndo: controller.undo,
      onRedo: controller.redo,
      canUndo: controller.canUndo,
      canRedo: controller.canRedo,
      onSplit: () => _run(controller.splitAtPlayhead),
      onSplitAll: () => _run(controller.splitAllAtPlayhead),
      onDuplicate: controller.duplicateSelected,
      onDelete: controller.deleteSelected,
      onLiftDelete: controller.liftDeleteSelected,
      onLiftDeleteEnabled: hasSelection,
      hasSelection: hasSelection,
      hasClips: controller.project?.tracks.any((t) => t.clips.isNotEmpty) ?? false,
      onTogglePlay: () => unawaited(playback.togglePlay()),
      onZoomIn: controller.zoomIn,
      onZoomOut: controller.zoomOut,
      onZoomReset: () => controller.setPixelsPerSecond(EditorWorkspaceController.defaultPixelsPerSecond),
      onFullscreen: () => setState(() => _fullscreen = !_fullscreen),
      onTools: () => unawaited(_openClipTools()),
      canTools: controller.singleSelectedClip != null,
    );
  }

  void _handleDesktopAction(EditorShortcutAction action) {
    final controller = _controller;
    final playback = _playback;
    if (controller == null) return;
    switch (action) {
      case EditorShortcutAction.split:
        _run(controller.splitAtPlayhead);
      case EditorShortcutAction.splitAll:
        _run(controller.splitAllAtPlayhead);
      case EditorShortcutAction.duplicate:
        controller.duplicateSelected();
      case EditorShortcutAction.deleteRipple:
        controller.deleteSelected();
      case EditorShortcutAction.deleteLift:
        controller.liftDeleteSelected();
      case EditorShortcutAction.undo:
        if (controller.canUndo) controller.undo();
      case EditorShortcutAction.redo:
        if (controller.canRedo) controller.redo();
      case EditorShortcutAction.togglePlay:
        if (playback != null) unawaited(playback.togglePlay());
      case EditorShortcutAction.zoomIn:
        controller.zoomIn();
      case EditorShortcutAction.zoomOut:
        controller.zoomOut();
      case EditorShortcutAction.zoomReset:
        controller.setPixelsPerSecond(EditorWorkspaceController.defaultPixelsPerSecond);
      case EditorShortcutAction.export:
        unawaited(_openExport());
      case EditorShortcutAction.openTools:
        unawaited(_openClipTools());
      case EditorShortcutAction.fullscreen:
        setState(() => _fullscreen = !_fullscreen);
    }
  }

  Future<void> _showTimelineMenu(BuildContext context, EditorWorkspaceController controller, Offset globalPosition) async {
    final l10n = AppLocalizations.of(context);
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final hasSelection = controller.selectedClips.isNotEmpty;
    final hasClips = controller.project?.tracks.any((t) => t.clips.isNotEmpty) ?? false;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1), Offset.zero & overlay.size),
      items: [
        PopupMenuItem(key: const ValueKey('timelineContext-split'), value: 'split', enabled: hasClips, child: Text(l10n.editorSplit)),
        PopupMenuItem(key: const ValueKey('timelineContext-splitAll'), value: 'splitAll', enabled: hasClips, child: Text(l10n.editorSplitAll)),
        PopupMenuItem(key: const ValueKey('timelineContext-duplicate'), value: 'duplicate', enabled: hasSelection, child: Text(l10n.editorDuplicateClip)),
        PopupMenuItem(key: const ValueKey('timelineContext-delete'), value: 'delete', enabled: hasSelection, child: Text(l10n.editorDeleteClip)),
        PopupMenuItem(key: const ValueKey('timelineContext-lift'), value: 'lift', enabled: hasSelection, child: Text(l10n.editorLiftDelete)),
        if (controller.singleSelectedClip != null)
          PopupMenuItem(key: const ValueKey('timelineContext-tools'), value: 'tools', child: Text(l10n.editorTools)),
      ],
    );
    if (!mounted || selected == null) return;
    switch (selected) {
      case 'split':
        _run(controller.splitAtPlayhead);
      case 'splitAll':
        _run(controller.splitAllAtPlayhead);
      case 'duplicate':
        controller.duplicateSelected();
      case 'delete':
        controller.deleteSelected();
      case 'lift':
        controller.liftDeleteSelected();
      case 'tools':
        unawaited(_openClipTools());
    }
  }

  String _editLabel(AppLocalizations l10n, String key) => switch (key) {
    'editAddClip' => l10n.editAddClip,
    'editRemoveClip' => l10n.editRemoveClip,
    'editRippleDelete' => l10n.editRippleDelete,
    'editMoveClip' => l10n.editMoveClip,
    'editTrimClip' => l10n.editTrimClip,
    'editSplit' => l10n.editSplit,
    'editSpeed' => l10n.editSpeed,
    'editVolume' => l10n.editVolume,
    'editOpacity' => l10n.editOpacity,
    'editToggleClip' => l10n.editToggleClip,
    'editText' => l10n.editText,
    'editAddTrack' => l10n.editAddTrack,
    'editRemoveTrack' => l10n.editRemoveTrack,
    'editReorderTracks' => l10n.editReorderTracks,
    'editTrackFlags' => l10n.editTrackFlags,
    'editDuplicateClip' => l10n.editDuplicateClip,
    'editSplitAll' => l10n.editSplitAll,
    'editLiftDelete' => l10n.editLiftDelete,
    'editTransform' => l10n.editTransform,
    'editColor' => l10n.editColor,
    'editKeyframes' => l10n.editKeyframes,
    'editTransition' => l10n.editTransition,
    'editSubtitleStyle' => l10n.editSubtitleStyle,
    'editSubtitleMerge' => l10n.editSubtitleMerge,
    'editSubtitleTranscribe' => l10n.editSubtitleTranscribe,
    'editAudio' => l10n.editAudio,
    'editDucking' => l10n.editDucking,
    'editNormalize' => l10n.editNormalize,
    'editEffects' => l10n.editEffects,
    'editVoiceover' => l10n.editVoiceover,
    _ => l10n.editorEditFailed,
  };

  Widget _buildTimelinePanel(BuildContext context, EditorWorkspaceController controller) {
    final l10n = AppLocalizations.of(context);
    final project = controller.project;
    final hasClips = project != null && project.allClips.isNotEmpty;
    final hasSelection = controller.selectedClipIds.isNotEmpty;
    final singleSelected = controller.singleSelectedClip != null;
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.outlineSoft)),
      ),
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: 2),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('editorSplit'),
                  tooltip: l10n.editorSplit,
                  onPressed: hasClips ? () => _run(controller.splitAtPlayhead) : null,
                  icon: const Icon(Symbols.content_cut_rounded),
                ),
                IconButton(
                  key: const ValueKey('editorDelete'),
                  tooltip: l10n.editorDeleteClip,
                  onPressed: hasSelection ? () => _run(controller.deleteSelected) : null,
                  icon: const Icon(Symbols.delete_rounded),
                ),
                IconButton(
                  key: const ValueKey('editorDuplicate'),
                  tooltip: l10n.editorDuplicateClip,
                  onPressed: hasSelection ? () => _run(controller.duplicateSelected) : null,
                  icon: const Icon(Symbols.copy_all_rounded),
                ),
                IconButton(
                  key: const ValueKey('editorClipSettingsButton'),
                  tooltip: l10n.editorClipSettings,
                  onPressed: singleSelected ? _openClipInspector : null,
                  icon: const Icon(Symbols.tune_rounded),
                ),
                IconButton(
                  key: const ValueKey('editorToolsButton'),
                  tooltip: l10n.editorTools,
                  onPressed: singleSelected ? _openClipTools : null,
                  icon: const Icon(Symbols.auto_fix_high_rounded),
                ),
                IconButton(
                  key: const ValueKey('editorSplitAll'),
                  tooltip: l10n.editorSplitAll,
                  onPressed: hasClips ? () => _run(controller.splitAllAtPlayhead) : null,
                  icon: const Icon(Symbols.content_cut_rounded),
                ),
                IconButton(
                  key: const ValueKey('editorLiftDelete'),
                  tooltip: l10n.editorLiftDelete,
                  onPressed: hasSelection ? () => _run(controller.liftDeleteSelected) : null,
                  icon: const Icon(Symbols.delete_sweep_rounded),
                ),
                IconButton(
                  key: const ValueKey('editorExportButton'),
                  tooltip: l10n.exportOpen,
                  onPressed: _openExport,
                  icon: const Icon(Symbols.ios_share_rounded),
                ),
                const _ToolbarDivider(),
                FilledButton.tonalIcon(
                  key: const ValueKey('editorAddMediaButton'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.16),
                    foregroundColor: AppColors.textPrimary,
                    textStyle: Theme.of(context).textTheme.labelMedium,
                  ),
                  onPressed: _openAddMediaSheet,
                  icon: const Icon(Symbols.add_rounded, size: 18),
                  label: Text(l10n.editorAddMedia),
                ),
                PopupMenuButton<TrackType>(
                  key: const ValueKey('editorAddTrackButton'),
                  tooltip: l10n.editorAddTrack,
                  icon: const Icon(Symbols.playlist_add_rounded),
                  onSelected: (type) => _run(() => controller.addTrack(type)),
                  itemBuilder: (context) => [
                    for (final type in const [TrackType.audio, TrackType.image, TrackType.text])
                      PopupMenuItem<TrackType>(
                        key: ValueKey('editorAddTrack-${type.name}'),
                        value: type,
                        child: Row(
                          children: [
                            Icon(trackTypeIcon(type), size: 18),
                            const SizedBox(width: AppSpacing.xs),
                            Text(trackTypeLabel(l10n, type)),
                          ],
                        ),
                      ),
                  ],
                ),
                TextButton.icon(
                  key: const ValueKey('editorAddTextButton'),
                  onPressed: _openAddTextDialog,
                  icon: const Icon(Symbols.title_rounded, size: 18),
                  label: Text(l10n.editorAddText),
                ),
                const _ToolbarDivider(),
                IconButton(
                  key: const ValueKey('editorZoomOut'),
                  tooltip: l10n.editorZoomOut,
                  onPressed: controller.zoomOut,
                  icon: const Icon(Symbols.zoom_out_rounded),
                ),
                IconButton(
                  key: const ValueKey('editorZoomIn'),
                  tooltip: l10n.editorZoomIn,
                  onPressed: controller.zoomIn,
                  icon: const Icon(Symbols.zoom_in_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: TimelineView(
                    key: const ValueKey('editorTimeline'),
                    controller: controller,
                    onSeek: _onSeek,
                    onMoveClip: _onMoveClip,
                    onTrimClip: _onTrimClip,
                    onTrackButton: _onTrackButton,
                  ),
                ),
                if (project != null && !hasClips)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                l10n.editorEmptyTitle,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const SizedBox(height: AppSpacing.xxs),
                              Text(
                                l10n.editorEmptyBody,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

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

                const SizedBox(height: AppSpacing.sm),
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
