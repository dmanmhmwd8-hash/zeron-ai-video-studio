import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_detail_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/media_widgets.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Shows the live state of a [ProjectDetailController]: import progress,
/// blocking errors (permission, picker, storage) and the last import result.
class ProjectFeedbackColumn extends StatelessWidget {
  const ProjectFeedbackColumn({
    super.key,
    required this.controller,
    required this.onOpenSettings,
  });

  final ProjectDetailController controller;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];

    void add(Widget child) {
      if (children.isNotEmpty) children.add(const SizedBox(height: AppSpacing.sm));
      children.add(child);
    }

    final error = controller.actionError;
    if (error != null) {
      add(
        ProjectErrorPanel(
          error: error,
          mediaType: controller.actionErrorMediaType,
          onOpenSettings: onOpenSettings,
          onDismiss: controller.clearActionError,
        ),
      );
    }

    if (controller.isImporting) {
      add(ImportProgressPanel(progress: controller.importProgress));
    } else {
      final result = controller.lastImportResult;
      if (result != null) {
        add(ImportResultPanel(result: result, onDismiss: controller.clearImportResult));
      }
    }

    if (children.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}

/// Asks for confirmation, then removes [media] from the project through
/// [controller]. Shows a snack bar on success; failures are shown by the
/// controller's error panel.
Future<void> confirmAndRemoveMedia(
  BuildContext context,
  ProjectDetailController controller,
  MediaSource media,
) async {
  final l10n = AppLocalizations.of(context);
  final confirmed = await showConfirmDialog(
    context,
    title: l10n.projectDetailRemoveMediaTitle,
    message: media.isCopied
        ? l10n.projectDetailRemoveMediaBodyCopy(media.name)
        : l10n.projectDetailRemoveMediaBodyReference(media.name),
    confirmLabel: l10n.actionRemove,
    cancelLabel: l10n.actionCancel,
    destructive: true,
    icon: Symbols.delete_outline,
  );
  if (!confirmed || !context.mounted) return;
  await controller.removeMedia(media);
  if (controller.actionError == null && context.mounted) {
    showAppSnackBar(context, l10n.projectDetailRemoveMediaDone);
  }
}

/// The "what comes next" card. Plain information, no button: later phases are
/// not reachable from here until they exist.
class NextPhaseInfoCard extends StatelessWidget {
  const NextPhaseInfoCard({
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return ZeronCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Icon(Symbols.auto_awesome_rounded, color: accent, size: 22),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.projectDetailInfoTitle, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  l10n.projectDetailInfoBody,
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textSecondary, height: 1.55),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
