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
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

class CameraSwitchScreen extends StatefulWidget {
  const CameraSwitchScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<CameraSwitchScreen> createState() => _CameraSwitchScreenState();
}

class _CameraSwitchAngle {
  const _CameraSwitchAngle({
    required this.media,
    required this.path,
    required this.name,
  });

  final MediaSource media;
  final String path;
  final String name;
}

class _CameraSwitchScreenState extends State<CameraSwitchScreen> {
  final CameraSwitchService _service = CameraSwitchService();
  final Map<String, TextEditingController> _offsetControllers = {};
  final Map<String, bool> _offsetConfirmed = {};

  Project? _project;
  TimelineHistory? _history;
  List<_CameraSwitchAngle> _angles = const [];
  List<SpeakerSegment> _segments = const [];
  List<CameraCut> _cuts = const [];
  Map<int, int> _speakerToCamera = {};

  int _masterIndex = 0;
  int _speakerCount = 2;
  int _minShotMs = 1000;
  bool _crossfade = false;
  bool _loading = true;
  bool _running = false;
  bool _cancelled = false;
  double _progress = 0;
  String? _error;
  String? _message;
  String? _outputPath;
  String _ffmpegBin = 'ffmpeg';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in _offsetControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _resolvePath(StorageManager storage, String projectId, MediaSource media) {
    if (media.isReferenced) return media.originalPath ?? '';
    return storage.resolveProjectPath(projectId, media.relativePath) ?? '';
  }

  Future<void> _load() async {
    try {
      final project = await context.read<ProjectRepository>().load(widget.projectId);
      if (!mounted) return;
      final storage = context.read<StorageManager>();
      final deps = context.read<AppDependencies>();
      final runner = deps.runner;
      if (runner is ProcessFfmpegRunner) _ffmpegBin = runner.ffmpegExecutable;
      final angles = <_CameraSwitchAngle>[];
      for (final media in project.mediaSources) {
        if (media.type != MediaType.video) continue;
        final path = _resolvePath(storage, project.id, media);
        angles.add(_CameraSwitchAngle(media: media, path: path, name: media.name));
        _offsetControllers.putIfAbsent(media.id, () => TextEditingController(text: '0'));
        _offsetConfirmed.putIfAbsent(media.id, () => false);
      }
      setState(() {
        _project = project;
        _history = TimelineHistory(project);
        _angles = angles;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = AppLocalizations.of(context).cameraSwitchError;
      });
    }
  }

  int _angleOffsetMs(int index) {
    if (index == 0 || index == _masterIndex) return 0;
    final angle = _angles[index];
    if (_offsetConfirmed[angle.media.id] != true) return 0;
    final parsed = int.tryParse(_offsetControllers[angle.media.id]?.text.trim() ?? '');
    return parsed ?? 0;
  }

  List<int> _cameraOffsetsMs() => [
    for (var i = 0; i < _angles.length; i++) _angleOffsetMs(i),
  ];

