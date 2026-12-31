import 'dart:async';
import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/masks/application/mask_service.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/l10n_masks/mask_localizations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

class _MaskVideo {
  _MaskVideo({required this.media, required this.path});
  final MediaSource media;
  final String path;
}

class MasksScreen extends StatefulWidget {
  const MasksScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<MasksScreen> createState() => _MasksScreenState();
}

class _MasksScreenState extends State<MasksScreen> {
  final MaskJobController _job = MaskJobController();
  final MaskKeyframeEditor _editor = MaskKeyframeEditor();
  final TextEditingController _x = TextEditingController(text: '30');
  final TextEditingController _y = TextEditingController(text: '30');
  final TextEditingController _w = TextEditingController(text: '40');
  final TextEditingController _h = TextEditingController(text: '40');
  final TextEditingController _start = TextEditingController(text: '0');
  final TextEditingController _end = TextEditingController(text: '1000');
  final TextEditingController _ref = TextEditingController(text: '1000');

  Project? _project;
  TimelineHistory? _history;
  List<_MaskVideo> _videos = const [];
  int _videoIndex = 0;
  MaskMode _mode = MaskMode.magicMask;
  bool _loading = true;
  String? _error;
  String? _message;
  int? _facesFound;
  int _trackedFrames = 0;

