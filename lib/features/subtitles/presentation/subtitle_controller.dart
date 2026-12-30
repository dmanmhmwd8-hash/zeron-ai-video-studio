import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_autosaver.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_codecs.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_commands.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_transcription_service.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/translation_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_model_downloader.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart' as duration;

/// State of the subtitle screen: the project with undo/redo history, the
/// selected cue and style, import/export, local speech-to-text and the
/// offline translation status.
class SubtitleController extends ChangeNotifier {
  SubtitleController({
    required this.projectId,
    required this.repository,
    required this.storage,
    required this.engine,
    required this.speechEngine,
    required this.translationEngine,
    this.transcription,
    IdGenerator? ids,
    this.autosaveDebounce = const Duration(milliseconds: 700),
    Future<void> Function({required String url, required String destination, void Function(int, int)? onProgress})? modelDownloader,
  }) : _ids = ids ?? IdGenerator(),
       _downloadModel = modelDownloader ?? downloadWhisperModel;

  final String projectId;
  final ProjectRepository repository;
  final StorageManager storage;
  final SubtitleEngine engine;
  final SpeechToTextEngine speechEngine;
  final TranslationEngine translationEngine;
  final SubtitleTranscriptionService? transcription;
  final Duration autosaveDebounce;
  final IdGenerator _ids;
  final Future<void> Function({required String url, required String destination, void Function(int, int)? onProgress}) _downloadModel;

  TimelineHistory? _history;
  ProjectAutosaver? _autosaver;
  bool _loading = true;
  bool _loadFailed = false;
  bool _disposed = false;

  String? _selectedCueId;
  String _styleId = kDefaultSubtitleStyleId;
  int _playheadMs = 0;
  String? _actionError;
  String? _actionMessage;

  SpeechEngineStatus? _speechStatus;
  bool _checkingSpeech = false;
  bool _transcribing = false;
  double _transcribeProgress = 0;
  String? _transcribeError;
  bool _downloadingModel = false;
  int _downloadPercent = 0;
  String? _downloadError;

  bool get isLoading => _loading;
  bool get loadFailed => _loadFailed;
  Project? get project => _history?.project;
  bool get hasProject => project != null;
  bool get canUndo => _history?.canUndo ?? false;
  bool get canRedo => _history?.canRedo ?? false;
  String? get undoLabelKey => _history?.undoLabelKey;
  String? get redoLabelKey => _history?.redoLabelKey;
  List<SubtitleCue> get cues {
    final current = project;
    if (current == null) return const [];
    return readSubtitleCues(current);
  }

  String? get selectedCueId => _selectedCueId;
  SubtitleCue? get selectedCue {
    final id = _selectedCueId;
    if (id == null) return null;
    for (final cue in cues) {
      if (cue.id == id) return cue;
    }
    return null;
  }

  String get styleId => _styleId;
  SubtitleStyleSpec get style {
    final current = project;
    if (current == null) return SubtitleStyleSpec.standard;
    return resolveSubtitleStyle(current, _styleId);
  }

  int get playheadMs => _playheadMs;
  String? get actionError => _actionError;
  String? get actionMessage => _actionMessage;
  bool get burnIn => project == null ? true : subtitleBurnInEnabled(project!);
  int get timelineEndMs {
    final current = project;
    if (current == null) return 0;
    var end = duration.timelineDurationMs(current);
    for (final cue in cues) {
      if (cue.endMs > end) end = cue.endMs;
    }
    return end;
  }

  SpeechEngineStatus? get speechStatus => _speechStatus;
  bool get checkingSpeech => _checkingSpeech;
  bool get transcribing => _transcribing;
  double get transcribeProgress => _transcribeProgress;
  String? get transcribeError => _transcribeError;
  bool get downloadingModel => _downloadingModel;
  int get downloadPercent => _downloadPercent;
  String? get downloadError => _downloadError;
  TranslationStatus get translationStatus => translationEngine.status();

