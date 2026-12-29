import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/audio/application/audio_measure_service.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_autosaver.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/ass_writer.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_commands.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_transcription_service.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/translation_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_model_downloader.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

/// State behind the subtitle screen: cue editing, style, import/export,
/// transcription and translation. One controller per project, created on
/// screen entry and disposed on leave.
class SubtitleController extends ChangeNotifier {
  SubtitleController({
    required this.projectId,
    required this.repository,
    required this.storage,
    FfmpegRunner? runner,
    IdGenerator? ids,
    this.autosaveDebounce = const Duration(milliseconds: 700),
  }) : _runner = runner ?? ProcessFfmpegRunner(),
       _ids = ids ?? IdGenerator() {
    _speech = WhisperCppEngine();
    _transcription = SubtitleTranscriptionService(
      runner: _runner,
      scratchDirectory: storage.scratchDirectory,
      speech: _speech,
      subtitles: SubtitleEngine(),
      ids: _ids,
    );
    _translation = const TranslationEngine();
  }

  final String projectId;
  final ProjectRepository repository;
  final StorageManager storage;
  final FfmpegRunner _runner;
  final IdGenerator _ids;
  final Duration autosaveDebounce;

  SpeechToTextEngine _speech = WhisperCppEngine();
  late final SubtitleTranscriptionService _transcription;
  final TranslationEngine _translation = const TranslationEngine();
  TimelineHistory? _history;
  ProjectAutosaver? _autosaver;
  bool _loading = true;
  bool _loadFailed = false;
  bool _disposed = false;
  String? _actionError;
  String? _actionMessage;

  String? _selectedCueId;
  String _styleId = kDefaultSubtitleStyleId;
  bool _burnIn = true;
  bool _exporting = false;
  String? _exportPath;
  String? _exportError;
  bool _transcribing = false;
  double _transcriptionProgress = 0;
  String? _transcriptionError;
  String? _transcriptionMessage;
  bool _translating = false;
  String? _translationError;

  bool get isLoading => _loading;
  bool get loadFailed => _loadFailed;
  Project? get project => _history?.project;
  bool get hasProject => project != null;
  bool get canUndo => _history?.canUndo ?? false;
  bool get canRedo => _history?.canRedo ?? false;
  String? get actionError => _actionError;
  String? get actionMessage => _actionMessage;
  String? get selectedCueId => _selectedCueId;
  String get styleId => _styleId;
  bool get burnIn => _burnIn;
  bool get exporting => _exporting;
  String? get exportPath => _exportPath;
  String? get exportError => _exportError;
  bool get transcribing => _transcribing;
  double get transcriptionProgress => _transcriptionProgress;
  String? get transcriptionError => _transcriptionError;
  String? get transcriptionMessage => _transcriptionMessage;
  bool get translating => _translating;
  String? get translationError => _translationError;

  List<SubtitleCue> get cues => project == null ? const [] : readSubtitleCues(project!);

