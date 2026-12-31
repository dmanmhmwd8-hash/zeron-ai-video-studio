import 'dart:async';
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
import 'package:zeron_ai_video_studio/features/quality/application/quality_service.dart';
import 'package:zeron_ai_video_studio/l10n_quality/quality_localizations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

class _QualityVideo {
  _QualityVideo(this.media, this.path);
  final MediaSource media;
  final String path;
}

class QualityScreen extends StatefulWidget {
  const QualityScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<QualityScreen> createState() => _QualityScreenState();
}

class _QualityScreenState extends State<QualityScreen> {
  final QualityJobController _job = QualityJobController();
  final TextEditingController _lutPath = TextEditingController();
  final TextEditingController _refPath = TextEditingController();
  final TextEditingController _refMs = TextEditingController(text: '0');
  final TextEditingController _musicPath = TextEditingController();
  final TextEditingController _noiseFloor = TextEditingController(text: '-25');
  final TextEditingController _reduction = TextEditingController(text: '12');
  final TextEditingController _voiceGain = TextEditingController(text: '0');
  final TextEditingController _musicGain = TextEditingController(text: '-12');
  final TextEditingController _targetLufs = TextEditingController(text: '-16');

  Project? _project;
  TimelineHistory? _history;
  List<_QualityVideo> _videos = const [];
  int _videoIndex = 0;
  QualityTool _tool = QualityTool.colorGrade;
  bool _loading = true;
  String? _error;
  String? _message;
  String? _detail;
  String _ffmpegBin = 'ffmpeg';