  /// Media sources that can be transcribed (video and audio files).
  List<MediaSource> get transcribableMedia {
    final current = project;
    if (current == null) return const [];
    return [
      for (final media in current.mediaSources)
        if (media.type == MediaType.video || media.type == MediaType.audio) media,
    ];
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
      _loading = false;
      _loadFailed = false;
      _safeNotify();
      unawaited(refreshSpeechStatus());
    } catch (error) {
      _loading = false;
      _loadFailed = true;
      _setError('$error');
    }
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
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

  /// Runs [command] with undo/redo support and schedules a save.
  bool execute(TimelineCommand command) {
    try {
      final next = _requireHistory().execute(command);
      _autosaver?.schedule(next);
      _actionError = null;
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
    _safeNotify();
  }

  void redo() {
    if (!canRedo) return;
    final next = _requireHistory().redo();
    _autosaver?.schedule(next);
    _actionError = null;
    _safeNotify();
  }

  Future<void> flushEdits() async {
    try {
      await _autosaver?.flush();
    } catch (_) {
      // Best effort on leave; the next screen load reports real errors.
    }
  }

  void selectCue(String? cueId) {
    _selectedCueId = cueId;
    if (cueId != null) {
      final cue = selectedCue;
      if (cue != null && cue.styleId != null) _styleId = cue.styleId!;
    }
    _safeNotify();
  }

  void setPlayhead(int ms) {
    final max = timelineEndMs;
    _playheadMs = ms.clamp(0, max < 0 ? 0 : max);
    _safeNotify();
  }

  void selectStyle(String styleId) {
    _styleId = styleId;
    _safeNotify();
  }

  int _nextCueStart() {
    var end = 0;
    for (final cue in cues) {
      if (cue.endMs > end) end = cue.endMs;
    }
    return end;
  }

  /// Adds an empty cue after the last cue and selects it.
  void addCue() {
    final current = project;
    if (current == null) return;
    final start = _nextCueStart();
    final cue = SubtitleCue(
      id: _ids.next('sub'),
      startMs: start,
      endMs: start + 2000,
      text: '',
      styleId: _styleId,
      words: const [],
    );
    if (execute(AddSubtitleCueCommand(cue: cue))) {
      _selectedCueId = cue.id;
      _safeNotify();
    }
  }

  void updateCueText(String cueId, String text) {
    execute(UpdateSubtitleCueCommand(cueId: cueId, text: text, snapToWords: false));
  }

  void updateCueTiming(String cueId, {int? startMs, int? endMs}) {
    if (!execute(UpdateSubtitleCueCommand(cueId: cueId, startMs: startMs, endMs: endMs))) {
      final message = _actionError;
      // Keep the original text message; the screen shows it.
      _actionError = message;
    }
  }

  void deleteCue(String cueId) {
    if (execute(RemoveSubtitleCueCommand(cueId: cueId))) {
      if (_selectedCueId == cueId) _selectedCueId = null;
      _safeNotify();
    }
  }

  void splitCueAtPlayhead(String cueId) {
    execute(SplitSubtitleCueCommand(cueId: cueId, atMs: _playheadMs, newId: () => _ids.next('sub')));
  }

  void mergeCueWithNext(String cueId) {
    execute(MergeSubtitleCuesCommand(firstId: cueId));
  }

  void applyPreset(String presetId) {
    _styleId = presetId;
    execute(ApplySubtitleStyleCommand(styleId: presetId, presetId: presetId));
    _safeNotify();
  }

  void updateStyle(SubtitleStyleSpec style) {
    execute(SetSubtitleStyleCommand(styleId: _styleId, style: style));
  }

  void setCueStyle(String cueId, String styleId) {
    execute(UpdateSubtitleCueCommand(cueId: cueId, styleId: styleId, snapToWords: false));
  }

  void setBurnIn(bool enabled) {
    execute(SetSubtitleBurnInCommand(enabled: enabled));
  }

  /// Exports the cues in [format] (SRT or VTT) as text.
  String exportText(SubtitleFormat format) {
    final current = project;
    if (current == null) return '';
    return engine.export(current, format: format);
  }

  /// Imports SRT or VTT [content]. Replaces the cues when [replaceExisting] is
  /// true, otherwise appends them.
  bool importText(String content, SubtitleFormat format, {bool replaceExisting = false}) {
    final current = project;
    if (current == null) return false;
    final List<SubtitleCue> parsed;
    try {
      parsed = switch (format) {
        SubtitleFormat.srt => SubtitleCodec.decodeSrt(content),
        SubtitleFormat.vtt => SubtitleCodec.decodeVtt(content),
        SubtitleFormat.ass => throw const EngineException('invalid_subtitle_file', 'ASS files can be exported but not imported.'),
      };
    } on EngineException catch (error) {
      _setError(error.message);
      return false;
    }
    final fresh = [
      for (final cue in parsed)
        SubtitleCue(id: _ids.next('sub'), startMs: cue.startMs, endMs: cue.endMs, text: cue.text, styleId: _styleId),
    ];
    final all = replaceExisting ? fresh : [...cues, ...fresh];
    final ok = execute(ReplaceSubtitleCuesCommand(cues: all, labelKeyValue: 'editAddClip'));
    if (ok) {
      _actionMessage = 'imported:${fresh.length}';
      _safeNotify();
    }
    return ok;
  }

  void clearMessage() {
    _actionMessage = null;
    _actionError = null;
    _safeNotify();
  }

  Future<void> refreshSpeechStatus() async {
    _checkingSpeech = true;
    _safeNotify();
    try {
      _speechStatus = await speechEngine.status();
    } catch (error) {
      _transcribeError = '$error';
    }
    _checkingSpeech = false;
    _safeNotify();
  }

  /// Downloads the Whisper model (explicit user action) to the model path.
  Future<void> downloadModel() async {
    if (_downloadingModel) return;
    final status = _speechStatus ?? await speechEngine.status();
    _speechStatus = status;
    _downloadingModel = true;
    _downloadPercent = 0;
    _downloadError = null;
    _safeNotify();
    try {
      await _downloadModel(
        url: kWhisperLargeV3TurboModelUrl,
        destination: status.modelPath,
        onProgress: (received, total) {
          if (total > 0) {
            final percent = ((received / total) * 100).clamp(0, 100).round();
            if (percent != _downloadPercent) {
              _downloadPercent = percent;
              _safeNotify();
            }
          }
        },
      );
    } on EngineException catch (error) {
      _downloadError = error.message;
    } catch (error) {
      _downloadError = '$error';
    }
    _downloadingModel = false;
    await refreshSpeechStatus();
  }

  /// Transcribes [media] with the local speech engine and replaces the cues
  /// with the result. Never invents cues: empty speech is reported as such.
  Future<void> transcribeMedia(MediaSource media, {String? languageCode}) async {
    if (_transcribing) return;
    final current = project;
    if (current == null) return;
    final service = transcription;
    _transcribeError = null;
    _actionError = null;
    if (service == null) {
      _transcribeError = 'stt_unavailable';
      _safeNotify();
      return;
    }
    final path = storage.resolveProjectPath(current.id, media.relativePath);
    if (path == null || !File(path).existsSync()) {
      _transcribeError = 'media_not_found';
      _safeNotify();
      return;
    }
    _transcribing = true;
    _transcribeProgress = 0;
    _safeNotify();
    try {
      final result = await service.transcribeMedia(
        filePath: path,
        sourceStartMs: 0,
        sourceDurationMs: media.durationMs,
        timelineStartMs: 0,
        languageCode: languageCode,
        onProgress: (value) {
          _transcribeProgress = value.clamp(0.0, 1.0);
          _safeNotify();
        },
      );
      if (result.isEmpty) {
        _transcribeError = 'no_speech';
      } else {
        execute(ReplaceSubtitleCuesCommand(cues: result, labelKeyValue: 'editSubtitleTranscribe'));
        _selectedCueId = result.first.id;
      }
    } on EngineException catch (error) {
      if (error.code == 'stt_unavailable') {
        _transcribeError = 'stt_unavailable';
      } else if (error.code == 'stt_missing_model') {
        _transcribeError = 'stt_missing_model';
      } else {
        _transcribeError = error.message;
      }
    } catch (error) {
      _transcribeError = '$error';
    }
    _transcribing = false;
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_autosaver?.flush());
    super.dispose();
  }
}
