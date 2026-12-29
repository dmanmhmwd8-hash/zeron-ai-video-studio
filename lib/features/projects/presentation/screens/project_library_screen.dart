import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_list_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/project_widgets.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/rename_dialog.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// All projects on disk with search, open, rename, duplicate and delete.
class ProjectLibraryScreen extends StatefulWidget {
  const ProjectLibraryScreen({super.key});

  @override
  State<ProjectLibraryScreen> createState() => _ProjectLibraryScreenState();
}

class _ProjectLibraryScreenState extends State<ProjectLibraryScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ProjectListController>().refresh();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refresh() => context.read<ProjectListController>().refresh();

  Future<void> _openProject(ProjectSummary summary) async {
    await context.push(AppRoutes.project(summary.id));
    if (mounted) await _refresh();
  }

  Future<void> _createProject() async {
    await context.push(AppRoutes.newProject);
    if (mounted) await _refresh();
  }

  Future<void> _rename(ProjectSummary summary) async {
    final l10n = AppLocalizations.of(context);
    final controller = context.read<ProjectListController>();
    final newName = await showProjectNameDialog(
      context,
      title: l10n.libraryRenameTitle,
      fieldLabel: l10n.libraryRenameLabel,
      initialValue: summary.name,
      emptyError: l10n.newProjectNameRequired,
    );
    if (!mounted || newName == null || newName.trim().isEmpty || newName.trim() == summary.name) return;
    try {
      await controller.rename(summary.id, newName);
      if (mounted) showAppSnackBar(context, l10n.libraryRenameDone);
    } catch (_) {
      if (mounted) showAppSnackBar(context, l10n.libraryActionFailed);
    }
  }

  Future<void> _duplicate(ProjectSummary summary) async {
    final l10n = AppLocalizations.of(context);
    final controller = context.read<ProjectListController>();
    try {
      await controller.duplicate(summary.id, newName: l10n.libraryDuplicateSuffix(summary.name));
      if (mounted) showAppSnackBar(context, l10n.libraryDuplicateDone);
    } catch (_) {
      if (mounted) showAppSnackBar(context, l10n.libraryActionFailed);
    }
  }

  Future<void> _delete(ProjectSummary summary) async {
    final l10n = AppLocalizations.of(context);
    final controller = context.read<ProjectListController>();
    final confirmed = await showConfirmDialog(
      context,
      title: summary.isCorrupted ? l10n.libraryCorruptedTitle : l10n.libraryDeleteTitle,
      message: summary.isCorrupted ? l10n.libraryCorruptedBody : l10n.libraryDeleteBody(summary.name),
      confirmLabel: l10n.actionDelete,
      cancelLabel: l10n.actionCancel,
      destructive: true,
      icon: Symbols.delete_outline,
    );
    if (!confirmed || !mounted) return;
    try {
      await controller.delete(summary.id);
      if (mounted) showAppSnackBar(context, l10n.libraryDeleteDone);
    } catch (_) {
      if (mounted) showAppSnackBar(context, l10n.libraryActionFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final horizontal = ContentFrame.horizontalPadding(context);
    final list = context.watch<ProjectListController>();

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.libraryTitle),
        actions: [
          if (list.isLoading && list.projects.isNotEmpty)
            const Padding(
              padding: EdgeInsetsDirectional.only(end: AppSpacing.md),
              child: Center(
                child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2)),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            ContentFrame(
              padding: EdgeInsets.fromLTRB(horizontal, AppSpacing.xs, horizontal, AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _searchController,
                    onChanged: list.setQuery,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: l10n.librarySearchHint,
                      prefixIcon: const Icon(Symbols.search_rounded, size: 20),
                      suffixIcon: list.query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: l10n.libraryClearSearch,
                              onPressed: () {
                                _searchController.clear();
                                list.setQuery('');
                              },
                              icon: const Icon(Symbols.close_rounded, size: 20),
                            ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    l10n.libraryProjectCount(list.projects.length),
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
            Expanded(child: _buildList(context, list, horizontal)),
          ],
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, ProjectListController list, double horizontal) {
    final l10n = AppLocalizations.of(context);

    if (list.isLoading && list.projects.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (list.loadError != null && list.projects.isEmpty) {
      return SingleChildScrollView(
        child: ContentFrame(
          child: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.lg),
            child: MessagePanel(
              tone: MessageTone.error,
              icon: Symbols.error_rounded,
              title: l10n.errorGeneric,
              message: l10n.libraryActionFailed,
              actionLabel: l10n.actionRetry,
              onAction: _refresh,
            ),
          ),
        ),
      );
    }

    if (list.projects.isEmpty) {
      return SingleChildScrollView(
        child: ContentFrame(
          child: EmptyState(
            icon: Symbols.video_library,
            title: l10n.libraryEmptyTitle,
            body: l10n.libraryEmptyBody,
            action: FilledButton.icon(
              onPressed: _createProject,
              icon: const Icon(Symbols.add_rounded, size: 20),
              label: Text(l10n.homeEmptyAction),
            ),
          ),
        ),
      );
    }

    final visible = list.visibleProjects;
    if (visible.isEmpty) {
      return SingleChildScrollView(
        child: ContentFrame(
          child: EmptyState(
            icon: Symbols.search_rounded,
            title: l10n.libraryNoResultsTitle,
            body: l10n.libraryNoResultsBody,
            compact: true,
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      color: Theme.of(context).colorScheme.primary,
      backgroundColor: AppColors.surfaceHigh,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxl),
        itemCount: visible.length,
        separatorBuilder: (context, index) => const SizedBox(height: AppSpacing.xs),
        itemBuilder: (context, index) {
          final summary = visible[index];
          return ContentFrame(
            padding: EdgeInsets.symmetric(horizontal: horizontal),
            child: ProjectListTile(
              summary: summary,
              onOpen: () => _openProject(summary),
              onRename: () => _rename(summary),
              onDuplicate: () => _duplicate(summary),
              onDelete: () => _delete(summary),
            ),
          );
        },
      ),
    );
  }
}
