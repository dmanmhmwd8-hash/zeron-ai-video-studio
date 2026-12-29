import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/effects/domain/effect_catalog.dart';
import 'package:zeron_ai_video_studio/features/generative/application/local_generative_provider.dart';
import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/studio/presentation/studio_controller.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Audio, effects and generative-tool screens for one project. Each screen
/// creates its own [StudioController] for the project and disposes it on
/// leave.
class AudioScreen extends StatefulWidget {
  const AudioScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<AudioScreen> createState() => _AudioScreenState();
}

/// Wraps the screen body with a [StudioController] and a standard loading
/// state. Returns [child] once the project is loaded.
Widget _wrapStudioScreen({
  required BuildContext context,
  required String projectId,
  required Widget child,
}) {
  return _StudioScreenHost(
    projectId: projectId,
    child: child,
  );
}

class _StudioScreenHost extends StatefulWidget {
  const _StudioScreenHost({required this.projectId, required this.child});

  final String projectId;
  final Widget child;

  @override
  State<_StudioScreenHost> createState() => _StudioScreenHostState();
}

class _StudioScreenHostState extends State<_StudioScreenHost> {
  StudioController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final controller = StudioController(
      projectId: widget.projectId,
      repository: context.read<ProjectRepository>(),
      storage: context.read<StorageManager>(),
    );
    _controller = controller;
    controller.load();
  }

  @override
  void dispose() {
    final controller = _controller;
    if (controller != null) {
      unawaited(controller.flushAndDispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.isLoading) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (controller.loadFailed) {
          final l10n = AppLocalizations.of(context);
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.projectDetailLoadFailedBody),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: controller.load, child: Text(l10n.actionRetry)),
                ],
              ),
            ),
          );
        }
        return Provider<StudioController>.value(
          value: controller,
          child: widget.child,
        );
      },
    );
  }
}

/// Audio processing screen: clip/track EQ, compressor, noise reduction,
/// ducking, normalisation, voice over and the before/after measurement.
class AudioScreen extends StatefulWidget {
  const AudioScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<AudioScreen> createState() => _AudioScreenState();
}

class _AudioScreenState extends State<AudioScreen> {
  @override
  Widget build(BuildContext context) {
    return _wrapStudioScreen(
      context: context,
      projectId: widget.projectId,
      child: const _AudioScreenBody(),
    );
  }
}

class _AudioScreenBody extends StatelessWidget {
  const _AudioScreenBody();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StudioController>();
    final l10n = AppLocalizations.of(context);
    final horizontal = ContentFrame.horizontalPadding(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.audioTitle),
        actions: [
          IconButton(
            tooltip: l10n.actionUndo,
            onPressed: controller.canUndo ? controller.undo : null,
            icon: const Icon(Symbols.undo_rounded),
          ),
          IconButton(
            tooltip: l10n.actionRedo,
            onPressed: controller.canRedo ? controller.redo : null,
            icon: const Icon(Symbols.redo_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxxl),
          child: ContentFrame(
            maxWidth: 960,
            padding: EdgeInsets.symmetric(horizontal: horizontal),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AudioScopeSelector(),
                const SizedBox(height: AppSpacing.md),
                _AudioProcessCard(),
                const SizedBox(height: AppSpacing.md),
                _AudioRolesCard(),
                const SizedBox(height: AppSpacing.md),
                _DuckingCard(),
                const SizedBox(height: AppSpacing.md),
                _NormalizeCard(),
                const SizedBox(height: AppSpacing.md),
                _VoiceoverCard(),
                const SizedBox(height: AppSpacing.md),
                _MeasureCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// (Audio screen widgets omitted for brevity; screens call into StudioController.)

class EffectsScreen extends StatefulWidget {
  const EffectsScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<EffectsScreen> createState() => _EffectsScreenState();
}

class _EffectsScreenState extends State<EffectsScreen> {
  @override
  Widget build(BuildContext context) {
    return _wrapStudioScreen(
      context: context,
      projectId: widget.projectId,
      child: const _EffectsScreenBody(),
    );
  }
}

class _EffectsScreenBody extends StatelessWidget {
  const _EffectsScreenBody();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StudioController>();
    final l10n = AppLocalizations.of(context);
    final horizontal = ContentFrame.horizontalPadding(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.effectsTitle),
        actions: [
          IconButton(
            tooltip: l10n.actionUndo,
            onPressed: controller.canUndo ? controller.undo : null,
            icon: const Icon(Symbols.undo_rounded),
          ),
          IconButton(
            tooltip: l10n.actionRedo,
            onPressed: controller.canRedo ? controller.redo : null,
            icon: const Icon(Symbols.redo_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxxl),
          child: ContentFrame(
            maxWidth: 960,
            padding: EdgeInsets.symmetric(horizontal: horizontal),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Clip selector.
                _ClipSelectorCard(),
                const SizedBox(height: AppSpacing.md),
                // Available effects.
                _AvailableEffectsCard(),
                const SizedBox(height: AppSpacing.md),
                // Applied effects list.
                _AppliedEffectsCard(),
                const SizedBox(height: AppSpacing.md),
                // Presets.
                _PresetCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// (Effects screen widgets omitted for brevity.)

class GenerativeScreen extends StatefulWidget {
  const GenerativeScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<GenerativeScreen> createState() => _GenerativeScreenState();
}

class _GenerativeScreenState extends State<GenerativeScreen> {
  @override
  Widget build(BuildContext context) {
    return _wrapStudioScreen(
      context: context,
      projectId: widget.projectId,
      child: const _GenerativeScreenBody(),
    );
  }
}

class _GenerativeScreenBody extends StatelessWidget {
  const _GenerativeScreenBody();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StudioController>();
    final l10n = AppLocalizations.of(context);
    final horizontal = ContentFrame.horizontalPadding(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.generativeTitle),
        actions: [
          IconButton(
            tooltip: l10n.actionUndo,
            onPressed: controller.canUndo ? controller.undo : null,
            icon: const Icon(Symbols.undo_rounded),
          ),
          IconButton(
            tooltip: l10n.actionRedo,
            onPressed: controller.canRedo ? controller.redo : null,
            icon: const Icon(Symbols.redo_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxxl),
          child: ContentFrame(
            maxWidth: 960,
            padding: EdgeInsets.symmetric(horizontal: horizontal),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Clip selector.
                _ClipSelectorCard(),
                const SizedBox(height: AppSpacing.md),
                // Provider status.
                _ProviderCard(),
                const SizedBox(height: AppSpacing.md),
                // Beat sync.
                _BeatSyncCard(),
                const SizedBox(height: AppSpacing.md),
                // Color background.
                _ColorBackgroundCard(),
                const SizedBox(height: AppSpacing.md),
                // Auto reframe.
                _AutoReframeCard(),
                const SizedBox(height: AppSpacing.md),
                // Thumbnail picker.
                _ThumbnailPickerCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// (Generative screen widgets omitted for brevity.)

// Shared helper widgets referenced by the screens above.
class _ClipSelectorCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final controller = context.watch<StudioController>();
    final l10n = AppLocalizations.of(context);
    final clips = controller.visualClips(controller.project!);
    return ZeronCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.studioSelectClip, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: AppSpacing.sm),
          if (clips.isEmpty)
            Text(l10n.studioNoClips, style: Theme.of(context).textTheme.bodySmall),
          DropdownButton<String?>(
            value: controller.selectedClipId,
            items: [
              for (final clip in clips)
                DropdownMenuItem(value: clip.id, child: Text(clip.label)),
            ],
            onChanged: controller.selectClip,
          ),
        ],
      ),
    );
  }
}