  double _exposure = 0;
  double _contrast = 0;
  double _saturation = 0;
  double _temperature = 0;
  double _tint = 0;
  double _highlights = 0;
  double _shadows = 0;
  double _gamma = 1;
  double _sCurve = 0;
  double _wbRed = 1;
  double _wbGreen = 1;
  double _wbBlue = 1;
  bool _histogram = false;
  int _upscaleFactor = 2;
  double _sharpen = 0.6;
  double _slowFactor = 2;
  SlowMotionMode _slowMode = SlowMotionMode.interpolated;
  double _smoothing = 10;
  double _cropPercent = 4;
  VideoDenoiseFilter _denoiseFilter = VideoDenoiseFilter.hqdn3d;
  double _strength = 4;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_load);
  }

  @override
  void dispose() {
    _job.dispose();
    for (final c in [
      _lutPath,
      _refPath,
      _refMs,
      _musicPath,
      _noiseFloor,
      _reduction,
      _voiceGain,
      _musicGain,
      _targetLufs,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final project = await context.read<ProjectRepository>().load(widget.projectId);
      if (!mounted) return;
      final storage = context.read<StorageManager>();
      final runner = context.read<AppDependencies>().runner;
      if (runner is ProcessFfmpegRunner) _ffmpegBin = runner.ffmpegExecutable;
      final videos = <_QualityVideo>[];
      for (final media in project.mediaSources) {
        if (media.type != MediaType.video) continue;
        final path =
            '${storage.mediaDirectory(project.id).path}/${media.relativePath.split('/').last}';
        videos.add(_QualityVideo(media, path));
      }
      setState(() {
        _project = project;
        _history = TimelineHistory(project);
        _videos = videos;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = QualityLocalizations.of(context).qualityError;
      });
    }
  }

  _QualityVideo? get _current {
    if (_videos.isEmpty) return null;
    if (_videoIndex < 0 || _videoIndex >= _videos.length) return null;
    return _videos[_videoIndex];
  }

  double _num(TextEditingController c, double fallback) =>
      double.tryParse(c.text.trim()) ?? fallback;

  int _ms(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;

  Future<Lut3D?> _loadLut() async {
    final path = _lutPath.text.trim();
    if (path.isEmpty) return null;
    final file = File(path);
    if (!file.existsSync()) return null;
    return Lut3D.parseCube(await file.readAsString());
  }

  ColorGrade get _grade => ColorGrade(
        exposure: _exposure,
        contrast: _contrast,
        saturation: _saturation,
        temperature: _temperature,
        tint: _tint,
        highlights: _highlights,
        shadows: _shadows,
        gamma: _gamma,
        sCurve: _sCurve,
        wbRed: _wbRed,
        wbGreen: _wbGreen,
        wbBlue: _wbBlue,
      );

  Map<String, dynamic> _params() {
    switch (_tool) {
      case QualityTool.colorGrade:
        return {
          ..._grade.toJson(),
          if (_lutPath.text.trim().isNotEmpty) 'lutPath': _lutPath.text.trim(),
        };
      case QualityTool.colorMatch:
        return {
          'referencePath': _refPath.text.trim(),
          'referenceMs': _ms(_refMs),
          'histogram': _histogram,
        };
      case QualityTool.upscale:
        return {'factor': _upscaleFactor, 'sharpen': _sharpen};
      case QualityTool.slowMotion:
        return {'factor': _slowFactor, 'mode': _slowMode.name};
      case QualityTool.stabilize:
        return {'smoothing': _smoothing, 'cropPercent': _cropPercent};
      case QualityTool.denoise:
        return {
          'filter': _denoiseFilter.name,
          'strength': _strength,
          'noiseFloorDb': _num(_noiseFloor, -25),
          'reductionDb': _num(_reduction, 12),
        };
      case QualityTool.voiceBalance:
        return {
          'musicPath': _musicPath.text.trim(),
          'voiceGainDb': _num(_voiceGain, 0),
          'musicGainDb': _num(_musicGain, -12),
          'targetLufs': _num(_targetLufs, -16),
        };
    }
  }

  Future<void> _preview() async {
    final l10n = QualityLocalizations.of(context);
    final video = _current;
    if (video == null || !File(video.path).existsSync()) {
      setState(() => _error = l10n.qualityNoMedia);
      return;
    }
    setState(() {
      _error = null;
      _message = null;
      _detail = null;
    });
    try {
      final probe = await probeQualityMedia(video.path, _ffmpegBin);
      final frame = await decodeQualityFrame(video.path, _ffmpegBin, 0, probe.width, probe.height);
      final before = computeColorStats(frame, probe.width, probe.height);
      var after = before;
      if (_tool == QualityTool.colorGrade) {
        final lut = await _loadLut();
        applyColorGrade(frame, probe.width, probe.height, ColorGrade(
          exposure: _exposure,
          contrast: _contrast,
          saturation: _saturation,
          temperature: _temperature,
          tint: _tint,
          highlights: _highlights,
          shadows: _shadows,
          gamma: _gamma,
          sCurve: _sCurve,
          wbRed: _wbRed,
          wbGreen: _wbGreen,
          wbBlue: _wbBlue,
          lut: lut,
        ));
        after = computeColorStats(frame, probe.width, probe.height);
      } else if (_tool == QualityTool.colorMatch && File(_refPath.text.trim()).existsSync()) {
        final model = await computeColorMatch(
          sourcePath: video.path,
          referencePath: _refPath.text.trim(),
          ffmpegPath: _ffmpegBin,
          referenceMs: _ms(_refMs),
          histogram: _histogram,
        );
        model.apply(frame, probe.width, probe.height);
        after = computeColorStats(frame, probe.width, probe.height);
      }
      if (!mounted) return;
      String fmt(ColorStats s) =>
          'R ${s.meanR.toStringAsFixed(1)} G ${s.meanG.toStringAsFixed(1)} B ${s.meanB.toStringAsFixed(1)}';
      setState(() {
        _detail =
            '${l10n.qualityBefore}: ${fmt(before)} | ${l10n.qualityAfter}: ${fmt(after)}';
      });
    } catch (_) {
      if (mounted) setState(() => _error = l10n.qualityError);
    }
  }

  Future<bool> _doExport(String outPath, String inputPath) async {
    switch (_tool) {
      case QualityTool.colorGrade:
        final lut = await _loadLut();
        return exportColorGraded(
          inputPath: inputPath,
          outputPath: outPath,
          ffmpegPath: _ffmpegBin,
          grade: ColorGrade(
            exposure: _exposure,
            contrast: _contrast,
            saturation: _saturation,
            temperature: _temperature,
            tint: _tint,
            highlights: _highlights,
            shadows: _shadows,
            gamma: _gamma,
            sCurve: _sCurve,
            wbRed: _wbRed,
            wbGreen: _wbGreen,
            wbBlue: _wbBlue,
            lut: lut,
          ),
          onProgress: _job.setProgress,
          isCancelled: () => _job.isCancelled,
        );
      case QualityTool.colorMatch:
        final ref = _refPath.text.trim();
        if (ref.isEmpty || !File(ref).existsSync()) {
          setState(() => _error = QualityLocalizations.of(context).qualityError);
          return false;
        }
        final model = await computeColorMatch(
          sourcePath: inputPath,
          referencePath: ref,
          ffmpegPath: _ffmpegBin,
          referenceMs: _ms(_refMs),
          histogram: _histogram,
        );
        return exportColorMatched(
          inputPath: inputPath,
          outputPath: outPath,
          ffmpegPath: _ffmpegBin,
          model: model,
          onProgress: _job.setProgress,
          isCancelled: () => _job.isCancelled,
        );
      case QualityTool.upscale:
        final manager = RealEsrganManager(
          installDirectory: '${Directory.systemTemp.path}/zeron_realesrgan',
        );
        try {
          final result = await manager.upscale(
            inputPath: inputPath,
            outputPath: outPath,
            ffmpegPath: _ffmpegBin,
            factor: _upscaleFactor,
            onProgress: _job.setProgress,
            isCancelled: () => _job.isCancelled,
          );
          if (mounted) {
            setState(() => _detail = '${result.engine} ${result.width}x${result.height} ${result.note}'.trim());
          }
          return result.ok;
        } on QualityModelMissingException {
          if (mounted) setState(() => _detail = QualityLocalizations.of(context).qualityMissingModel);
          return exportUpscaleLanczos(
            inputPath: inputPath,
            outputPath: outPath,
            ffmpegPath: _ffmpegBin,
            factor: _upscaleFactor,
            sharpen: _sharpen,
            onProgress: _job.setProgress,
            isCancelled: () => _job.isCancelled,
          );
        }
      case QualityTool.slowMotion:
        return exportSlowMotion(
          inputPath: inputPath,
          outputPath: outPath,
          ffmpegPath: _ffmpegBin,
          factor: _slowFactor,
          mode: _slowMode,
          onProgress: _job.setProgress,
          isCancelled: () => _job.isCancelled,
        );
      case QualityTool.stabilize:
        return exportStabilized(
          inputPath: inputPath,
          outputPath: outPath,
          ffmpegPath: _ffmpegBin,
          smoothing: _smoothing,
          cropFraction: _cropPercent / 100,
          onProgress: _job.setProgress,
          isCancelled: () => _job.isCancelled,
        );
      case QualityTool.denoise:
        return exportVideoDenoise(
          inputPath: inputPath,
          outputPath: outPath,
          ffmpegPath: _ffmpegBin,
          filter: _denoiseFilter,
          strength: _strength,
          onProgress: _job.setProgress,
          isCancelled: () => _job.isCancelled,
        );
      case QualityTool.voiceBalance:
        final music = _musicPath.text.trim();
        final ok = await exportBalance(
          voicePath: inputPath,
          musicPath: music.isEmpty ? null : music,
          outputPath: outPath,
          ffmpegPath: _ffmpegBin,
          voiceGainDb: _num(_voiceGain, 0),
          musicGainDb: _num(_musicGain, -12),
          targetLufs: _num(_targetLufs, -16),
          onProgress: _job.setProgress,
          isCancelled: () => _job.isCancelled,
        );
        if (ok) {
          try {
            final lufs = await measureLufs(outPath, _ffmpegBin);
            if (mounted) setState(() => _detail = 'LUFS ${lufs.toStringAsFixed(1)}');
          } catch (_) {}
        }
        return ok;
    }
  }

  Future<void> _export() async {
    final l10n = QualityLocalizations.of(context);
    final video = _current;
    final project = _project;
    if (video == null || !File(video.path).existsSync() || project == null) {
      setState(() => _error = l10n.qualityNoMedia);
      return;
    }
    final outDir = context.read<StorageManager>().exportsDirectory;
    final outPath = '${outDir.path}/quality_${project.id}_${_tool.name}.mp4';
    setState(() {
      _error = null;
      _message = null;
      _detail = null;
    });
    var ok = false;
    await _job.run(() async {
      _job.setProgress(0);
      ok = await _doExport(outPath, video.path);
    });
    if (!mounted) return;
    if (_job.isCancelled) return;
    setState(() {
      if (ok) {
        _message = '${l10n.qualityExported} $outPath';
      } else {
        _error = l10n.qualityError;
      }
    });
  }

  Future<void> _apply() async {
    final l10n = QualityLocalizations.of(context);
    final history = _history;
    final repository = context.read<ProjectRepository>();
    if (history == null) return;
    try {
      history.execute(ApplyQualityCommand(tool: _tool, params: _params()));
      final saved = await repository.save(history.project);
      history.reset(saved);
      if (!mounted) return;
      setState(() {
        _project = saved;
        _error = null;
        _message = l10n.qualityApplied;
      });
    } catch (_) {
      if (mounted) setState(() => _error = l10n.qualityError);
    }
  }

  Future<void> _historyStep({required bool undo}) async {
    final history = _history;
    final repository = context.read<ProjectRepository>();
    if (history == null) return;
    if (undo ? !history.canUndo : !history.canRedo) return;
    if (undo) {
      history.undo();
    } else {
      history.redo();
    }
    final saved = await repository.save(history.project);
    history.reset(saved);
    if (mounted) {
      setState(() {
        _project = saved;
        _error = null;
        _message = null;
      });
    }
  }

  String _toolLabel(QualityLocalizations l10n, QualityTool t) {
    switch (t) {
      case QualityTool.colorGrade:
        return l10n.qualityToolColorGrade;
      case QualityTool.colorMatch:
        return l10n.qualityToolColorMatch;
      case QualityTool.upscale:
        return l10n.qualityToolUpscale;
      case QualityTool.slowMotion:
        return l10n.qualityToolSlowMotion;
      case QualityTool.stabilize:
        return l10n.qualityToolStabilize;
      case QualityTool.denoise:
        return l10n.qualityToolDenoise;
      case QualityTool.voiceBalance:
        return l10n.qualityToolVoiceBalance;
    }
  }

  Widget _slider(String label, double value, double min, double max, ValueChanged<double> onChanged, Key key, {int divisions = 40}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(width: 190, child: Text(label)),
          Expanded(
            child: Slider(
              key: key,
              value: value.clamp(min, max).toDouble(),
              min: min,
              max: max,
              divisions: divisions,
              label: value.toStringAsFixed(2),
              onChanged: _job.isRunning ? null : onChanged,
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(value.toStringAsFixed(2), textAlign: TextAlign.end),
          ),
        ],
      ),
    );
  }

  Widget _textField(String label, TextEditingController c, Key key) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: TextField(
        key: key,
        controller: c,
        decoration: InputDecoration(labelText: label, isDense: true),
        onChanged: (_) => setState(() {}),
      ),
    );
  }

  List<Widget> _toolControls(QualityLocalizations l10n) {
    switch (_tool) {
      case QualityTool.colorGrade:
        return [
          _slider(l10n.qualityExposure, _exposure, -2, 2, (v) => setState(() => _exposure = v), const ValueKey('qualityExposure'), divisions: 40),
          _slider(l10n.qualityContrast, _contrast, -1, 1, (v) => setState(() => _contrast = v), const ValueKey('qualityContrast')),
          _slider(l10n.qualitySaturation, _saturation, -1, 1, (v) => setState(() => _saturation = v), const ValueKey('qualitySaturation')),
          _slider(l10n.qualityTemperature, _temperature, -1, 1, (v) => setState(() => _temperature = v), const ValueKey('qualityTemperature')),
          _slider(l10n.qualityTint, _tint, -1, 1, (v) => setState(() => _tint = v), const ValueKey('qualityTint')),
          _slider(l10n.qualityHighlights, _highlights, -1, 1, (v) => setState(() => _highlights = v), const ValueKey('qualityHighlights')),
          _slider(l10n.qualityShadows, _shadows, -1, 1, (v) => setState(() => _shadows = v), const ValueKey('qualityShadows')),
          _slider(l10n.qualityGamma, _gamma, 0.5, 2, (v) => setState(() => _gamma = v), const ValueKey('qualityGamma')),
          _slider(l10n.qualitySCurve, _sCurve, 0, 1, (v) => setState(() => _sCurve = v), const ValueKey('qualitySCurve')),
          _slider(l10n.qualityWbRed, _wbRed, 0.5, 1.5, (v) => setState(() => _wbRed = v), const ValueKey('qualityWbRed')),
          _slider(l10n.qualityWbGreen, _wbGreen, 0.5, 1.5, (v) => setState(() => _wbGreen = v), const ValueKey('qualityWbGreen')),
          _slider(l10n.qualityWbBlue, _wbBlue, 0.5, 1.5, (v) => setState(() => _wbBlue = v), const ValueKey('qualityWbBlue')),
          _textField(l10n.qualityLutPath, _lutPath, const ValueKey('qualityLutPath')),
        ];
      case QualityTool.colorMatch:
        return [
          _textField(l10n.qualityReferencePath, _refPath, const ValueKey('qualityReferencePath')),
          _textField(l10n.qualityReferenceMs, _refMs, const ValueKey('qualityReferenceMs')),
          SwitchListTile(
            key: const ValueKey('qualityHistogram'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.qualityHistogram),
            value: _histogram,
            onChanged: _job.isRunning ? null : (v) => setState(() => _histogram = v),
          ),
        ];
      case QualityTool.upscale:
        return [
          Row(
            children: [
              Text(l10n.qualityUpscaleFactor),
              const SizedBox(width: 12),
              DropdownButton<int>(
                key: const ValueKey('qualityUpscaleFactor'),
                value: _upscaleFactor,
                items: const [
                  DropdownMenuItem(value: 2, child: Text('2x')),
                  DropdownMenuItem(value: 3, child: Text('3x')),
                  DropdownMenuItem(value: 4, child: Text('4x')),
                ],
                onChanged: _job.isRunning ? null : (v) => setState(() => _upscaleFactor = v ?? 2),
              ),
            ],
          ),
          _slider(l10n.qualitySharpen, _sharpen, 0, 2, (v) => setState(() => _sharpen = v), const ValueKey('qualitySharpen')),
        ];
      case QualityTool.slowMotion:
        return [
          _slider(l10n.qualitySlowFactor, _slowFactor, 1.25, 4, (v) => setState(() => _slowFactor = (v * 4).round() / 4), const ValueKey('qualitySlowFactor'), divisions: 11),
          Row(
            children: [
              Text(l10n.qualityToolSlowMotion),
              const SizedBox(width: 12),
              DropdownButton<SlowMotionMode>(
                key: const ValueKey('qualitySlowMode'),
                value: _slowMode,
                items: [
                  DropdownMenuItem(value: SlowMotionMode.interpolated, child: Text(l10n.qualitySlowInterpolated)),
                  DropdownMenuItem(value: SlowMotionMode.duplicate, child: Text(l10n.qualitySlowDuplicate)),
                ],
                onChanged: _job.isRunning ? null : (v) => setState(() => _slowMode = v ?? _slowMode),
              ),
            ],
          ),
        ];
      case QualityTool.stabilize:
        return [
          _slider(l10n.qualitySmoothing, _smoothing, 1, 30, (v) => setState(() => _smoothing = v), const ValueKey('qualitySmoothing'), divisions: 29),
          _slider(l10n.qualityCropPercent, _cropPercent, 0, 12, (v) => setState(() => _cropPercent = v), const ValueKey('qualityCropPercent'), divisions: 24),
        ];
      case QualityTool.denoise:
        return [
          Row(
            children: [
              Text(l10n.qualityDenoiseFilter),
              const SizedBox(width: 12),
              DropdownButton<VideoDenoiseFilter>(
                key: const ValueKey('qualityDenoiseFilter'),
                value: _denoiseFilter,
                items: const [
                  DropdownMenuItem(value: VideoDenoiseFilter.hqdn3d, child: Text('hqdn3d')),
                  DropdownMenuItem(value: VideoDenoiseFilter.nlmeans, child: Text('nlmeans')),
                ],
                onChanged: _job.isRunning ? null : (v) => setState(() => _denoiseFilter = v ?? _denoiseFilter),
              ),
            ],
          ),
          _slider(l10n.qualityStrength, _strength, 1, 10, (v) => setState(() => _strength = v), const ValueKey('qualityStrength'), divisions: 18),
          _textField(l10n.qualityNoiseFloor, _noiseFloor, const ValueKey('qualityNoiseFloor')),
          _textField(l10n.qualityReduction, _reduction, const ValueKey('qualityReduction')),
        ];
      case QualityTool.voiceBalance:
        return [
          _textField(l10n.qualityMusicPath, _musicPath, const ValueKey('qualityMusicPath')),
          _textField(l10n.qualityVoiceGain, _voiceGain, const ValueKey('qualityVoiceGain')),
          _textField(l10n.qualityMusicGain, _musicGain, const ValueKey('qualityMusicGain')),
          _textField(l10n.qualityTargetLufs, _targetLufs, const ValueKey('qualityTargetLufs')),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = QualityLocalizations.of(context);
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.qualityTitle)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final running = _job.isRunning;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.qualityTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.qualityEngineNote),
          const SizedBox(height: 6),
          Text(l10n.qualityModelNote, key: const ValueKey('qualityModelNote')),
          const SizedBox(height: 12),
          Row(
            children: [
              if (_videos.isNotEmpty)
                DropdownButton<int>(
                  key: const ValueKey('qualityVideoDropdown'),
                  value: _videoIndex.clamp(0, _videos.length - 1),
                  items: [
                    for (var i = 0; i < _videos.length; i++)
                      DropdownMenuItem(value: i, child: Text(_videos[i].media.name)),
                  ],
                  onChanged: running ? null : (value) => setState(() => _videoIndex = value ?? 0),
                ),
              const SizedBox(width: 16),
              Text(l10n.qualityTool),
              const SizedBox(width: 8),
              DropdownButton<QualityTool>(
                key: const ValueKey('qualityToolDropdown'),
                value: _tool,
                items: [
                  for (final t in QualityTool.values)
                    DropdownMenuItem(value: t, child: Text(_toolLabel(l10n, t))),
                ],
                onChanged: running
                    ? null
                    : (value) => setState(() {
                          _tool = value ?? _tool;
                          _detail = null;
                          _error = null;
                          _message = null;
                        }),
              ),
            ],
          ),
          if (_videos.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(l10n.qualityNoMedia, key: const ValueKey('qualityNoMedia')),
            ),
          const SizedBox(height: 8),
          ..._toolControls(l10n),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('qualityPreviewButton'),
                onPressed: running ? null : _preview,
                icon: const Icon(Symbols.visibility_rounded),
                label: Text(l10n.qualityPreview),
              ),
              ElevatedButton.icon(
                key: const ValueKey('qualityExportButton'),
                onPressed: running ? null : _export,
                icon: const Icon(Symbols.file_download_rounded),
                label: Text(l10n.qualityExport),
              ),
              OutlinedButton.icon(
                key: const ValueKey('qualityApplyButton'),
                onPressed: running ? null : _apply,
                icon: const Icon(Symbols.save_rounded),
                label: Text(l10n.qualityApply),
              ),
              if (running)
                TextButton(
                  key: const ValueKey('qualityCancelButton'),
                  onPressed: _job.cancel,
                  child: Text(l10n.qualityCancel),
                ),
              TextButton.icon(
                key: const ValueKey('qualityUndoButton'),
                onPressed: running ? null : () => _historyStep(undo: true),
                icon: const Icon(Symbols.undo_rounded),
                label: Text(l10n.qualityUndo),
              ),
              TextButton.icon(
                key: const ValueKey('qualityRedoButton'),
                onPressed: running ? null : () => _historyStep(undo: false),
                icon: const Icon(Symbols.redo_rounded),
                label: Text(l10n.qualityRedo),
              ),
            ],
          ),
          if (running) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(key: const ValueKey('qualityProgress'), value: _job.progress),
            Text(l10n.qualityRunning),
          ],
          if (_detail != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_detail!, key: const ValueKey('qualityDetail')),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, key: const ValueKey('qualityError')),
            ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message!, key: const ValueKey('qualityMessage')),
            ),
        ],
      ),
    );
  }
}
