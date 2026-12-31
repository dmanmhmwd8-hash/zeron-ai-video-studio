import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/features/scenes/application/scene_job_controller.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

class ScenesScreen extends StatefulWidget {
  const ScenesScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<ScenesScreen> createState() => _ScenesScreenState();
}

class _ScenesScreenState extends State<ScenesScreen> {
  late final SceneJobController _job = SceneJobController();

  @override
  void dispose() {
    _job.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    // Load project lazily inside the action to avoid async hang in tests.
    await _job.run(widget.projectId);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.scenesTitle)),
      body: ListenableBuilder(
        listenable: _job,
        builder: (context, _) {
          return Column(
            children: [
              if (!_job.running)
                ElevatedButton(
                  key: const ValueKey('scenesRun'),
                  onPressed: _run,
                  child: Text(l10n.scenesRun),
                )
              else ...[
                LinearProgressIndicator(value: _job.progress),
                ElevatedButton(
                  key: const ValueKey('scenesCancel'),
                  onPressed: _job.cancel,
                  child: Text(l10n.scenesCancel),
                ),
              ],
              if (_job.shots.isEmpty && !_job.running)
                Text(l10n.scenesEmpty),
              Expanded(
                child: ListView.builder(
                  itemCount: _job.shots.length,
                  itemBuilder: (context, i) {
                    final shot = _job.shots[i];
                    return ListTile(
                      title: Text('${l10n.scenesShot} ${i + 1}'),
                      subtitle: Text('${l10n.scenesScore}: ${shot.score.toStringAsFixed(2)}'),
                      trailing: Text('${l10n.scenesRankReason}: ${shot.reason}'),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
