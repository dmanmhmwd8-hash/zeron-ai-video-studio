import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/camera_switch/application/camera_switch_service.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

class CameraSwitchScreen extends StatefulWidget {
  const CameraSwitchScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<CameraSwitchScreen> createState() => _CameraSwitchScreenState();
}

class _CameraSwitchScreenState extends State<CameraSwitchScreen> {
  final CameraSwitchService _service = CameraSwitchService();
  List<String> _cameraPaths = const [];
  List<CameraCut> _cuts = const [];
  Map<int, int> _speakerToCamera = {};
  int _speakerCount = 2;
  int _minShotMs = 1000;
  bool _crossfade = false;
  bool _running = false;
  String? _error;
  String? _outputPath;

  String _ffmpegBin = 'ffmpeg';

  Future<void> _loadMedia() async {
    Project project;
    try {
      project = await context.read<ProjectRepository>().load(widget.projectId);
    } catch (e) {
      setState(() => _error = e.toString());
      return;
    }
    if (!mounted) return;
    final storage = context.read<StorageManager>();
    final paths = <String>[];
    for (final m in project.mediaSources) {
      if (m.type == MediaType.video) {
        paths.add('${storage.mediaDirectory(project.id).path}/${m.relativePath.split('/').last}');
      }
    }
    setState(() => _cameraPaths = paths);
    final deps = context.read<AppDependencies>();
    final r = deps.runner;
    if (r is ProcessFfmpegRunner) _ffmpegBin = r.ffmpegExecutable;
  }

  Future<void> _run() async {
    if (_cameraPaths.isEmpty) {
      await _loadMedia();
    }
    if (_cameraPaths.isEmpty) {
      setState(() => _error = 'no media');
      return;
    }
    setState(() {
      _running = true;
      _error = null;
      _outputPath = null;
    });
    try {
      final segments = await _service.detectSpeakers(
        _cameraPaths.first,
        ffmpegPath: _ffmpegBin,
        speakerCount: _speakerCount,
        minShotMs: _minShotMs,
      );
      final speakers = segments.map((s) => s.speakerId).toSet().toList()..sort();
      final mapping = <int, int>{};
      for (var i = 0; i < speakers.length; i++) {
        mapping[speakers[i]] = i.clamp(0, _cameraPaths.length - 1);
      }
      _speakerToCamera = mapping;
      final cuts = _service.buildCutList(
        segments,
        speakerToCamera: _speakerToCamera,
        minShotMs: _minShotMs,
        crossfadeMs: _crossfade ? 300 : 0,
      );
      final outDir = '${Directory.systemTemp.path}/camswitch_${widget.projectId}';
      await Directory(outDir).create(recursive: true);
      final outPath = '$outDir/switched.mp4';
      final ok = await _service.exportSwitched(
        cuts: cuts,
        cameraPaths: _cameraPaths,
        outputPath: outPath,
        ffmpegPath: _ffmpegBin,
        crossfadeMs: _crossfade ? 300 : 0,
      );
      if (!ok) throw StateError('export failed');
      setState(() {
        _cuts = cuts;
        _outputPath = outPath;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _running = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _loadMedia();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Camera switch by speaker')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Camera angles: ${_cameraPaths.length}'),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Speakers'),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: _speakerCount,
                  items: [2, 3, 4]
                      .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                      .toList(),
                  onChanged: (v) => setState(() => _speakerCount = v ?? 2),
                ),
                const SizedBox(width: 16),
                const Text('Minimum shot'),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: _minShotMs,
                  items: const [500, 1000, 2000]
                      .map((n) => DropdownMenuItem(value: n, child: Text('${n}ms')))
                      .toList(),
                  onChanged: (v) => setState(() => _minShotMs = v ?? 1000),
                ),
              ],
            ),
            SwitchListTile(
              title: const Text('Crossfade'),
              value: _crossfade,
              onChanged: (v) => setState(() => _crossfade = v),
            ),
            if (_speakerToCamera.isNotEmpty) ...[
              const Text('Speaker to camera'),
              for (final entry in _speakerToCamera.entries)
                Row(
                  children: [
                    Text('Speaker ${entry.key}'),
                    const SizedBox(width: 8),
                    DropdownButton<int>(
                      value: entry.value,
                      items: List.generate(
                        _cameraPaths.length,
                        (i) => DropdownMenuItem(value: i, child: Text('Cam ${i + 1}')),
                      ),
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() => _speakerToCamera[entry.key] = v);
                      },
                    ),
                  ],
                ),
            ],
            Row(
              children: [
                ElevatedButton.icon(
                  key: const ValueKey('cameraSwitchRunButton'),
                  onPressed: _running ? null : _run,
                  icon: const Icon(Symbols.play_arrow),
                  label: const Text('Run camera switch'),
                ),
                if (_running) ...[
                  const SizedBox(width: 12),
                  const CircularProgressIndicator(),
                ],
              ],
            ),
            if (_error != null) Text(_error!),
            if (_outputPath != null) Text('Output: $_outputPath'),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: _cuts.length,
                itemBuilder: (context, i) {
                  final c = _cuts[i];
                  return ListTile(
                    key: ValueKey('cut_$i'),
                    title: Text('Cut ${i + 1}: cam ${c.cameraIndex + 1}'),
                    subtitle: Text('${(c.startMs / 1000).toStringAsFixed(2)}s - ${(c.endMs / 1000).toStringAsFixed(2)}s'),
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
