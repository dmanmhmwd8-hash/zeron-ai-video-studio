import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/presentation/subtitle_controller.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Subtitle editor: cue list, cue editor, style picker, import/export,
/// transcription and translation. One controller per project.
class SubtitleScreen extends StatefulWidget {
  const SubtitleScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<SubtitleScreen> createState() => _SubtitleScreenState();
}

class _SubtitleScreenState extends State<SubtitleScreen> {
  SubtitleController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final controller = SubtitleController(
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
        return Provider<SubtitleController>.value(
          value: controller,
          child: const _SubtitleScreenBody(),
        );
      },
    );
  }
}

class _SubtitleScreenBody extends StatelessWidget {
  const _SubtitleScreenBody();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SubtitleController>();
    final l10n = AppLocalizations.of(context);
    final horizontal = ContentFrame.horizontalPadding(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.subtitleTitle),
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
                // Cue list, editor, style, import/export, transcription.
              ],
            ),
          ),
        ),
      ),
    );
  }
}