  SubtitleCue? get selectedCue {
    final current = project;
    final id = _selectedCueId;
    if (current == null || id == null) return null;
    return cues.where((c) => c.id == id).firstOrNull;
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _autosaver?.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final loaded = await repository.load(projectId);
      _history = TimelineHistory(loaded);
      _autosaver = ProjectAutosaver(
        repository: repository,
        debounce: autosaveDebounce,
        onError: (Object error) => _setError('Could not save the project: $error'),
      );
      _styleId = loaded.extensions.subtitleStyles.keys.firstOrNull ?? kDefaultSubtitleStyleId;
      _burnIn = subtitleBurnInEnabled(loaded);
      _loading = false;
      _loadFailed = false;
      _safeNotify();
    } catch (error) {
      _loading = false;
      _loadFailed = true;
      _setError('$error');
    }
  }

  void _setError(String? message) {
    _actionError = message;
    _safeNotify();
  }

  TimelineHistory _requireHistory() {
    final history = _history;
    if (history == null) {
      throw const EngineException('not_loaded', 'The project is not loaded.');
    }
    return history;
  }

  bool execute(TimelineCommand command, {String? message}) {
    try {
      final next = _requireHistory().execute(command);
      _autosaver?.schedule(next);
      _actionError = null;
      _actionMessage = message;
      _safeNotify();
      return true;
    } on EngineException catch (error) {
      _setError(error.message);
      return false;
    }
  }

  void undo() {
    if (!canUndo) return;
    final next = _requireHistory().undo();
    _autosaver?.schedule(next);
    _actionError = null;
    _actionMessage = null;
    _safeNotify();
  }

  void redo() {
    if (!canRedo) return;
    final next = _requireHistory().redo();
    _autosaver?.schedule(next);
    _actionError = null;
    _actionMessage = null;
    _safeNotify();
  }

  Future<void> flushEdits() async {
    try {
      await _autosaver?.flush();
    } catch (_) {
      // Best effort on leave; the next screen load reports real errors.
    }
  }

  Future<void> flushAndDispose() async {
    await flushEdits();
    dispose();
  }

  void selectCue(String? id) {
    _selectedCueId = id;
    _safeNotify();
  }

  void setStyleId(String id) {
    _styleId = id;
    _safeNotify();
  }

  void setBurnIn(bool enabled) {
    _burnIn = enabled;
    execute(SetSubtitleBurnInCommand(enabled: enabled));
  }

  void addCue(SubtitleCue cue) {
    execute(AddSubtitleCueCommand(cue: cue));
  }

  void updateCue({
    required String cueId,
    String? text,
    int? startMs,
    int? endMs,
    String? styleId,
    List<SubtitleWord>? words,
    bool snapToWords = true,
  }) {
    execute(
      UpdateSubtitleCueCommand(
        cueId: cueId,
        text: text,
        startMs: startMs,
        endMs: endMs,
        styleId: styleId,
        words: words,
        snapToWords: snapToWords,
      ),
    );
  }

  void removeCue(String cueId) {
    execute(RemoveSubtitleCueCommand(cueId: cueId));
    if (_selectedCueId == cueId) _selectedCueId = null;
  }

  void splitCue(String cueId, int atMs) {
    execute(
      SplitSubtitleCueCommand(cueId: cueId, atMs: atMs, newId: () => _ids.next('sub')),
    );
  }

  void mergeCue(String cueId) {
    execute(MergeSubtitleCuesCommand(firstId: cueId));
  }

  void applyStyle(String styleId) {
    execute(ApplySubtitleStyleCommand(styleId: styleId, presetId: styleId));
  }

  void setStyle(String styleId, SubtitleStyleSpec style) {
    execute(SetSubtitleStyleCommand(styleId: styleId, style: style));
  }

  void replaceCues(List<SubtitleCue> cues, {required String labelKey}) {
    execute(ReplaceSubtitleCuesCommand(cues: cues, labelKeyValue: labelKey));
  }

  void clearCues() {
    execute(ReplaceSubtitleCuesCommand(cues: const [], labelKeyValue: 'editSubtitleClear'));
  }

  void importSrt(String content) {
    try {
      final imported = SubtitleCodec.decodeSrt(content);
      replaceCues(imported, labelKey: 'editSubtitleImport');
    } on EngineException catch (error) {
      _setError(error.message);
    }
  }

  void importVtt(String content) {
    try {
      final imported = SubtitleCodec.decodeVtt(content);
      replaceCues(imported, labelKey: 'editSubtitleImport');
    } on EngineException catch (error) {
      _setError(error.message);
    }
  }

  Future<void> exportSrt(String outputPath) async {
    final current = project;
    if (current == null) return;
    _exporting = true;
    _exportError = null;
    _exportPath = null;
    _safeNotify();
    try {
      final file = File(outputPath);
      await file.parent.create(recursive: true);
      await file.writeAsString(SubtitleCodec.encodeSrt(cues));
      _exportPath = outputPath;
    } catch (error) {
      _exportError = '$error';
    } finally {
      _exporting = false;
      _safeNotify();
    }
  }

  Future<void> exportVtt(String outputPath) async {
    final current = project;
    if (current == null) return;
    _exporting = true;
    _exportError = null;
    _exportPath = null;
    _safeNotify();
    try {
      final file = File(outputPath);
      await file.parent.create(recursive: true);
      await file.writeAsString(SubtitleCodec.encodeVtt(cues));
      _exportPath = outputPath;
    } catch (error) {
      _exportError = '$error';
    } finally {
      _exporting = false;
      _safeNotify();
    }
  }

  Future<void> exportAss(String outputPath) async {
    final current = project;
    if (current == null) return;
    _exporting = true;
    _exportError = null;
    _exportPath = null;
    _safeNotify();
    try {
      final writer = AssWriter(outputPath: outputPath, track: null as dynamic, style: null as dynamic);
      _exportPath = await writer.write();
    } catch (error) {
      _exportError = '$error';
    } finally {
      _exporting = false;
      _safeNotify();
    }
  }

  Future<void> transcribeClip(String clipId, {int? sourceStartMs, int? sourceDurationMs, int? timelineStartMs}) async {
    final current = project;
    if (current == null || _transcribing) return;
    final clip = current.allClips.firstWhere((c) => c.id == clipId, orElse: () => throw StateError('clip not found'));
    final media = clip.sourceRef == null ? null : current.mediaById(clip.sourceRef!);
    final path = media == null
        ? null
        : (media.isCopied ? storage.resolveProjectPath(projectId, media.relativePath) : media.originalPath);
    if (path == null || !File(path).existsSync()) {
      _transcriptionError = 'media_not_found';
      _safeNotify();
      return;
    }
    _transcribing = true;
    _transcriptionProgress = 0;
    _transcriptionError = null;
    _transcriptionMessage = null;
    _safeNotify();
    try {
      final cues = await _transcription.transcribeMedia(
        filePath: path,
        sourceStartMs: sourceStartMs ?? clip.startInSourceMs,
        sourceDurationMs: sourceDurationMs ?? clip.durationMs,
        timelineStartMs: timelineStartMs ?? clip.timelineStartMs,
        onProgress: (value) => _transcriptionProgress = value,
      );
      replaceCues(cues, labelKey: 'editSubtitleTranscribe');
      _transcriptionMessage = 'transcription_done';
    } on EngineException catch (error) {
      _transcriptionError = error.message;
    } catch (error) {
      _transcriptionError = '$error';
    } finally {
      _transcribing = false;
      _transcriptionProgress = 0;
      _safeNotify();
    }
  }

  Future<void> translateCues(String sourceLanguage, String targetLanguage) async {
    if (project == null || _translating) return;
    _translating = true;
    _translationError = null;
    _safeNotify();
    try {
      final translated = [
        for (final cue in cues)
          cue.copyWith(text: _translation.translate(text: cue.text, sourceLanguage: sourceLanguage, targetLanguage: targetLanguage)),
      ];
      replaceCues(translated, labelKey: 'editSubtitleTranslate');
    } catch (error) {
      _translationError = '$error';
    } finally {
      _translating = false;
      _safeNotify();
    }
  }

  Future<SpeechEngineStatus> speechStatus() => _speech.status();

  Future<void> downloadModel({void Function(double progress)? onProgress}) async {
    final downloader = WhisperModelDownloader();
    final path = await downloader.download(onProgress: onProgress);
    if (path != null) {
      _speech = WhisperCppEngine(modelPath: path);
      _transcription = SubtitleTranscriptionService(
        runner: _runner,
        scratchDirectory: storage.scratchDirectory,
        speech: _speech,
        subtitles: SubtitleEngine(),
        ids: _ids,
      );
    }
    _safeNotify();
  }
}

