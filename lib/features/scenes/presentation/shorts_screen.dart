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

class ShortsScreen extends StatefulWidget {
  const ShortsScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<ShortsScreen> createState() => _ShortsScreenState();
}

class _ShortsScreenState extends State<ShortsScreen> {
  final SceneJobController _job = SceneJobController();
  int _count = 3;
  bool _burnSubtitles = false;
  List<ShortReel> _shorts = const [];
  String? _error;

  Future<void> _export() async {
    Project project;
    try {
      project = await context.read<ProjectRepository>().load(widget.projectId);
    } catch (e) {
      setState(() => _error = e.toString());
      return;
    }
    if (!mounted) return;
    MediaSource? video;
    for (final m in project.mediaSources) {
      if (m.type == MediaType.video) {
        video = m;
        break;
      }
    }
    if (video == null) {
      setState(() => _error = 'no media');
      return;
    }
    final storage = context.read<StorageManager>();
    final path = '${storage.mediaDirectory(project.id).path}/${video.relativePath.split('/').last}';
    if (!File(path).existsSync()) {
      setState(() => _error = 'no media');
      return;
    }
    final deps = context.read<AppDependencies>();
    final r = deps.runner;
    final ffmpegBin = r is ProcessFfmpegRunner ? r.ffmpegExecutable : 'ffmpeg';
    final outDir = '${Directory.systemTemp.path}/shorts_${widget.projectId}';
    await Directory(outDir).create(recursive: true);
    final partials = <String>[];
    await _job.run((job) async {
      job.setProgress(0.1, message: 'prepare');
      final reels = await exportShorts(
        inputPath: path,
        outputDir: outDir,
        ffmpegPath: ffmpegBin,
        count: _count,
        subtitlePath: _burnSubtitles ? null : null,
      );
      for (final r in reels) {
        partials.add(r.path);
      }
      if (job.isCancelled) {
        await job.cleanupPartial(partials);
        _shorts = const [];
        return;
      }
      _shorts = reels;
      job.setProgress(1.0);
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
      appBar: AppBar(title: Text(l10n.shortsTitle)),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.shortsCount),
            Slider(
              key: const ValueKey('shortsCountSlider'),
              value: _count.toDouble(),
              min: 1,
              max: 6,
              divisions: 5,
              label: '$_count',
              onChanged: (v) => setState(() => _count = v.round()),
            ),
            SwitchListTile(
              title: Text(l10n.shortsSubtitles),
              value: _burnSubtitles,
              onChanged: (v) => setState(() => _burnSubtitles = v),
            ),
            Row(
              children: [
                ElevatedButton.icon(
                  key: const ValueKey('shortsExportButton'),
                  onPressed: _job.isRunning ? null : _export,
                  icon: const Icon(Symbols.movie),
                  label: Text(l10n.shortsExport),
                ),
                const SizedBox(width: 12),
                if (_job.isRunning)
                  TextButton(
                    key: const ValueKey('shortsCancelButton'),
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
              child: _shorts.isEmpty
                  ? Center(child: Text(l10n.shortsEmpty))
                  : ListView.builder(
                      itemCount: _shorts.length,
                      itemBuilder: (context, i) {
                        final s = _shorts[i];
                        return ListTile(
                          key: ValueKey('short_$i'),
                          title: Text('${l10n.shortsDuration}: ${(s.durationMs / 1000).toStringAsFixed(1)}s'),
                          subtitle: Text('${l10n.scenesScore}: ${s.score.toStringAsFixed(2)}'),
                          trailing: Text(s.reason),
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
