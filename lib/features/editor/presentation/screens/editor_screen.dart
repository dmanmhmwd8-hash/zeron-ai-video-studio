import 'dart:async';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/core/platform/window_channel.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/impl/proxy_service.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/screens/editor_screen.dart';

// Minimal editor with scenes entry point for Phase 9.
class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.projectId});
  final String projectId;
  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.editorTitle),
        actions: [
          IconButton(
            key: const ValueKey('editorOpenScenes'),
            tooltip: l10n.scenesTitle,
            icon: const Icon(Symbols.movie_rounded),
            onPressed: () => context.push(AppRoutes.scenesFor(widget.projectId)),
          ),
        ],
      ),
      body: Center(child: Text(l10n.editorTitle)),
    );
  }
}
