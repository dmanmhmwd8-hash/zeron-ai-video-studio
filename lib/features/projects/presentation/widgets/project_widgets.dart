import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/utils/formatters.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Placeholder icon for a media kind.
IconData mediaTypeIcon(MediaType? type) => switch (type) {
  MediaType.video => Symbols.movie,
  MediaType.image => Symbols.photo_library,
  MediaType.audio => Symbols.music_note,
  null => Symbols.movie_creation_rounded,
};

/// Thumbnail with a soft gradient placeholder. Never throws: a missing or
/// unreadable image file falls back to the placeholder icon.
class ProjectThumbnail extends StatelessWidget {
  const ProjectThumbnail({
    super.key,
    this.imagePath,
    this.mediaType,
    this.width = 64,
    this.height = 64,
    this.radius = AppRadius.md,
    this.iconSize = 26,
    this.fit = BoxFit.cover,
  });

  final String? imagePath;
  final MediaType? mediaType;
  final double width;
  final double height;
  final double radius;
  final double iconSize;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: width,
      height: height,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [AppColors.surfaceHighest, AppColors.surfaceHigh],
        ),
      ),
      child: Center(
        child: Icon(mediaTypeIcon(mediaType), size: iconSize, color: AppColors.textTertiary),
      ),
    );
    final path = imagePath;
    if (path == null || path.isEmpty) {
      return ClipRRect(borderRadius: BorderRadius.circular(radius), child: placeholder);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.file(
        File(path),
        width: width,
        height: height,
        fit: fit,
        cacheWidth: (width * 3).round(),
        filterQuality: FilterQuality.medium,
        errorBuilder: (context, error, stackTrace) => placeholder,
      ),
    );
  }
}

/// Project facts line: ratio · resolution · fps.
String projectMetaLine(AppLocalizations l10n, ProjectSummary summary) {
  final ratio = summary.aspectRatio;
  final resolution = summary.resolution;
  final fps = summary.fps;
  if (ratio == null || resolution == null || fps == null) return '';
  return l10n.metaProjectLine(ratio.label, '${resolution.width} × ${resolution.height}', fps.toString());
}

/// Media count and size line for a project.
String projectMediaLine(AppLocalizations l10n, ProjectSummary summary) {
  return l10n.metaMediaSummary(summary.mediaCount, formatBytes(summary.totalMediaBytes));
}

/// Card used in the horizontal "recent projects" row on the dashboard.
class ProjectCard extends StatelessWidget {
  const ProjectCard({super.key, required this.summary, required this.onTap, this.width = 236});

  final ProjectSummary summary;
  final VoidCallback onTap;
  final double width;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final ratio = summary.aspectRatio;

    return SizedBox(
      width: width,
      child: ZeronCard(
        onTap: onTap,
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ProjectThumbnail(
                  imagePath: summary.thumbnailAbsolutePath,
                  mediaType: summary.coverMediaType,
                  width: width,
                  height: 118,
                  radius: 0,
                  iconSize: 36,
                ),
                if (ratio != null)
                  PositionedDirectional(
                    top: 8,
                    start: 8,
                    child: _OverlayBadge(text: ratio.label),
                  ),
                if (summary.durationMs > 0)
                  PositionedDirectional(
                    bottom: 8,
                    end: 8,
                    child: _OverlayBadge(text: formatDuration(summary.durationMs)),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    summary.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    projectMetaLine(l10n, summary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    l10n.metaUpdatedOn(formatDate(summary.updatedAt, locale)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverlayBadge extends StatelessWidget {
  const _OverlayBadge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.background.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.outline.withValues(alpha: 0.6)),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.textPrimary),
      ),
    );
  }
}

/// Row used in the project library list.
class ProjectListTile extends StatelessWidget {
  const ProjectListTile({
    super.key,
    required this.summary,
    required this.onOpen,
    required this.onRename,
    required this.onDuplicate,
    required this.onDelete,
  });

  final ProjectSummary summary;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();

    if (summary.isCorrupted) {
      return ZeronCard(
        borderColor: AppColors.error.withValues(alpha: 0.35),
        child: Row(
          children: [
            const Icon(Symbols.error_rounded, color: AppColors.error),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.libraryCorruptedTitle, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(l10n.libraryCorruptedBody, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            IconButton(
              tooltip: l10n.libraryCorruptedDeleteHint,
              onPressed: onDelete,
              icon: const Icon(Symbols.delete_outline, color: AppColors.error),
            ),
          ],
        ),
      );
    }

    final ratio = summary.aspectRatio;
    return ZeronCard(
      onTap: onOpen,
      padding: const EdgeInsets.all(10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ProjectThumbnail(
            imagePath: summary.thumbnailAbsolutePath,
            mediaType: summary.coverMediaType,
            width: 92,
            height: 76,
            iconSize: 30,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        summary.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    if (summary.durationMs > 0) ...[
                      const SizedBox(width: AppSpacing.xs),
                      Icon(Symbols.movie, size: 14, color: AppColors.textTertiary),
                      const SizedBox(width: 4),
                      Text(formatDuration(summary.durationMs), style: theme.textTheme.labelMedium),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (ratio != null) _Tag(text: ratio.label),
                    if (ratio != null) _Tag(text: projectMetaLine(l10n, summary)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${projectMediaLine(l10n, summary)} · ${l10n.metaUpdatedOn(formatDate(summary.updatedAt, locale))}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: '',
            icon: const Icon(Symbols.more_vert_rounded),
            onSelected: (value) {
              switch (value) {
                case 'open':
                  onOpen();
                case 'rename':
                  onRename();
                case 'duplicate':
                  onDuplicate();
                case 'delete':
                  onDelete();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'open',
                child: _MenuRow(icon: Symbols.folder_open_rounded, label: l10n.actionOpen),
              ),
              PopupMenuItem(
                value: 'rename',
                child: _MenuRow(icon: Symbols.edit, label: l10n.actionRename),
              ),
              PopupMenuItem(
                value: 'duplicate',
                child: _MenuRow(icon: Symbols.content_copy_rounded, label: l10n.actionDuplicate),
              ),
              PopupMenuItem(
                value: 'delete',
                child: _MenuRow(icon: Symbols.delete_outline, label: l10n.actionDelete, color: AppColors.error),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, this.color});

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color ?? AppColors.textSecondary),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(color: color ?? AppColors.textPrimary)),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.outlineSoft),
      ),
      child: Text(text, style: Theme.of(context).textTheme.labelSmall),
    );
  }
}
