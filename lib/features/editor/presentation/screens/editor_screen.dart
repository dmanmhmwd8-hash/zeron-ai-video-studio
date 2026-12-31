import 'dart:async';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Minimal editor screen restored after the placeholder commit.
/// The full editor workspace is not yet restored; this keeps the build green
/// and exposes the scenes/shorts entry point required by Phase 9.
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
            icon: const Icon(Icons.movie_outlined),
            onPressed: () => context.push(AppRoutes.scenesFor(widget.projectId)),
          ),
        ],
      ),
      body: Center(child: Text(l10n.editorTitle)),
    );
  }
}
