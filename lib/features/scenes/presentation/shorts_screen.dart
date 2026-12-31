import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/features/scenes/application/scene_job_controller.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

class ShortsScreen extends StatefulWidget {
  const ShortsScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<ShortsScreen> createState() => _ShortsScreenState();
}

class _ShortsScreenState extends State<ShortsScreen> {
  late final SceneJobController _job = SceneJobController();
  int _count = 3;
  bool _burnSubtitles = false;

  @override
  void dispose() {
    _job.dispose();
    super.dispose();
  }

  Future<void> _export() async {
    await _job.exportShorts(widget.projectId, _count, _burnSubtitles);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.shortsTitle)),
      body: ListenableBuilder(
        listenable: _job,
        builder: (context, _) {
          return Column(
            children: [
              Row(
                children: [
                  Text(l10n.shortsCount),
                  DropdownButton<int>(
                    value: _count,
                    items: [1, 2, 3, 5]
                        .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                        .toList(),
                    onChanged: (v) => setState(() => _count = v ?? _count),
                  ),
                ],
              ),
              SwitchListTile(
                title: Text(l10n.shortsSubtitles),
                value: _burnSubtitles,
                onChanged: (v) => setState(() => _burnSubtitles = v),
              ),
              if (!_job.running)
                ElevatedButton(
                  key: const ValueKey('shortsExport'),
                  onPressed: _export,
                  child: Text(l10n.shortsExport),
                )
              else ...[
                LinearProgressIndicator(value: _job.progress),
                ElevatedButton(
                  key: const ValueKey('shortsCancel'),
                  onPressed: _job.cancel,
                  child: Text(l10n.scenesCancel),
                ),
              ],
              if (_job.shorts.isEmpty && !_job.running)
                Text(l10n.shortsEmpty),
              Expanded(
                child: ListView.builder(
                  itemCount: _job.shorts.length,
                  itemBuilder: (context, i) {
                    final s = _job.shorts[i];
                    return ListTile(
                      title: Text('${l10n.shortsDuration}: ${s.duration.inSeconds}s'),
                      subtitle: Text('${l10n.shortsWhy}: ${s.reason}'),
                      trailing: Text('Score: ${s.score.toStringAsFixed(2)}'),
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
