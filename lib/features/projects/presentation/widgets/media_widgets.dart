import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/utils/formatters.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_detail_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/presentation/widgets/project_widgets.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/l10n/l10n_extensions.dart';

/// One imported media item with its real metadata and a remove action.
class MediaTile extends StatelessWidget {
  const MediaTile({
    super.key,
    required this.media,
    required this.thumbnailAbsolutePath,
    required this.onRemove,
  });

  final MediaSource media;
  final String? thumbnailAbsolutePath;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    final details = <String>[
      l10n.mediaTypeBadgeLabel(media.type),
      if (media.durationMs != null) formatDuration(media.durationMs),
      if (media.width != null && media.height != null) formatResolution(media.width, media.height)!,
      if (media.fps != null) l10n.fpsValue(formatFps(media.fps!)),
    ];

    return ZeronCard(
      padding: const EdgeInsets.all(10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ProjectThumbnail(
            imagePath: thumbnailAbsolutePath,
            mediaType: media.type,
            width: 68,
            height: 68,
            iconSize: 28,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(media.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                const SizedBox(height: 3),
                Text(
                  details.join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _MiniBadge(
                      icon: media.isCopied ? Symbols.folder_open_rounded : Symbols.layers,
                      label: media.isCopied ? l10n.mediaCopyBadge : l10n.mediaReferenceBadge,
                    ),
                    Text(formatBytes(media.sizeBytes), style: theme.textTheme.labelSmall),
                    if (media.codec != null) Text('· ${media.codec}', style: theme.textTheme.labelSmall),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.mediaRemoveAction,
            onPressed: onRemove,
            icon: const Icon(Symbols.delete_outline),
            color: AppColors.textTertiary,
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: AppColors.textTertiary),
        const SizedBox(width: 3),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}

/// Live progress of an import batch. Shows an indeterminate state while the
/// picker result is still being prepared.
class ImportProgressPanel extends StatelessWidget {
  const ImportProgressPanel({super.key, this.progress});

  final ImportProgress? progress;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final current = progress;
    final title = current == null ? l10n.mediaImportTitle : l10n.mediaImportingTitle(current.fileName);
    final fraction = current?.overallFraction ?? 0;
    return ZeronCard(
      borderColor: theme.colorScheme.primary.withValues(alpha: 0.4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: theme.colorScheme.primary),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (current != null)
                Text(
                  l10n.mediaImportingProgress(current.fileIndex + 1, current.totalFiles),
                  style: theme.textTheme.labelSmall,
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: LinearProgressIndicator(
              value: fraction == 0 ? null : fraction,
              minHeight: 6,
              backgroundColor: AppColors.surfaceHighest,
            ),
          ),
          if (current != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(l10n.importStageLabel(current.stage), style: theme.textTheme.labelSmall),
          ],
        ],
      ),
    );
  }
}

/// Summary shown after an import batch: imported count, failures and notices.
class ImportResultPanel extends StatelessWidget {
  const ImportResultPanel({super.key, required this.result, required this.onDismiss});

  final ImportResult result;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final hasProblems = result.hasFailures || result.notices.isNotEmpty;
    final tone = result.imported.isEmpty && result.hasFailures
        ? MessageTone.error
        : (hasProblems ? MessageTone.warning : MessageTone.success);
    final icon = switch (tone) {
      MessageTone.success => Symbols.check_circle_rounded,
      MessageTone.warning => Symbols.warning,
      MessageTone.error => Symbols.error_rounded,
      MessageTone.info => Symbols.info_rounded,
    };
    final summary = result.imported.isEmpty && result.hasFailures
        ? l10n.mediaImportAllFailedBody
        : l10n.mediaImportResultBody(result.imported.length, result.failures.length);

    final lines = <String>[
      for (final failure in result.failures)
        l10n.mediaImportFailedItem(failure.fileName, l10n.importFailureReasonLabel(failure.reason)),
      for (final notice in result.notices) '${notice.fileName}: ${l10n.mediaImportReferenceFallback}',
    ];

    return MessagePanel(
      tone: tone,
      icon: icon,
      title: l10n.mediaImportResultTitle,
      message: [summary, ...lines].join('\n'),
      actionLabel: l10n.mediaImportDismiss,
      onAction: onDismiss,
    );
  }
}

/// Banner for problems raised by the project controller (permissions, picker,
/// storage). Permission problems offer a button to the system settings.
class ProjectErrorPanel extends StatelessWidget {
  const ProjectErrorPanel({
    super.key,
    required this.error,
    this.mediaType,
    required this.onOpenSettings,
    required this.onDismiss,
  });

  final ProjectActionError error;
  final MediaType? mediaType;
  final VoidCallback onOpenSettings;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final typeLabel = l10n.mediaTypeAccessLabel(mediaType ?? MediaType.video);

    final (title, message, canOpenSettings) = switch (error) {
      ProjectActionError.permissionDenied => (
        l10n.mediaImportPermissionTitle,
        l10n.permissionDeniedMessage(typeLabel),
        true,
      ),
      ProjectActionError.permissionPermanentlyDenied ||
      ProjectActionError.permissionRestricted => (
        l10n.mediaImportPermissionTitle,
        l10n.permissionPermanentlyDeniedMessage(typeLabel),
        true,
      ),
      ProjectActionError.pickerFailed => (
        l10n.mediaImportFailedTitle,
        l10n.mediaImportPickerFailed,
        false,
      ),
      ProjectActionError.importBusy => (
        l10n.mediaImportFailedTitle,
        l10n.mediaImportInProgress,
        false,
      ),
      ProjectActionError.mediaInUse => (
        l10n.projectDetailRemoveMediaTitle,
        l10n.projectDetailRemoveMediaInUse,
        false,
      ),
      ProjectActionError.removeFailed => (
        l10n.mediaImportFailedTitle,
        l10n.projectDetailRemoveMediaFailed,
        false,
      ),
      ProjectActionError.saveFailed => (
        l10n.mediaImportFailedTitle,
        l10n.projectDetailStorageError,
        false,
      ),
      ProjectActionError.loadFailed => (
        l10n.projectDetailLoadFailedTitle,
        l10n.projectDetailLoadFailedBody,
        false,
      ),
    };

    return MessagePanel(
      tone: MessageTone.error,
      icon: error == ProjectActionError.permissionDenied ||
              error == ProjectActionError.permissionPermanentlyDenied ||
              error == ProjectActionError.permissionRestricted
          ? Symbols.lock
          : Symbols.error_rounded,
      title: title,
      message: message,
      actionLabel: canOpenSettings ? l10n.actionOpenSettings : null,
      onAction: canOpenSettings ? onOpenSettings : null,
      secondaryActionLabel: l10n.mediaImportDismiss,
      onSecondaryAction: onDismiss,
    );
  }
}
