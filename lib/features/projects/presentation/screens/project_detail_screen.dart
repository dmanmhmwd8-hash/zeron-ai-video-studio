import 'dart:io';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/utils/formatters.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_picker.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_detail_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/media_widgets.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/project_feedback.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/rename_dialog.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/l10n/l10n_extensions.dart';

/// Project overview: real project facts, the registered media and the entry
/// point for importing more media. Rename is autosaved.
class ProjectDetailScreen extends StatefulWidget {
  const ProjectDetailScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<ProjectDetailScreen> createState() => _ProjectDetailScreenState();
}

class _ProjectDetailScreenState extends State<ProjectDetailScreen> {
  ProjectDetailController? _controller;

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
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _openImport() async {
    final controller = _controller;
    if (controller == null) return;
    await context.push(AppRoutes.projectMediaImport(widget.projectId));
    if (!mounted) return;
    await controller.load();
  }

  Future<void> _rename() async {
    final controller = _controller;
    final project = controller?.project;
    if (controller == null || project == null) return;
    final l10n = AppLocalizations.of(context);
    final newName = await showProjectNameDialog(
      context,
      title: l10n.libraryRenameTitle,
      fieldLabel: l10n.libraryRenameLabel,
      initialValue: project.name,
      emptyError: l10n.newProjectNameRequired,
    );
    if (!mounted || newName == null) return;
    controller.renameProject(newName);
    if (newName.trim().isNotEmpty && newName.trim() != project.name) {
      showAppSnackBar(context, l10n.projectDetailRenameDone);
    }
  }

  Future<void> _openSystemSettings() async {
    await _controller?.permissionGate.openSystemSettings();
  }

  Future<void> _openExport() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.flushPendingEdits();
    if (!mounted) return;
    await context.push(AppRoutes.exportFor(widget.projectId));
    if (!mounted) return;
    await controller.load();
  }

  Future<void> _openEditor() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.flushPendingEdits();
    if (!mounted) return;
    await context.push(AppRoutes.editorWorkspaceFor(widget.projectId));
    if (!mounted) return;
    await controller.load();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final l10n = AppLocalizations.of(context);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final project = controller.project;
        return Scaffold(
          appBar: AppBar(
            title: Text(
              project?.name ?? l10n.projectDetailTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              IconButton(
                tooltip: l10n.actionRename,
                onPressed: project == null ? null : _rename,
                icon: const Icon(Symbols.edit),
              ),
            ],
          ),
          body: SafeArea(top: false, child: _buildBody(context, controller, project)),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, ProjectDetailController controller, Project? project) {
    final l10n = AppLocalizations.of(context);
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

    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxxl),
      child: ContentFrame(
        maxWidth: 920,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ProjectHeaderCard(project: project, onOpenEditor: _openEditor, onOpenExport: _openExport),
            const SizedBox(height: AppSpacing.md),
            ProjectFeedbackColumn(controller: controller, onOpenSettings: _openSystemSettings),
            const SizedBox(height: AppSpacing.xl),
            SectionHeader(
              title: l10n.projectDetailMediaSection,
              action: FilledButton.tonalIcon(
                onPressed: controller.isImporting ? null : _openImport,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.16),
                  foregroundColor: AppColors.textPrimary,
                  textStyle: Theme.of(context).textTheme.labelMedium,
                ),
                icon: const Icon(Symbols.add_rounded, size: 18),
                label: Text(l10n.projectDetailImportMedia),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (project.mediaSources.isEmpty)
              ZeronCard(
                padding: EdgeInsets.zero,
                child: EmptyState(
                  icon: Symbols.perm_media,
                  title: l10n.projectDetailNoMediaTitle,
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
            const SizedBox(height: AppSpacing.xl),
            const NextPhaseInfoCard(),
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

class _ProjectHeaderCard extends StatelessWidget {
  const _ProjectHeaderCard({required this.project, required this.onOpenEditor, required this.onOpenExport});

  final Project project;
  final VoidCallback onOpenEditor;
  final VoidCallback onOpenExport;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final resolution = project.settings.resolution;
    final aspect = project.settings.aspectRatio;

    return ZeronCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(project.name, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 6),
          Text(
            l10n.metaCreatedOn(formatDate(project.createdAt, locale)),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              MetaChip(
                icon: Symbols.tune,
                label: '${aspect.label} · ${l10n.aspectRatioOrientationLabel(aspect)}',
              ),
              MetaChip(
                icon: Symbols.movie_creation_rounded,
                label: l10n.pixelSize(resolution.width, resolution.height),
              ),
              MetaChip(icon: Symbols.movie, label: l10n.fpsValue(project.settings.fps.toString())),
              MetaChip(
                icon: Symbols.perm_media,
                label: l10n.metaMediaSummary(project.mediaSources.length, formatBytes(project.totalMediaBytes)),
              ),
              if (project.durationMs > 0)
                MetaChip(icon: Symbols.layers, label: '${l10n.labelDuration} ${formatDuration(project.durationMs)}'),
              if (context.watch<ExportJobManager>().jobsForProject(project.id).any((j) => j.isActive))
                MetaChip(key: const ValueKey('projectExportActive'), icon: Symbols.ios_share_rounded, label: l10n.exportActiveBadge),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('projectOpenEditor'),
                  onPressed: onOpenEditor,
                  icon: const Icon(Symbols.movie_rounded, size: 20),
                  label: Text(l10n.projectDetailOpenEditor),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('projectOpenExport'),
                  onPressed: onOpenExport,
                  icon: const Icon(Symbols.ios_share_rounded, size: 18),
                  label: Text(l10n.exportOpen),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
