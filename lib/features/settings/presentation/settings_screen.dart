import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/utils/formatters.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_list_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/l10n/l10n_extensions.dart';
import 'package:zeron_ai_video_studio/superwall_setup.dart';

/// Settings: language, accent color, real storage usage, permission states,
/// privacy text and the delete-all-data action.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  StorageUsage? _usage;
  bool _usageLoading = true;
  bool _usageFailed = false;

  final Map<MediaType, MediaAccessStatus> _permissions = {};
  bool _permissionsLoading = true;
  bool _permissionsFailed = false;

  bool _deletingAll = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadUsage();
      _loadPermissions();
    });
  }

  Future<void> _loadUsage() async {
    setState(() {
      _usageLoading = true;
      _usageFailed = false;
    });
    try {
      final usage = await context.read<StorageManager>().computeUsage();
      if (!mounted) return;
      setState(() {
        _usage = usage;
        _usageLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _usageFailed = true;
        _usageLoading = false;
      });
    }
  }

  Future<void> _loadPermissions() async {
    setState(() {
      _permissionsLoading = true;
      _permissionsFailed = false;
    });
    try {
      final gate = context.read<MediaPermissionGate>();
      final result = <MediaType, MediaAccessStatus>{};
      for (final type in MediaType.values) {
        result[type] = await gate.checkAccess(type);
      }
      if (!mounted) return;
      setState(() {
        _permissions
          ..clear()
          ..addAll(result);
        _permissionsLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _permissionsFailed = true;
        _permissionsLoading = false;
      });
    }
  }

  Future<void> _openSystemSettings() async {
    await context.read<MediaPermissionGate>().openSystemSettings();
    if (mounted) await _loadPermissions();
  }

  Future<void> _deleteAll() async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.settingsDeleteAllTitle,
      message: l10n.settingsDeleteAllBody,
      confirmLabel: l10n.actionDelete,
      cancelLabel: l10n.actionCancel,
      destructive: true,
      icon: Symbols.warning,
    );
    if (!confirmed || !mounted) return;

    setState(() => _deletingAll = true);
    try {
      await context.read<StorageManager>().deleteAll();
      if (!mounted) return;
      await context.read<SettingsController>().resetOnboarding();
      if (!mounted) return;
      await context.read<ProjectListController>().clearLocalState();
      if (!mounted) return;
      showAppSnackBar(context, l10n.settingsDeleteAllDone);
      await _loadUsage();
    } catch (_) {
      if (mounted) showAppSnackBar(context, l10n.settingsDeleteAllFailed);
    } finally {
      if (mounted) setState(() => _deletingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final settings = context.watch<SettingsController>();
    final horizontal = ContentFrame.horizontalPadding(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxxl),
          child: ContentFrame(
            maxWidth: 780,
            padding: EdgeInsets.symmetric(horizontal: horizontal),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Upgrade.
                const Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SuperwallUpgradeButton(),
                ),
                const SizedBox(height: AppSpacing.md),

                // Language.
                _SettingsSection(
                  icon: Symbols.language_rounded,
                  title: l10n.settingsLanguage,
                  children: [
                    _Hint(l10n.settingsLanguageHint),
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: AppSpacing.xs,
                      children: [
                        SelectChip(
                          label: l10n.settingsLanguageArabic,
                          selected: settings.language == AppLanguage.ar,
                          onTap: () => settings.setLanguage(AppLanguage.ar),
                        ),
                        SelectChip(
                          label: l10n.settingsLanguageEnglish,
                          selected: settings.language == AppLanguage.en,
                          onTap: () => settings.setLanguage(AppLanguage.en),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),

                // Appearance.
                _SettingsSection(
                  icon: Symbols.palette_rounded,
                  title: l10n.settingsAppearance,
                  children: [
                    _Hint(l10n.settingsThemeNote),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      l10n.settingsAccent,
                      style: theme.textTheme.labelMedium?.copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.lg,
                      runSpacing: AppSpacing.sm,
                      children: [
                        for (final choice in AccentChoice.values)
                          _AccentSwatch(
                            choice: choice,
                            selected: settings.accent == choice,
                            label: switch (choice) {
                              AccentChoice.violet => l10n.settingsAccentViolet,
                              AccentChoice.blue => l10n.settingsAccentBlue,
                              AccentChoice.cyan => l10n.settingsAccentCyan,
                            },
                            onTap: () => settings.setAccent(choice),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),

                // Storage.
                _SettingsSection(
                  icon: Symbols.storage_rounded,
                  title: l10n.settingsStorageTitle,
                  children: [
                    if (_usageFailed)
                      MessagePanel(
                        tone: MessageTone.error,
                        icon: Symbols.error_rounded,
                        message: l10n.settingsStorageFailed,
                        actionLabel: l10n.actionRetry,
                        onAction: _loadUsage,
                      )
                    else if (_usage == null)
                      Row(
                        children: [
                          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2)),
                          const SizedBox(width: AppSpacing.sm),
                          Text(l10n.labelLoading, style: theme.textTheme.bodySmall),
                        ],
                      )
                    else ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  formatBytes(_usage!.projectsDirectoryBytes),
                                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(l10n.settingsStorageUsed, style: theme.textTheme.labelSmall),
                              ],
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _usageLoading ? null : _loadUsage,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              textStyle: theme.textTheme.labelMedium,
                            ),
                            icon: _usageLoading
                                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Symbols.refresh_rounded, size: 18),
                            label: Text(l10n.settingsStorageRefresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _StatRow(icon: Symbols.video_library, label: l10n.settingsStorageProjects(_usage!.projectCount)),
                      _StatRow(
                        icon: Symbols.perm_media,
                        label:
                            '${l10n.settingsStorageMediaFiles(_usage!.mediaFileCount)} · ${formatBytes(_usage!.mediaBytes)}',
                      ),
                      _StatRow(
                        icon: Symbols.movie_creation_rounded,
                        label: '${l10n.projectDetailMediaSection} ${formatBytes(_usage!.thumbnailBytes)}',
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(l10n.settingsStorageLocation, style: theme.textTheme.bodySmall),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.md),

                // Permissions.
                _SettingsSection(
                  icon: Symbols.shield_rounded,
                  title: l10n.settingsPermissionsTitle,
                  children: [
                    _Hint(l10n.settingsPermissionsHint),
                    const SizedBox(height: AppSpacing.sm),
                    if (_permissionsFailed)
                      MessagePanel(
                        tone: MessageTone.error,
                        icon: Symbols.error_rounded,
                        message: l10n.settingsPermissionsFailed,
                        actionLabel: l10n.actionRetry,
                        onAction: _loadPermissions,
                      )
                    else if (_permissionsLoading && _permissions.isEmpty)
                      Row(
                        children: [
                          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2)),
                          const SizedBox(width: AppSpacing.sm),
                          Text(l10n.labelLoading, style: theme.textTheme.bodySmall),
                        ],
                      )
                    else ...[
                      for (final type in MediaType.values)
                        _PermissionRow(
                          icon: switch (type) {
                            MediaType.video => Symbols.video_library,
                            MediaType.image => Symbols.photo_library,
                            MediaType.audio => Symbols.music_note,
                          },
                          label: switch (type) {
                            MediaType.video => l10n.settingsPermissionVideos,
                            MediaType.image => l10n.settingsPermissionImages,
                            MediaType.audio => l10n.settingsPermissionAudio,
                          },
                          status: _permissions[type] ?? MediaAccessStatus.notDetermined,
                        ),
                      const SizedBox(height: AppSpacing.xs),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: OutlinedButton.icon(
                          onPressed: _permissionsLoading ? null : _openSystemSettings,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            textStyle: theme.textTheme.labelMedium,
                          ),
                          icon: const Icon(Symbols.settings_rounded, size: 18),
                          label: Text(l10n.settingsPermissionOpenSettings),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.md),

                // Privacy.
                _SettingsSection(
                  icon: Symbols.lock,
                  title: l10n.settingsPrivacyTitle,
                  children: [
                    Text(
                      l10n.settingsPrivacyBody,
                      style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary, height: 1.65),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),

                // Danger zone.
                _SettingsSection(
                  icon: Symbols.warning,
                  iconColor: AppColors.error,
                  title: l10n.settingsDangerZone,
                  children: [
                    _Hint(l10n.settingsDeleteAllHint),
                    const SizedBox(height: AppSpacing.md),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        onPressed: _deletingAll ? null : _deleteAll,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.error,
                          side: BorderSide(color: AppColors.error.withValues(alpha: 0.5)),
                          backgroundColor: AppColors.error.withValues(alpha: 0.06),
                        ),
                        icon: _deletingAll
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Symbols.delete_outline, size: 20),
                        label: Text(l10n.settingsDeleteAll),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),

                // About.
                _SettingsSection(
                  icon: Symbols.info_rounded,
                  title: l10n.settingsAboutTitle,
                  children: [
                    Text(
                      l10n.settingsAboutBody,
                      style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textSecondary, height: 1.7),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.icon,
    required this.title,
    required this.children,
    this.iconColor,
  });

  final IconData icon;
  final String title;
  final List<Widget> children;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ZeronCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: iconColor ?? theme.colorScheme.secondary),
              const SizedBox(width: AppSpacing.xs),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          ...children,
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary, height: 1.55),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.textTertiary),
          const SizedBox(width: AppSpacing.xs),
          Expanded(child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
        ],
      ),
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({required this.choice, required this.selected, required this.label, required this.onTap});

  final AccentChoice choice;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = choice.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: AppMotion.fast,
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.topStart,
                    end: AlignmentDirectional.bottomEnd,
                    colors: [colors.secondary, colors.primary, colors.deep],
                  ),
                  border: Border.all(
                    color: selected ? Colors.white : Colors.transparent,
                    width: 2.5,
                  ),
                  boxShadow: selected ? [BoxShadow(color: colors.glow, blurRadius: 16)] : const [],
                ),
                child: selected ? const Icon(Symbols.check, color: Colors.white, size: 24) : null,
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: selected ? AppColors.textPrimary : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({required this.icon, required this.label, required this.status});

  final IconData icon;
  final String label;
  final MediaAccessStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final color = switch (status) {
      MediaAccessStatus.granted || MediaAccessStatus.limited => AppColors.success,
      MediaAccessStatus.denied || MediaAccessStatus.notDetermined => AppColors.textSecondary,
      MediaAccessStatus.permanentlyDenied || MediaAccessStatus.restricted => AppColors.error,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.textTertiary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          const SizedBox(width: AppSpacing.xs),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Text(
              l10n.permissionStatusLabel(status),
              style: theme.textTheme.labelSmall?.copyWith(color: color == AppColors.textSecondary ? AppColors.textSecondary : color),
            ),
          ),
        ],
      ),
    );
  }
}
