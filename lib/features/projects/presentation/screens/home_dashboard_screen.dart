import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/utils/formatters.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/core/widgets/zeron_logo.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_list_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/project_widgets.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Home screen: brand hero, primary actions and the most recent projects read
/// from disk.
class HomeDashboardScreen extends StatefulWidget {
  const HomeDashboardScreen({super.key});

  @override
  State<HomeDashboardScreen> createState() => _HomeDashboardScreenState();
}

class _HomeDashboardScreenState extends State<HomeDashboardScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ProjectListController>().refresh();
    });
  }

  Future<void> _refresh() => context.read<ProjectListController>().refresh();

  Future<void> _openProject(String projectId) async {
    await context.push(AppRoutes.project(projectId));
    if (mounted) await _refresh();
  }

  Future<void> _openNewProject() async {
    await context.push(AppRoutes.newProject);
    if (mounted) await _refresh();
  }

  Future<void> _openLibrary() async {
    await context.push(AppRoutes.library);
    if (mounted) await _refresh();
  }

  Future<void> _openSettings() async {
    await context.push(AppRoutes.settings);
  }

  Future<void> _importPressed() async {
    final l10n = AppLocalizations.of(context);
    final controller = context.read<ProjectListController>();

    if (controller.projects.isEmpty) {
      final goCreate = await showConfirmDialog(
        context,
        title: l10n.homeImportNoProjectsTitle,
        message: l10n.homeImportNoProjectsBody,
        confirmLabel: l10n.homeEmptyAction,
        cancelLabel: l10n.actionCancel,
        icon: Symbols.perm_media,
      );
      if (goCreate && mounted) await _openNewProject();
      return;
    }

    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => _ProjectPickerSheet(
        projects: controller.projects.take(8).toList(growable: false),
      ),
    );
    if (!mounted || selected == null) return;
    if (selected == _ProjectPickerSheet.newProjectValue) {
      await _openNewProject();
      return;
    }
    await context.push(AppRoutes.projectMediaImport(selected));
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final accent = context.watch<SettingsController>().accent;
    final colors = accent.colors;
    final list = context.watch<ProjectListController>();
    final recent = list.projects.take(8).toList(growable: false);
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= AppBreakpoints.compact;
    final horizontal = ContentFrame.horizontalPadding(context);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          edgeOffset: 64,
          color: colors.primary,
          backgroundColor: AppColors.surfaceHigh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: ContentFrame(
                  padding: EdgeInsets.fromLTRB(horizontal, AppSpacing.sm, horizontal, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: ZeronLogoLockup(
                          accent: accent,
                          logoSize: 42,
                          title: l10n.appNameShort,
                          subtitle: l10n.taglineSubtitle,
                          compact: !isWide,
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.homeLibrary,
                        onPressed: _openLibrary,
                        icon: const Icon(Symbols.video_library),
                      ),
                      IconButton(
                        tooltip: l10n.homeSettings,
                        onPressed: _openSettings,
                        icon: const Icon(Symbols.settings_rounded),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ContentFrame(
                  padding: EdgeInsets.fromLTRB(horizontal, AppSpacing.lg, horizontal, 0),
                  child: _HeroPanel(
                    accent: accent,
                    isWide: isWide,
                    onNewProject: _openNewProject,
                    onImport: _importPressed,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ContentFrame(
                  padding: EdgeInsets.fromLTRB(horizontal, AppSpacing.xxl, horizontal, AppSpacing.sm),
                  child: SectionHeader(
                    title: l10n.homeRecentProjects,
                    action: recent.isEmpty
                        ? null
                        : TextButton(onPressed: _openLibrary, child: Text(l10n.actionViewAll)),
                  ),
                ),
              ),
              SliverToBoxAdapter(child: _buildRecent(context, list, recent, isWide, horizontal)),
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xxl)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRecent(
    BuildContext context,
    ProjectListController list,
    List<ProjectSummary> recent,
    bool isWide,
    double horizontal,
  ) {
    final l10n = AppLocalizations.of(context);

    if (list.isLoading && list.projects.isEmpty) {
      return const SizedBox(
        height: 160,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (list.loadError != null && list.projects.isEmpty) {
      return ContentFrame(
        padding: EdgeInsets.symmetric(horizontal: horizontal),
        child: MessagePanel(
          tone: MessageTone.error,
          icon: Symbols.error_rounded,
          title: l10n.errorGeneric,
          message: l10n.libraryActionFailed,
          actionLabel: l10n.actionRetry,
          onAction: _refresh,
        ),
      );
    }

    if (recent.isEmpty) {
      return ContentFrame(
        padding: EdgeInsets.symmetric(horizontal: horizontal),
        child: ZeronCard(
          padding: EdgeInsets.zero,
          child: EmptyState(
            icon: Symbols.movie_creation_rounded,
            title: l10n.homeEmptyTitle,
            body: l10n.homeEmptyBody,
            action: FilledButton.icon(
              onPressed: _openNewProject,
              icon: const Icon(Symbols.add_rounded, size: 20),
              label: Text(l10n.homeEmptyAction),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: isWide ? 252 : 236,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: horizontal),
        itemCount: recent.length,
        separatorBuilder: (context, index) => const SizedBox(width: AppSpacing.sm),
        itemBuilder: (context, index) {
          final summary = recent[index];
          return ProjectCard(
            summary: summary,
            width: isWide ? 248 : 214,
            onTap: () => _openProject(summary.id),
          );
        },
      ),
    );
  }
}

class _HeroPanel extends StatelessWidget {
  const _HeroPanel({
    required this.accent,
    required this.isWide,
    required this.onNewProject,
    required this.onImport,
  });

  final AccentChoice accent;
  final bool isWide;
  final VoidCallback onNewProject;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = accent.colors;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [colors.deep.withValues(alpha: 0.6), AppColors.surface, AppColors.surface],
        ),
        border: Border.all(color: colors.primary.withValues(alpha: 0.35)),
      ),
      child: Stack(
        children: [
          PositionedDirectional(
            end: isWide ? -18 : -34,
            top: isWide ? -18 : -34,
            child: Opacity(opacity: 0.12, child: ZeronLogo(size: isWide ? 200 : 150, accent: accent)),
          ),
          Padding(
            padding: EdgeInsets.all(isWide ? AppSpacing.xxl : AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 18,
                      height: 2,
                      color: colors.secondary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      l10n.homeStudioLabel.toUpperCase(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.secondary,
                        letterSpacing: 2.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Text(
                    l10n.tagline,
                    style: (isWide ? theme.textTheme.headlineMedium : theme.textTheme.headlineSmall)?.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  l10n.taglineSubtitle,
                  style: theme.textTheme.bodyLarge?.copyWith(color: AppColors.textSecondary),
                ),
                const SizedBox(height: AppSpacing.xl),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    FilledButton.icon(
                      onPressed: onNewProject,
                      icon: const Icon(Symbols.add_rounded, size: 20),
                      label: Text(l10n.homeNewProject),
                    ),
                    OutlinedButton.icon(
                      onPressed: onImport,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: AppColors.surfaceHigh.withValues(alpha: 0.7),
                        side: const BorderSide(color: AppColors.outline),
                      ),
                      icon: const Icon(Symbols.upload_file, size: 20),
                      label: Text(l10n.homeImportMedia),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom sheet that lets the user pick the project to import into.
class _ProjectPickerSheet extends StatelessWidget {
  const _ProjectPickerSheet({required this.projects});

  static const String newProjectValue = '__new_project__';

  final List<ProjectSummary> projects;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final maxHeight = MediaQuery.sizeOf(context).height * 0.62;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
                child: Text(l10n.homeImportChooseProjectTitle, style: theme.textTheme.titleLarge),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: projects.length,
                  itemBuilder: (context, index) {
                    final project = projects[index];
                    return ListTile(
                      leading: ProjectThumbnail(
                        imagePath: project.thumbnailAbsolutePath,
                        mediaType: project.coverMediaType,
                        width: 48,
                        height: 48,
                        radius: AppRadius.sm,
                        iconSize: 20,
                      ),
                      title: Text(project.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        projectMetaLine(l10n, project),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        l10n.metaUpdatedOn(formatDateShort(project.updatedAt, locale)),
                        style: theme.textTheme.labelSmall,
                      ),
                      onTap: () => Navigator.of(context).pop(project.id),
                    );
                  },
                ),
              ),
              const Divider(height: AppSpacing.lg),
              ListTile(
                leading: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Icon(Symbols.add_rounded, color: theme.colorScheme.primary),
                ),
                title: Text(l10n.homeImportNewProjectTile),
                subtitle: Text(l10n.homeImportNewProjectHint),
                onTap: () => Navigator.of(context).pop(newProjectValue),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
