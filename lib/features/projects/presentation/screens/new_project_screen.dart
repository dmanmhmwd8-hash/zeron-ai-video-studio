import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_list_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/l10n/l10n_extensions.dart';

/// Creates a real project on disk: name, aspect ratio, frame rate and
/// resolution. Every choice is validated before the project is written.
class NewProjectScreen extends StatefulWidget {
  const NewProjectScreen({super.key});

  @override
  State<NewProjectScreen> createState() => _NewProjectScreenState();
}

class _NewProjectScreenState extends State<NewProjectScreen> {
  static const int _maxNameLength = 60;
  static const int _maxCustomUnit = 99;

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _customWidthController = TextEditingController(text: '9');
  final TextEditingController _customHeightController = TextEditingController(text: '16');

  AspectRatioPreset _preset = AspectRatioPreset.portrait9x16;
  int _fps = 30;
  ResolutionPreset _resolution = ResolutionPreset.p1080;
  bool _creating = false;
  String? _submitError;

  @override
  void dispose() {
    _nameController.dispose();
    _customWidthController.dispose();
    _customHeightController.dispose();
    super.dispose();
  }

  AspectRatioSpec? _selectedAspectRatio() {
    if (_preset != AspectRatioPreset.custom) return AspectRatioSpec.fromPreset(_preset);
    final width = int.tryParse(_customWidthController.text.trim());
    final height = int.tryParse(_customHeightController.text.trim());
    if (width == null || height == null) return null;
    if (width < 1 || height < 1 || width > _maxCustomUnit || height > _maxCustomUnit) return null;
    return AspectRatioSpec(width: width, height: height);
  }

  Future<void> _submit() async {
    if (_creating) return;
    final l10n = AppLocalizations.of(context);
    final formValid = _formKey.currentState?.validate() ?? false;
    final aspectRatio = _selectedAspectRatio();
    if (!formValid || aspectRatio == null) return;

    setState(() {
      _creating = true;
      _submitError = null;
    });

    final draft = ProjectDraft(
      name: _nameController.text.trim(),
      aspectRatio: aspectRatio,
      fps: _fps,
      resolutionPreset: _resolution,
    );

    try {
      final project = await context.read<ProjectListController>().create(draft);
      if (!mounted) return;
      context.pushReplacement(AppRoutes.project(project.id));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _submitError = l10n.newProjectCreateFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final aspectRatio = _selectedAspectRatio();
    final ResolutionSpec? resolution = aspectRatio == null
        ? null
        : ResolutionSpec.forRatio(aspectRatio, _resolution);
    final accent = theme.colorScheme.primary;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.newProjectTitle)),
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxl),
          child: ContentFrame(
            maxWidth: 760,
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    controller: _nameController,
                    autofocus: true,
                    maxLength: _maxNameLength,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: l10n.newProjectNameLabel,
                      hintText: l10n.newProjectNameHint,
                      prefixIcon: const Icon(Symbols.edit, size: 20),
                    ),
                    validator: (value) {
                      final trimmed = (value ?? '').trim();
                      if (trimmed.isEmpty) return l10n.newProjectNameRequired;
                      if (trimmed.length > _maxNameLength) return l10n.newProjectNameTooLong;
                      return null;
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),

                  _FieldTitle(icon: Symbols.tune, title: l10n.newProjectAspectRatio),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final preset in AspectRatioPreset.values)
                        SelectChip(
                          label: l10n.aspectRatioPresetLabel(preset),
                          selected: _preset == preset,
                          onTap: _creating ? null : () => setState(() => _preset = preset),
                        ),
                    ],
                  ),
                  if (_preset == AspectRatioPreset.custom) ...[
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      l10n.newProjectCustomRatio,
                      style: theme.textTheme.labelMedium?.copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _customWidthController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            maxLength: 2,
                            decoration: InputDecoration(labelText: l10n.newProjectCustomWidth, counterText: ''),
                            onChanged: (_) => setState(() {}),
                            validator: (value) => _validateCustomUnit(value, l10n),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Text(':', style: theme.textTheme.titleMedium),
                          ),
                        ),
                        Expanded(
                          child: TextFormField(
                            controller: _customHeightController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            maxLength: 2,
                            decoration: InputDecoration(labelText: l10n.newProjectCustomHeight, counterText: ''),
                            onChanged: (_) => setState(() {}),
                            validator: (value) => _validateCustomUnit(value, l10n),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: AppSpacing.xl),

                  _FieldTitle(icon: Symbols.movie, title: l10n.newProjectFps),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final fps in ProjectSettings.selectableFps)
                        SelectChip(
                          label: l10n.fpsValue(fps.toString()),
                          selected: _fps == fps,
                          onTap: _creating ? null : () => setState(() => _fps = fps),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xl),

                  _FieldTitle(icon: Symbols.movie_creation_rounded, title: l10n.newProjectResolution),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final preset in ResolutionPreset.selectable)
                        SelectChip(
                          label: l10n.resolutionPresetLabel(preset),
                          selected: _resolution == preset,
                          onTap: _creating ? null : () => setState(() => _resolution = preset),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xl),

                  ZeronCard(
                    borderColor: accent.withValues(alpha: 0.35),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                          child: Icon(Symbols.movie_creation_rounded, color: accent),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(l10n.newProjectOutputPreview, style: theme.textTheme.labelMedium?.copyWith(color: AppColors.textSecondary)),
                              const SizedBox(height: 4),
                              if (resolution != null && aspectRatio != null) ...[
                                Text(
                                  l10n.pixelSize(resolution.width, resolution.height),
                                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${aspectRatio.label} · ${l10n.aspectRatioOrientationLabel(aspectRatio)} · ${l10n.fpsValue(_fps.toString())}',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ] else
                                Text(l10n.newProjectPreviewUnavailable, style: theme.textTheme.bodySmall),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: _BottomBar(
        errorMessage: _submitError,
        creating: _creating,
        onCreate: _submit,
      ),
    );
  }

  String? _validateCustomUnit(String? value, AppLocalizations l10n) {
    final parsed = int.tryParse((value ?? '').trim());
    if (parsed == null || parsed < 1 || parsed > _maxCustomUnit) {
      return l10n.newProjectCustomRatioInvalid;
    }
    return null;
  }
}

class _FieldTitle extends StatelessWidget {
  const _FieldTitle({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.textSecondary),
        const SizedBox(width: 8),
        Text(title, style: theme.textTheme.titleSmall),
      ],
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.errorMessage, required this.creating, required this.onCreate});

  final String? errorMessage;
  final bool creating;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final horizontal = ContentFrame.horizontalPadding(context);
    final theme = Theme.of(context);

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.outlineSoft)),
      ),
      child: SafeArea(
        top: false,
        child: ContentFrame(
          maxWidth: 760,
          padding: EdgeInsets.fromLTRB(horizontal, AppSpacing.sm, horizontal, AppSpacing.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (errorMessage != null) ...[
                MessagePanel(
                  tone: MessageTone.error,
                  icon: Symbols.error_rounded,
                  message: errorMessage!,
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              FilledButton.icon(
                onPressed: creating ? null : onCreate,
                icon: creating
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: theme.colorScheme.onPrimary),
                      )
                    : const Icon(Symbols.check, size: 20),
                label: Text(creating ? l10n.newProjectCreating : l10n.newProjectCreate),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
