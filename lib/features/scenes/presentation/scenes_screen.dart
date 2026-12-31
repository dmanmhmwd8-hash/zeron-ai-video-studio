import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/scenes/application/scene_job_controller.dart';
import 'package:zeron_ai_video_studio/features/scenes/application/scene_services.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

class ScenesScreen extends StatefulWidget {
  const ScenesScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<ScenesScreen> createState() => _ScenesScreenState();
}

class _ScenesScreenState extends State<ScenesScreen> {
  final SceneJobController _job = SceneJobController();
  List<SceneRange> _scenes = const [];
  String _ffmpegBin = 'ffmpeg';
  String? _error;

  String? _firstVideoPath(Project project) {
    MediaSource? video;
    for (final m in project.mediaSources) {
      if (m.type == MediaType.video) {
        video = m;
        break;
      }
    }
    if (video == null) return null;
    final storage = context.read<StorageManager>();
    return '${storage.mediaDirectory(project.id).path}/${video.relativePath.split('/').last}';
  }

  Future<void> _run() async {
    Project project;
    try {
      project = await context.read<ProjectRepository>().load(widget.projectId);
    } catch (e) {
      setState(() => _error = e.toString());
      return;
    }
    if (!mounted) return;
    final path = _firstVideoPath(project);
    if (path == null || !File(path).existsSync()) {
      setState(() => _error = 'no media');
      return;
    }
    final deps = context.read<AppDependencies>();
    final r = deps.runner;
    if (r is ProcessFfmpegRunner) _ffmpegBin = r.ffmpegExecutable;
    final partials = <String>[];
    await _job.run((job) async {
      job.setProgress(0.1, message: 'detect');
      final scenes = await detectScenes(path, ffmpegPath: _ffmpegBin);
      if (job.isCancelled) {
        await job.cleanupPartial(partials);
        return;
      }
      job.setProgress(0.5, message: 'rank');
      _scenes = scenes;
      if (job.isCancelled) {
        await job.cleanupPartial(partials);
        return;
      }
      job.setProgress(0.9);
    });
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _job.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.scenesTitle)),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ElevatedButton.icon(
                  key: const ValueKey('scenesRunButton'),
                  onPressed: _job.isRunning ? null : _run,
                  icon: const Icon(Symbols.play_arrow),
                  label: Text(l10n.scenesRun),
                ),
                const SizedBox(width: 12),
                if (_job.isRunning)
                  TextButton(
                    key: const ValueKey('scenesCancelButton'),
                    onPressed: _job.cancel,
                    child: Text(l10n.scenesCancel),
                  ),
              ],
            ),
            if (_job.isRunning) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _job.progress),
              Text(_job.message),
            ],
            if (_error != null) Text(_error!),
            const SizedBox(height: 12),
            Expanded(
              child: _scenes.isEmpty
                  ? Center(child: Text(l10n.scenesEmpty))
                  : ListView.builder(
                      itemCount: _scenes.length,
                      itemBuilder: (context, i) {
                        final s = _scenes[i];
                        return ListTile(
                          key: ValueKey('scene_$i'),
                          title: Text('${l10n.scenesShot} ${i + 1}'),
                          subtitle: Text(
                            '${(s.startMs / 1000).toStringAsFixed(1)}s - ${(s.endMs / 1000).toStringAsFixed(1)}s  ${l10n.scenesScore}: ${s.score.toStringAsFixed(2)}',
                          ),
                          trailing: Text('${l10n.scenesRankReason}: ${s.score.toStringAsFixed(2)}'),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
