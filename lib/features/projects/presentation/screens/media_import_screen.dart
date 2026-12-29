import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/utils/formatters.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/core/platform/window_channel.dart';
import 'package:zeron_ai_video_studio/features/desktop/application/dropped_media.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_picker.dart';
import 'package:zeron_ai_video_studio/features/media/domain/media_file_types.dart';
import 'package:zeron_ai_video_studio/features/media/domain/picked_media_file.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_detail_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/media_widgets.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/project_feedback.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Media import for one project: pick videos, images or audio, copy them into
/// the project (or reference them), read metadata and show real results.
class MediaImportScreen extends StatefulWidget {
  const MediaImportScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<MediaImportScreen> createState() => _MediaImportScreenState();
}

class _MediaImportScreenState extends State<MediaImportScreen> {
  ProjectDetailController? _controller;
  bool _copyFiles = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final controller = ProjectDetailController(
      repository: context.read<ProjectRepository>(),
      storage: context.read<StorageManager>(),
      importEngine: context.read<MediaImportEngine>(),
      permissionGate: context.read<MediaPermissionGate>(),
      mediaPicker: context.read<MediaPicker>(),
      projectId: widget.projectId,
    );
    _controller = controller;
    controller.load();
  }

  @override
  void dispose() {
    DesktopWindowChannel.droppedFiles.removeListener(_onDroppedFiles);
    _controller?.dispose();
    super.dispose();
  }

  // Windows desktop: files dropped onto the window are imported here.
  @override
  void initState() {
    super.initState();
    DesktopWindowChannel.ensureDropHandler();
    DesktopWindowChannel.droppedFiles.addListener(_onDroppedFiles);
  }

  void _onDroppedFiles() {
    final paths = DesktopWindowChannel.droppedFiles.value;
    if (paths.isEmpty) return;
    DesktopWindowChannel.clearDropped();
    final grouped = <MediaType, List<PickedMediaFile>>{};
    for (final path in paths) {
      final type = mediaTypeForPath(path, MediaFileTypes.allowedExtensions);
      if (type == null) continue;
      final file = File(path);
      if (!file.existsSync()) continue;
      int? size;
      try {
        size = file.lengthSync();
      } catch (_) {
        size = null;
      }
      grouped.putIfAbsent(type, () => []).add(
        PickedMediaFile(name: p.basename(path), localPath: path, sizeBytes: size, openRead: file.openRead),
      );
    }
    for (final entry in grouped.entries) {
      unawaited(_importDropped(entry.key, entry.value));
    }
  }

  Future<void> _importDropped(MediaType type, List<PickedMediaFile> files) async {
    final controller = _controller;
    if (controller == null || files.isEmpty) return;
    await controller.importMedia(
      type,
      mode: _copyFiles ? MediaStorageMode.copy : MediaStorageMode.reference,
      files: files,
    );
  }

  Future<void> _import(MediaType type) async {
    final controller = _controller;
    if (controller == null) return;
    await controller.importMedia(
      type,
      mode: _copyFiles ? MediaStorageMode.copy : MediaStorageMode.reference,
    );
  }

  Future<void> _openSystemSettings() async {
    await _controller?.permissionGate.openSystemSettings();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final l10n = AppLocalizations.of(context);
    if (controller == null) {
      return Scaffold(appBar: AppBar(title: Text(l10n.mediaImportTitle)), body: const Center(child: CircularProgressIndicator()));
    }

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(title: Text(l10n.mediaImportTitle)),
          body: SafeArea(top: false, child: _buildBody(context, controller)),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, ProjectDetailController controller) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final project = controller.project;
    final horizontal = ContentFrame.horizontalPadding(context);

    if (controller.isLoading && project == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (project == null) {
      return SingleChildScrollView(
        child: ContentFrame(
          padding: EdgeInsets.fromLTRB(horizontal, AppSpacing.xl, horizontal, 0),
          child: EmptyState(
            icon: Symbols.error_rounded,
            iconColor: AppColors.error,
            title: l10n.projectDetailLoadFailedTitle,
            body: l10n.projectDetailLoadFailedBody,
            action: FilledButton.tonalIcon(
              onPressed: controller.load,
              icon: const Icon(Symbols.refresh_rounded, size: 18),
              label: Text(l10n.actionRetry),
            ),
          ),
        ),
      );
    }

    final busy = controller.isImporting;
    final accent = theme.colorScheme.primary;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxxl),
      child: ContentFrame(
        maxWidth: 920,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(project.name, style: theme.textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Text(
                        '${project.settings.aspectRatio.label} · ${l10n.pixelSize(project.settings.resolution.width, project.settings.resolution.height)} · ${l10n.fpsValue(project.settings.fps.toString())}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),

            // Copy or reference.
            ZeronCard(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xxs),
              child: SwitchListTile(
                value: _copyFiles,
                onChanged: busy ? null : (value) => setState(() => _copyFiles = value),
                activeThumbColor: Colors.white,
                activeTrackColor: accent,
                secondary: Icon(_copyFiles ? Symbols.folder_open_rounded : Symbols.layers, color: accent),
                title: Text(l10n.mediaCopyModeLabel, style: theme.textTheme.titleSmall),
                subtitle: Text(
                  _copyFiles ? l10n.mediaCopyModeHint : l10n.mediaReferenceModeHint,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Pickers.
            LayoutBuilder(
              builder: (context, constraints) {
                final cards = <Widget>[
                  _ImportActionCard(
                    icon: Symbols.video_library,
                    title: l10n.mediaAddVideo,
                    hint: l10n.mediaAddVideoHint,
                    enabled: !busy,
                    onTap: () => _import(MediaType.video),
                  ),
                  _ImportActionCard(
                    icon: Symbols.photo_library,
                    title: l10n.mediaAddImage,
                    hint: l10n.mediaAddImageHint,
                    enabled: !busy,
                    onTap: () => _import(MediaType.image),
                  ),
                  _ImportActionCard(
                    icon: Symbols.music_note,
                    title: l10n.mediaAddAudio,
                    hint: l10n.mediaAddAudioHint,
                    enabled: !busy,
                    onTap: () => _import(MediaType.audio),
                  ),
                ];
                if (constraints.maxWidth >= 760) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < cards.length; i++) ...[
                        if (i > 0) const SizedBox(width: AppSpacing.sm),
                        Expanded(child: cards[i]),
                      ],
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < cards.length; i++) ...[
                      if (i > 0) const SizedBox(height: AppSpacing.xs),
                      cards[i],
                    ],
                  ],
                );
              },
            ),
            const SizedBox(height: AppSpacing.md),

            ProjectFeedbackColumn(controller: controller, onOpenSettings: _openSystemSettings),
            const SizedBox(height: AppSpacing.xl),

            SectionHeader(
              title: l10n.projectDetailMediaSection,
              action: Text(
                l10n.metaMediaSummary(project.mediaSources.length, formatBytes(project.totalMediaBytes)),
                style: theme.textTheme.labelSmall,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (project.mediaSources.isEmpty)
              ZeronCard(
                padding: EdgeInsets.zero,
                child: EmptyState(
                  icon: Symbols.perm_media,
                  title: l10n.mediaEmptyList,
                  body: l10n.projectDetailNoMediaBody,
                  compact: true,
                ),
              )
            else
              Column(
                children: [
                  for (final media in project.mediaSources)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                      child: MediaTile(
                        media: media,
                        thumbnailAbsolutePath: _thumbnailPath(controller, project, media),
                        onRemove: () => confirmAndRemoveMedia(context, controller, media),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String? _thumbnailPath(ProjectDetailController controller, Project project, MediaSource media) {
    final thumbnail = media.thumbnailPath;
    if (thumbnail == null || thumbnail.isEmpty) return null;
    final resolved = controller.storage.resolveProjectPath(project.id, thumbnail);
    if (resolved == null || !File(resolved).existsSync()) return null;
    return resolved;
  }
}

class _ImportActionCard extends StatelessWidget {
  const _ImportActionCard({
    required this.icon,
    required this.title,
    required this.hint,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String hint;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: ZeronCard(
        onTap: enabled ? onTap : null,
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(icon, color: accent, size: 24),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(hint, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Icon(Symbols.add_rounded, color: accent),
          ],
        ),
      ),
    );
  }
}