/// Subtitle screen body: cue list, editor, style, import/export,
/// transcription and translation.
class SubtitleScreen extends StatefulWidget {
  const SubtitleScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<SubtitleScreen> createState() => _SubtitleScreenState();
}

class _SubtitleScreenState extends State<SubtitleScreen> {
  SubtitleController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final controller = SubtitleController(
      projectId: widget.projectId,
      repository: context.read<ProjectRepository>(),
      storage: context.read<StorageManager>(),
    );
    _controller = controller;
    controller.load();
  }

  @override
  void dispose() {
    final controller = _controller;
    if (controller != null) {
      unawaited(controller.flushAndDispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.isLoading) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (controller.loadFailed) {
          final l10n = AppLocalizations.of(context);
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.projectDetailLoadFailedBody),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: controller.load, child: Text(l10n.actionRetry)),
                ],
              ),
            ),
          );
        }
        return Provider<SubtitleController>.value(
          value: controller,
          child: const _SubtitleScreenBody(),
        );
      },
    );
  }
}

class _SubtitleScreenBody extends StatelessWidget {
  const _SubtitleScreenBody();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SubtitleController>();
    final l10n = AppLocalizations.of(context);
    final horizontal = ContentFrame.horizontalPadding(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.subtitleTitle),
        actions: [
          IconButton(
            tooltip: l10n.actionUndo,
            onPressed: controller.canUndo ? controller.undo : null,
            icon: const Icon(Symbols.undo_rounded),
          ),
          IconButton(
            tooltip: l10n.actionRedo,
            onPressed: controller.canRedo ? controller.redo : null,
            icon: const Icon(Symbols.redo_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.xxxl),
          child: ContentFrame(
            maxWidth: 960,
            padding: EdgeInsets.symmetric(horizontal: horizontal),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Cue list, editor, style, import/export, transcription.
              ],
            ),
          ),
        ),
      ),
    );
  }
}