  Future<void> _detect() async {
    final l10n = AppLocalizations.of(context);
    if (_angles.isEmpty) {
      setState(() => _error = l10n.cameraSwitchNoMedia);
      return;
    }
    final master = _angles[_masterIndex.clamp(0, _angles.length - 1)];
    if (master.path.isEmpty || !File(master.path).existsSync()) {
      setState(() => _error = l10n.cameraSwitchNoMedia);
      return;
    }
    final project = _project;
    final transcript = <TranscriptSpan>[
      if (project != null)
        for (final cue in readSubtitleCues(project))
          TranscriptSpan(startMs: cue.startMs, endMs: cue.endMs, text: cue.text),
    ];
    setState(() {
      _running = true;
      _cancelled = false;
      _progress = 0;
      _error = null;
      _message = null;
      _outputPath = null;
    });
    try {
      final segments = await _service.detectSpeakers(
        master.path,
        ffmpegPath: _ffmpegBin,
        speakerCount: _speakerCount,
        minShotMs: _minShotMs,
        transcript: transcript,
        isCancelled: () => _cancelled,
      );
      if (!mounted) return;
      if (_cancelled) {
        setState(() => _progress = 0);
        return;
      }
      if (segments.isEmpty) {
        setState(() => _error = l10n.cameraSwitchNoSpeech);
        return;
      }
      final speakers = segments.map((s) => s.speakerId).toSet().toList()..sort();
      final mapping = <int, int>{
        for (var i = 0; i < speakers.length; i++) speakers[i]: i % _angles.length,
      };
      final cuts = _service.buildCutList(
        segments,
        speakerToCamera: mapping,
        minShotMs: _minShotMs,
        crossfadeMs: _crossfade ? 300 : 0,
      );
      setState(() {
        _segments = segments;
        _speakerToCamera = mapping;
        _cuts = cuts;
        _progress = 1;
      });
    } catch (_) {
      if (mounted) setState(() => _error = l10n.cameraSwitchError);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  void _rebuildCuts() {
    final cuts = _service.buildCutList(
      _segments,
      speakerToCamera: _speakerToCamera,
      minShotMs: _minShotMs,
      crossfadeMs: _crossfade ? 300 : 0,
    );
    setState(() {
      _cuts = cuts;
      _error = null;
    });
  }

  void _setSpeakerCamera(int speakerId, int cameraIndex) {
    _speakerToCamera = {..._speakerToCamera, speakerId: cameraIndex};
    _rebuildCuts();
  }

  void _setCutCamera(int index, int cameraIndex) {
    if (index < 0 || index >= _cuts.length) return;
    final cuts = [..._cuts];
    cuts[index] = cuts[index].copyWith(cameraIndex: cameraIndex);
    setState(() {
      _cuts = cuts;
      _error = null;
    });
  }

  int _maxTimelineMs() {
    var max = _cuts.isEmpty ? 0 : _cuts.last.endMs;
    if (_angles.isNotEmpty) {
      final master = _angles[_masterIndex.clamp(0, _angles.length - 1)].media;
      final duration = master.durationMs ?? 0;
      if (duration > max) max = duration;
    }
    return max;
  }

  void _editCutStart(int index, int value) {
    if (index < 0 || index >= _cuts.length) return;
    final l10n = AppLocalizations.of(context);
    final cuts = [..._cuts];
    final minStart = index == 0 ? 0 : cuts[index - 1].startMs + _minShotMs;
    final maxStart = cuts[index].endMs - _minShotMs;
    if (value < minStart || value > maxStart) {
      setState(() => _error = l10n.cameraSwitchCutTooShort);
      return;
    }
    if (index > 0) {
      cuts[index - 1] = cuts[index - 1].copyWith(endMs: value);
    }
    cuts[index] = cuts[index].copyWith(startMs: value);
    setState(() {
      _cuts = cuts;
      _error = null;
    });
  }

  void _editCutEnd(int index, int value) {
    if (index < 0 || index >= _cuts.length) return;
    final l10n = AppLocalizations.of(context);
    final cuts = [..._cuts];
    final minEnd = cuts[index].startMs + _minShotMs;
    final maxEnd = index == cuts.length - 1
        ? _maxTimelineMs()
        : cuts[index + 1].endMs - _minShotMs;
    if (value < minEnd || value > maxEnd) {
      setState(() => _error = l10n.cameraSwitchCutTooShort);
      return;
    }
    if (index < cuts.length - 1) {
      cuts[index + 1] = cuts[index + 1].copyWith(startMs: value);
    }
    cuts[index] = cuts[index].copyWith(endMs: value);
    setState(() {
      _cuts = cuts;
      _error = null;
    });
  }

  Future<void> _export() async {
    final l10n = AppLocalizations.of(context);
    if (!_service.cutsAreValid(
      _cuts,
      cameraCount: _angles.length,
      minShotMs: _minShotMs,
    )) {
      setState(() => _error = l10n.cameraSwitchCutTooShort);
      return;
    }
    final storage = context.read<StorageManager>();
    final outputPath =
        '${storage.exportsDirectory.path}${Platform.pathSeparator}camera_switch_${widget.projectId}.mp4';
    setState(() {
      _running = true;
      _cancelled = false;
      _progress = 0;
      _error = null;
      _message = null;
      _outputPath = null;
    });
    try {
      await Directory(storage.exportsDirectory.path).create(recursive: true);
      final ok = await _service.exportSwitched(
        cuts: _cuts,
        cameraPaths: [for (final angle in _angles) angle.path],
        cameraOffsetsMs: _cameraOffsetsMs(),
        outputPath: outputPath,
        ffmpegPath: _ffmpegBin,
        crossfadeMs: _crossfade ? 300 : 0,
        isCancelled: () => _cancelled,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      if (!mounted) return;
      if (_cancelled) return;
      if (!ok) {
        setState(() => _error = l10n.cameraSwitchError);
        return;
      }
      setState(() {
        _outputPath = outputPath;
        _message = l10n.cameraSwitchExported;
        _progress = 1;
      });
    } catch (_) {
      if (mounted) setState(() => _error = l10n.cameraSwitchError);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _apply() async {
    final l10n = AppLocalizations.of(context);
    final history = _history;
    final repository = context.read<ProjectRepository>();
    if (history == null) return;
    if (!_service.cutsAreValid(
      _cuts,
      cameraCount: _angles.length,
      minShotMs: _minShotMs,
    )) {
      setState(() => _error = l10n.cameraSwitchCutTooShort);
      return;
    }
    try {
      final cameras = [
        for (var i = 0; i < _angles.length; i++)
          CameraAngle(
            mediaId: _angles[i].media.id,
            name: _angles[i].name,
            offsetMs: _angleOffsetMs(i),
          ),
      ];
      history.execute(
        ApplyCameraSwitchCommand(cuts: _cuts, cameras: cameras),
      );
      final saved = await repository.save(history.project);
      history.reset(saved);
      if (!mounted) return;
      setState(() {
        _project = saved;
        _error = null;
        _message = l10n.cameraSwitchApplied;
      });
    } catch (_) {
      if (mounted) setState(() => _error = l10n.cameraSwitchError);
    }
  }

  Future<void> _undo() async {
    final history = _history;
    if (history == null || !history.canUndo) return;
    final repository = context.read<ProjectRepository>();
    try {
      history.undo();
      final saved = await repository.save(history.project);
      history.reset(saved);
      if (!mounted) return;
      setState(() {
        _project = saved;
        _error = null;
        _message = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = AppLocalizations.of(context).cameraSwitchError);
      }
    }
  }

  Future<void> _redo() async {
    final history = _history;
    if (history == null || !history.canRedo) return;
    final repository = context.read<ProjectRepository>();
    try {
      history.redo();
      final saved = await repository.save(history.project);
      history.reset(saved);
      if (!mounted) return;
      setState(() {
        _project = saved;
        _error = null;
        _message = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = AppLocalizations.of(context).cameraSwitchError);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final history = _history;
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.cameraSwitchTitle)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(l10n.cameraSwitchTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Text(l10n.cameraSwitchMaster),
              const SizedBox(width: 8),
              if (_angles.isNotEmpty)
                DropdownButton<int>(
                  key: const ValueKey('cameraSwitchMasterDropdown'),
                  value: _masterIndex.clamp(0, _angles.length - 1),
                  items: [
                    for (var i = 0; i < _angles.length; i++)
                      DropdownMenuItem(value: i, child: Text(_angles[i].name)),
                  ],
                  onChanged: _running
                      ? null
                      : (value) {
                          if (value == null) return;
                          setState(() {
                            _masterIndex = value;
                            _segments = const [];
                            _cuts = const [];
                            _speakerToCamera = {};
                            _error = null;
                            _message = null;
                          });
                        },
                ),
            ],
          ),
          if (_angles.isEmpty) Text(l10n.cameraSwitchNoMedia),
          for (var i = 0; i < _angles.length; i++)
            if (i != _masterIndex)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(child: Text(_angles[i].name)),
                    SizedBox(
                      width: 130,
                      child: TextFormField(
                        key: ValueKey('cameraSwitchOffset_${_angles[i].media.id}'),
                        controller: _offsetControllers[_angles[i].media.id],
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: l10n.cameraSwitchOffsetMs,
                        ),
                      ),
                    ),
                    Checkbox(
                      key: ValueKey('cameraSwitchConfirm_${_angles[i].media.id}'),
                      value: _offsetConfirmed[_angles[i].media.id] ?? false,
                      onChanged: (value) => setState(() {
                        _offsetConfirmed[_angles[i].media.id] = value ?? false;
                      }),
                    ),
                    Text(l10n.cameraSwitchOffsetConfirm),
                  ],
                ),
              ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(l10n.cameraSwitchSpeakers),
              const SizedBox(width: 8),
              DropdownButton<int>(
                key: const ValueKey('cameraSwitchSpeakerCount'),
                value: _speakerCount,
                items: [2, 3, 4]
                    .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                    .toList(),
                onChanged: _running
                    ? null
                    : (value) => setState(() => _speakerCount = value ?? 2),
              ),
              const SizedBox(width: 16),
              Text(l10n.cameraSwitchMinShot),
              const SizedBox(width: 8),
              DropdownButton<int>(
                key: const ValueKey('cameraSwitchMinShot'),
                value: _minShotMs,
                items: [500, 1000, 2000]
                    .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                    .toList(),
                onChanged: _running
                    ? null
                    : (value) {
                        final minShot = value ?? 1000;
                        setState(() {
                          _minShotMs = minShot;
                          _cuts = _service.buildCutList(
                            _segments,
                            speakerToCamera: _speakerToCamera,
                            minShotMs: minShot,
                            crossfadeMs: _crossfade ? 300 : 0,
                          );
                        });
                      },
              ),
            ],
          ),
          SwitchListTile(
            key: const ValueKey('cameraSwitchCrossfadeSwitch'),
            title: Text(l10n.cameraSwitchCrossfade),
            value: _crossfade,
            onChanged: _running
                ? null
                : (value) {
                    setState(() {
                      _crossfade = value;
                      _cuts = _service.buildCutList(
                        _segments,
                        speakerToCamera: _speakerToCamera,
                        minShotMs: _minShotMs,
                        crossfadeMs: value ? 300 : 0,
                      );
                    });
                  },
          ),
          if (_segments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                l10n.cameraSwitchTranscriptHint,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const ValueKey('cameraSwitchDetectButton'),
                onPressed: _running ? null : _detect,
                icon: const Icon(Symbols.record_voice_over),
                label: Text(l10n.cameraSwitchDetect),
              ),
              OutlinedButton.icon(
                key: const ValueKey('cameraSwitchExportButton'),
                onPressed: _running ? null : _export,
                icon: const Icon(Symbols.movie),
                label: Text(l10n.cameraSwitchExport),
              ),
              FilledButton.icon(
                key: const ValueKey('cameraSwitchApplyButton'),
                onPressed: _running ? null : _apply,
                icon: const Icon(Symbols.check),
                label: Text(l10n.cameraSwitchApply),
              ),
              TextButton.icon(
                key: const ValueKey('cameraSwitchUndoButton'),
                onPressed: history != null && history.canUndo && !_running ? _undo : null,
                icon: const Icon(Symbols.undo),
                label: Text(l10n.cameraSwitchUndo),
              ),
              TextButton.icon(
                key: const ValueKey('cameraSwitchRedoButton'),
                onPressed: history != null && history.canRedo && !_running ? _redo : null,
                icon: const Icon(Symbols.redo),
                label: Text(l10n.cameraSwitchRedo),
              ),
            ],
          ),
          if (_running) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress),
            Row(
              children: [
                Expanded(child: Text(l10n.cameraSwitchRunning)),
                TextButton(
                  key: const ValueKey('cameraSwitchCancelButton'),
                  onPressed: () => setState(() => _cancelled = true),
                  child: Text(l10n.cameraSwitchCancel),
                ),
              ],
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                key: const ValueKey('cameraSwitchError'),
                style: const TextStyle(color: Colors.red),
              ),
            ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message!, key: const ValueKey('cameraSwitchMessage')),
            ),
          if (_outputPath != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_outputPath!),
            ),
          if (_speakerToCamera.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              l10n.cameraSwitchMapTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final entry in _speakerToCamera.entries)
              Row(
                children: [
                  Text('${l10n.cameraSwitchSpeaker} ${entry.key + 1}'),
                  const SizedBox(width: 8),
                  DropdownButton<int>(
                    key: ValueKey('speakerCamera_${entry.key}'),
                    value: entry.value.clamp(0, _angles.length - 1),
                    items: [
                      for (var i = 0; i < _angles.length; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text('${l10n.cameraSwitchCamera} ${i + 1}: ${_angles[i].name}'),
                        ),
                    ],
                    onChanged: _running
                        ? null
                        : (value) {
                            if (value == null) return;
                            _setSpeakerCamera(entry.key, value);
                          },
                  ),
                ],
              ),
          ],
          const SizedBox(height: 12),
          if (_cuts.isEmpty)
            Text(l10n.cameraSwitchEmpty)
          else
            for (var i = 0; i < _cuts.length; i++)
              Card(
                key: ValueKey('cut_$i'),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('${l10n.cameraSwitchCut} ${i + 1}'),
                      DropdownButton<int>(
                        key: ValueKey('cutCamera_$i'),
                        value: _cuts[i].cameraIndex.clamp(0, _angles.length - 1),
                        items: [
                          for (var c = 0; c < _angles.length; c++)
                            DropdownMenuItem(
                              value: c,
                              child: Text('${l10n.cameraSwitchCamera} ${c + 1}'),
                            ),
                        ],
                        onChanged: _running
                            ? null
                            : (value) {
                                if (value == null) return;
                                _setCutCamera(i, value);
                              },
                      ),
                      SizedBox(
                        width: 150,
                        child: TextFormField(
                          key: ValueKey('cutStart_${i}_${_cuts[i].startMs}'),
                          initialValue: '${_cuts[i].startMs}',
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: l10n.cameraSwitchStartMs,
                          ),
                          onFieldSubmitted: (text) {
                            final value = int.tryParse(text.trim());
                            if (value != null) _editCutStart(i, value);
                          },
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        child: TextFormField(
                          key: ValueKey('cutEnd_${i}_${_cuts[i].endMs}'),
                          initialValue: '${_cuts[i].endMs}',
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: l10n.cameraSwitchEndMs,
                          ),
                          onFieldSubmitted: (text) {
                            final value = int.tryParse(text.trim());
                            if (value != null) _editCutEnd(i, value);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