  String _ffmpegBin = 'ffmpeg';

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_load);
  }

  @override
  void dispose() {
    _job.dispose();
    _x.dispose();
    _y.dispose();
    _w.dispose();
    _h.dispose();
    _start.dispose();
    _end.dispose();
    _ref.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final project = await context.read<ProjectRepository>().load(widget.projectId);
      if (!mounted) return;
      final storage = context.read<StorageManager>();
      final runner = context.read<AppDependencies>().runner;
      if (runner is ProcessFfmpegRunner) _ffmpegBin = runner.ffmpegExecutable;
      final videos = <_MaskVideo>[];
      for (final media in project.mediaSources) {
        if (media.type != MediaType.video) continue;
        final path =
            '${storage.mediaDirectory(project.id).path}/${media.relativePath.split('/').last}';
        videos.add(_MaskVideo(media: media, path: path));
      }
      setState(() {
        _project = project;
        _history = TimelineHistory(project);
        _videos = videos;
        _loading = false;
        _message = null;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = MaskLocalizations.of(context).masksError;
      });
    }
  }

  double _num(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  int _ms(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;

  MaskRect _rect() => MaskRect(
        _num(_x) / 100,
        _num(_y) / 100,
        _num(_w) / 100,
        _num(_h) / 100,
      ).clampUnit();

  _MaskVideo? get _current {
    if (_videos.isEmpty) return null;
    if (_videoIndex < 0 || _videoIndex >= _videos.length) return null;
    return _videos[_videoIndex];
  }

  Future<void> _track() async {
    final l10n = MaskLocalizations.of(context);
    final video = _current;
    if (video == null || !File(video.path).existsSync()) {
      setState(() => _error = l10n.masksNoMedia);
      return;
    }
    final rect = _rect();
    if (rect.isEmpty) {
      setState(() => _error = l10n.masksError);
      return;
    }
    setState(() {
      _error = null;
      _message = null;
      _facesFound = null;
    });
    await _job.run(() async {
      _job.setProgress(0, message: 'track');
      final kfs = await trackMask(
        videoPath: video.path,
        ffmpegPath: _ffmpegBin,
        seed: rect,
        seedTimeMs: _ms(_start),
        onProgress: (v) => _job.setProgress(v),
        isCancelled: () => _job.isCancelled,
      );
      if (_job.isCancelled || kfs.isEmpty) return;
      if (!mounted) return;
      setState(() {
        _editor.reset(MaskTrack(kfs));
        _trackedFrames = kfs.length;
      });
    });
    if (mounted) setState(() {});
  }

  Future<void> _detectFaces() async {
    final l10n = MaskLocalizations.of(context);
    final video = _current;
    if (video == null || !File(video.path).existsSync()) {
      setState(() => _error = l10n.masksNoMedia);
      return;
    }
    setState(() {
      _error = null;
      _message = null;
      _facesFound = null;
    });
    await _job.run(() async {
      _job.setProgress(0.2, message: 'faces');
      final faces = await detectFacesAt(video.path, _ffmpegBin, _ms(_start));
      if (_job.isCancelled || !mounted) return;
      setState(() => _facesFound = faces.length);
      if (faces.isNotEmpty) {
        final f = faces.first;
        _x.text = (f.x * 100).toStringAsFixed(0);
        _y.text = (f.y * 100).toStringAsFixed(0);
        _w.text = (f.w * 100).toStringAsFixed(0);
        _h.text = (f.h * 100).toStringAsFixed(0);
      }
      _job.setProgress(1);
    });
    if (mounted) setState(() {});
  }

  Future<void> _apply() async {
    final l10n = MaskLocalizations.of(context);
    final history = _history;
    final repository = context.read<ProjectRepository>();
    if (history == null) return;
    if (_editor.track.isEmpty) {
      setState(() => _error = l10n.masksError);
      return;
    }
    try {
      history.execute(ApplyMaskCommand(mode: _mode, track: _editor.track));
      final saved = await repository.save(history.project);
      history.reset(saved);
      if (!mounted) return;
      setState(() {
        _project = saved;
        _error = null;
        _message = l10n.masksApplied;
      });
    } catch (_) {
      if (mounted) setState(() => _error = l10n.masksError);
    }
  }

  Future<void> _undo() async {
    final history = _history;
    final repository = context.read<ProjectRepository>();
    if (history == null) return;
    if (history.canUndo) {
      history.undo();
      final saved = await repository.save(history.project);
      history.reset(saved);
      if (mounted) {
        setState(() {
          _project = saved;
          _error = null;
          _message = null;
        });
      }
      return;
    }
    if (_editor.undo() && mounted) {
      setState(() {
        _error = null;
        _message = null;
      });
    }
  }

  Future<void> _redo() async {
    final history = _history;
    final repository = context.read<ProjectRepository>();
    if (history == null) return;
    if (history.canRedo) {
      history.redo();
      final saved = await repository.save(history.project);
      history.reset(saved);
      if (mounted) {
        setState(() {
          _project = saved;
          _error = null;
          _message = null;
        });
      }
      return;
    }
    if (_editor.redo() && mounted) {
      setState(() {
        _error = null;
        _message = null;
      });
    }
  }

  Future<void> _export() async {
    final l10n = MaskLocalizations.of(context);
    final video = _current;
    final project = _project;
    if (video == null || !File(video.path).existsSync() || project == null) {
      setState(() => _error = l10n.masksNoMedia);
      return;
    }
    if (_mode == MaskMode.magicMask && _editor.track.isEmpty) {
      setState(() => _error = l10n.masksError);
      return;
    }
    final storage = context.read<StorageManager>();
    final outDir = storage.exportsDirectory;
    final outPath = '${outDir.path}/mask_${project.id}_${_mode.name}.mp4';
    setState(() {
      _error = null;
      _message = null;
    });
    var ok = false;
    await _job.run(() async {
      _job.setProgress(0, message: 'export');
      ok = await exportMasked(
        inputPath: video.path,
        outputPath: outPath,
        ffmpegPath: _ffmpegBin,
        options: MaskExportOptions(
          mode: _mode,
          track: _editor.track.isEmpty ? null : _editor.track,
          startMs: _mode == MaskMode.backgroundRemoval || _mode == MaskMode.faceBlur
              ? 0
              : _ms(_start),
          endMs: _mode == MaskMode.backgroundRemoval || _mode == MaskMode.faceBlur
              ? 0x7fffffff
              : _ms(_end),
          referenceMs: _ms(_ref),
        ),
        onProgress: (v) => _job.setProgress(v),
        isCancelled: () => _job.isCancelled,
      );
    });
    if (!mounted) return;
    if (_job.isCancelled) {
      setState(() => _message = null);
      return;
    }
    setState(() {
      if (ok) {
        _message = '${l10n.masksExported} $outPath';
      } else {
        _error = l10n.masksError;
      }
    });
  }

  String _modeLabel(MaskLocalizations l10n, MaskMode m) {
    switch (m) {
      case MaskMode.erase:
        return l10n.masksModeErase;
      case MaskMode.backgroundRemoval:
        return l10n.masksModeBackground;
      case MaskMode.faceBlur:
        return l10n.masksModeFaceBlur;
      case MaskMode.magicMask:
        return l10n.masksModeMagicMask;
    }
  }

  Widget _rectField(String label, TextEditingController c, Key key) {
    return SizedBox(
      width: 110,
      child: TextFormField(
        key: key,
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = MaskLocalizations.of(context);
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.masksTitle)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final running = _job.isRunning;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.masksTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.masksClassicalNote),
          const SizedBox(height: 8),
          Text(l10n.masksMissingModel, key: const ValueKey('masksClassicalBadge')),
          const SizedBox(height: 12),
          Row(
            children: [
              if (_videos.isNotEmpty)
                DropdownButton<int>(
                  key: const ValueKey('masksVideoDropdown'),
                  value: _videoIndex.clamp(0, _videos.length - 1),
                  items: [
                    for (var i = 0; i < _videos.length; i++)
                      DropdownMenuItem(value: i, child: Text(_videos[i].media.name)),
                  ],
                  onChanged: running
                      ? null
                      : (value) => setState(() => _videoIndex = value ?? 0),
                ),
              const SizedBox(width: 16),
              Text(l10n.masksMode),
              const SizedBox(width: 8),
              DropdownButton<MaskMode>(
                key: const ValueKey('masksModeDropdown'),
                value: _mode,
                items: [
                  for (final m in MaskMode.values)
                    DropdownMenuItem(value: m, child: Text(_modeLabel(l10n, m))),
                ],
                onChanged: running ? null : (value) => setState(() => _mode = value ?? _mode),
              ),
            ],
          ),
          if (_videos.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(l10n.masksNoMedia, key: const ValueKey('masksNoMedia')),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _rectField(l10n.masksRectX, _x, const ValueKey('masksRectX')),
              _rectField(l10n.masksRectY, _y, const ValueKey('masksRectY')),
              _rectField(l10n.masksRectW, _w, const ValueKey('masksRectW')),
              _rectField(l10n.masksRectH, _h, const ValueKey('masksRectH')),
              _rectField(l10n.masksStartMs, _start, const ValueKey('masksStartMs')),
              _rectField(l10n.masksEndMs, _end, const ValueKey('masksEndMs')),
              _rectField(l10n.masksReferenceMs, _ref, const ValueKey('masksReferenceMs')),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                key: const ValueKey('masksTrackButton'),
                onPressed: running ? null : _track,
                icon: const Icon(Symbols.track_changes_rounded),
                label: Text(l10n.masksTrack),
              ),
              OutlinedButton.icon(
                key: const ValueKey('masksDetectFacesButton'),
                onPressed: running ? null : _detectFaces,
                icon: const Icon(Symbols.face_rounded),
                label: Text(l10n.masksDetectFaces),
              ),
              OutlinedButton.icon(
                key: const ValueKey('masksApplyButton'),
                onPressed: running ? null : _apply,
                icon: const Icon(Symbols.save_rounded),
                label: Text(l10n.masksApply),
              ),
              ElevatedButton.icon(
                key: const ValueKey('masksExportButton'),
                onPressed: running ? null : _export,
                icon: const Icon(Symbols.file_download_rounded),
                label: Text(l10n.masksExport),
              ),
              if (running)
                TextButton(
                  key: const ValueKey('masksCancelButton'),
                  onPressed: _job.cancel,
                  child: Text(l10n.masksCancel),
                ),
              TextButton.icon(
                key: const ValueKey('masksUndoButton'),
                onPressed: running ? null : _undo,
                icon: const Icon(Symbols.undo_rounded),
                label: Text(l10n.masksUndo),
              ),
              TextButton.icon(
                key: const ValueKey('masksRedoButton'),
                onPressed: running ? null : _redo,
                icon: const Icon(Symbols.redo_rounded),
                label: Text(l10n.masksRedo),
              ),
            ],
          ),
          if (running) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(key: const ValueKey('masksProgress'), value: _job.progress),
            Text(l10n.masksRunning),
          ],
          if (_facesFound != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l10n.masksFacesFound(_facesFound!),
                key: const ValueKey('masksFacesFound'),
              ),
            ),
          if (_trackedFrames > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                l10n.masksTrackedFrames(_trackedFrames),
                key: const ValueKey('masksTrackedFrames'),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, key: const ValueKey('masksError')),
            ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message!, key: const ValueKey('masksMessage')),
            ),
          const SizedBox(height: 16),
          Text(l10n.masksKeyframes),
          if (_editor.track.isEmpty)
            const SizedBox(height: 4)
          else
            for (final k in _editor.track.keyframes)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Text('${k.timeMs} ms'),
                    const SizedBox(width: 12),
                    Expanded(child: Text(k.rect.toString())),
                    IconButton(
                      key: ValueKey('maskKeyframeRemove_${k.timeMs}'),
                      onPressed: running
                          ? null
                          : () => setState(() => _editor.removeKeyframe(k.timeMs)),
                      icon: const Icon(Symbols.delete_rounded),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
