import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/engines/cache/preview_cache.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/impl/proxy_service.dart';
import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';
import 'package:zeron_ai_video_studio/features/editor/application/editor_media_cache.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_autosaver.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/keyframe_eval.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart' as duration;
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

/// Where the project save currently stands.
enum EditorSaveState { idle, saving, saved, failed }

/// State of the editing workspace: the project with its undo/redo history,
/// selection, playhead, zoom, proxy preview sources, autosave and the media
/// cache for timeline thumbnails and waveforms.
class EditorWorkspaceController extends ChangeNotifier {
  EditorWorkspaceController({
    required this.projectId,
    required this.repository,
    required this.storage,
    required this.processing,
    required this.previewCache,
    required this.waveformCache,
    required this.proxyService,
    IdGenerator? idGenerator,
    this.trackNameBuilder,
    this.autosaveDebounce = const Duration(milliseconds: 700),
  }) : _ids = idGenerator ?? IdGenerator() {
    mediaCache = EditorMediaCache(
      processing: processing,
      previewCache: previewCache,
      waveformCache: waveformCache,
    );
  }

  /// Timeline zoom limits and default, in pixels per second.
  static const double minPixelsPerSecond = 8;
  static const double maxPixelsPerSecond = 600;
  static const double defaultPixelsPerSecond = 70;

  /// Length of a text clip the editor creates.
  static const int defaultTextDurationMs = 3000;

  /// Length of an image clip the editor creates (images have no duration).
  static const int defaultImageDurationMs = 4000;

  /// Length of a clip when the media duration is unknown.
  static const int fallbackClipDurationMs = 5000;

  final String projectId;
  final ProjectRepository repository;
  final StorageManager storage;
  final MediaProcessingEngine processing;
  final PreviewCache previewCache;
  final PreviewCache waveformCache;
  final ProxyService proxyService;
  final Duration autosaveDebounce;

  /// Builds a default track name, for example "Text 2". The screen injects a
  /// localized builder; the fallback is English.
  final String Function(TrackType type, int number)? trackNameBuilder;

  final IdGenerator _ids;
  late final EditorMediaCache mediaCache;

  /// Called after every timeline edit (command, undo, redo).
  void Function()? onProjectChanged;

  /// Called when the preview source of [mediaId] changed (proxy is ready).
  void Function(String mediaId)? onPreviewSourceChanged;

  /// Called when proxy generation for [mediaId] failed. The original file is
  /// used for preview.
  void Function(String mediaId)? onProxyFailed;

  TimelineHistory? _history;
  ProjectAutosaver? _autosaver;
  bool _loading = true;
  bool _loadFailed = false;
  bool _disposed = false;
  bool _isPlaying = false;
  int _playheadMs = 0;
  double _pixelsPerSecond = defaultPixelsPerSecond;
  Set<String> _selectedClipIds = {};
  EditorSaveState _saveState = EditorSaveState.idle;
  DateTime? _lastSavedAt;

  final Map<String, ProxyResolution> _previewSources = {};
  final Set<String> _proxyPending = {};
  final Set<String> _proxyFailed = {};

  bool get isLoading => _loading;
  bool get loadFailed => _loadFailed;
  Project? get project => _history?.project;
  bool get canUndo => _history?.canUndo ?? false;
  bool get canRedo => _history?.canRedo ?? false;
  String? get undoLabelKey => _history?.undoLabelKey;
  String? get redoLabelKey => _history?.redoLabelKey;
  int get undoCount => _history?.undoCount ?? 0;
  int get redoCount => _history?.redoCount ?? 0;

  int get playheadMs => _playheadMs;
  bool get isPlaying => _isPlaying;
  double get pixelsPerSecond => _pixelsPerSecond;
  double get pixelsPerMs => _pixelsPerSecond / 1000.0;
  EditorSaveState get saveState => _saveState;
  DateTime? get lastSavedAt => _lastSavedAt;
  Set<String> get selectedClipIds => UnmodifiableSetView<String>(_selectedClipIds);

  /// Total timeline length in milliseconds, 0 when nothing is on it.
  int get timelineDurationMs => project == null ? 0 : duration.timelineDurationMs(project!);

  /// The selected clips that still exist, in timeline order (tracks, then clips).
  List<TimelineClip> get selectedClips {
    final p = project;
    if (p == null || _selectedClipIds.isEmpty) return const [];
    return [
      for (final track in p.tracks)
        for (final clip in track.clips)
          if (_selectedClipIds.contains(clip.id)) clip,
    ];
  }

  TimelineClip? get singleSelectedClip {
    final clips = selectedClips;
    return clips.length == 1 ? clips.single : null;
  }

  /// Loads the project from disk and starts proxy preparation for heavy
  /// sources.
  Future<void> load() async {
    _loading = true;
    _loadFailed = false;
    _safeNotify();
    try {
      final loaded = await repository.load(projectId);
      if (_disposed) return;
      _history = TimelineHistory(loaded);
      _autosaver?.dispose();
      _autosaver = ProjectAutosaver(
        repository: repository,
        debounce: autosaveDebounce,
        onSaved: _onSaved,
        onError: _onSaveError,
      );
      _saveState = EditorSaveState.saved;
      _selectedClipIds = {};
      _playheadMs = 0;
      _preparePreviewSources(loaded);
    } catch (_) {
      _loadFailed = true;
      _history = null;
    } finally {
      _loading = false;
      _safeNotify();
    }
    if (!_loadFailed) onProjectChanged?.call();
  }

  // ---------------------------------------------------------------------------
  // Paths and preview sources (proxy handling)
  // ---------------------------------------------------------------------------

  /// Absolute path of the media file: inside the project folder for copied
  /// media, the recorded original path for referenced media.
  String? pathFor(MediaSource media) {
    if (media.isCopied && media.relativePath.isNotEmpty) {
      final resolved = storage.resolveProjectPath(projectId, media.relativePath);
      if (resolved != null) return resolved;
    }
    final original = media.originalPath;
    if (original != null && original.isNotEmpty) return original;
    return null;
  }

  /// File to open in the preview player for [media]: the proxy when one is
  /// ready, the original file otherwise.
  ProxyResolution previewFor(MediaSource media) {
    final resolved = _previewSources[media.id];
    if (resolved != null) return resolved;
    return ProxyResolution(path: pathFor(media) ?? media.originalPath ?? '', isProxy: false);
  }

  /// True while a proxy for [media] is being generated.
  bool isProxyPending(MediaSource media) => _proxyPending.contains(media.id);

  /// True when proxy generation failed for [media]; the original plays.
  bool proxyFailedFor(MediaSource media) => _proxyFailed.contains(media.id);

  /// True when the preview of [mediaId] currently plays from a proxy.
  bool isProxyPreview(String? mediaId) {
    if (mediaId == null) return false;
    return _previewSources[mediaId]?.isProxy ?? false;
  }

  void _preparePreviewSources(Project project) {
    for (final media in project.mediaSources) {
      if (media.type != MediaType.video) continue;
      if (!proxyService.needsProxy(media)) continue;
      final original = pathFor(media);
      if (original == null) continue;
      _proxyPending.add(media.id);
      unawaited(_resolveProxy(media, original));
    }
    if (_proxyPending.isNotEmpty) _safeNotify();
  }

  Future<void> _resolveProxy(MediaSource media, String originalPath) async {
    var ready = false;
    try {
      final resolution = await proxyService.resolve(
        projectId: projectId,
        source: media,
        originalPath: originalPath,
      );
      if (_disposed) return;
      _previewSources[media.id] = resolution;
      _proxyFailed.remove(media.id);
      ready = resolution.isProxy;
    } on EngineException {
      if (_disposed) return;
      _proxyFailed.add(media.id);
    } catch (_) {
      if (_disposed) return;
      _proxyFailed.add(media.id);
    } finally {
      _proxyPending.remove(media.id);
      if (!_disposed) {
        _safeNotify();
        if (ready) {
          onPreviewSourceChanged?.call(media.id);
        } else if (_proxyFailed.contains(media.id)) {
          onProxyFailed?.call(media.id);
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Command execution, undo/redo, autosave
  // ---------------------------------------------------------------------------

  TimelineHistory _requireHistory() {
    final history = _history;
    if (history == null) {
      throw const EngineException('project_not_loaded', 'The project is not loaded.');
    }
    return history;
  }

  /// Applies [command] through the history. Throws [EngineException] when the
  /// edit is rejected; nothing changes in that case.
  Project execute(TimelineCommand command) {
    final next = _requireHistory().execute(command);
    _afterProjectChanged();
    return next;
  }

  void undo() {
    final history = _history;
    if (history == null || !history.canUndo) return;
    history.undo();
    _afterProjectChanged();
  }

  void redo() {
    final history = _history;
    if (history == null || !history.canRedo) return;
    history.redo();
    _afterProjectChanged();
  }

  void _afterProjectChanged() {
    _pruneSelection();
    _clampPlayhead();
    final current = _history?.project;
    if (current != null) {
      _saveState = EditorSaveState.saving;
      _autosaver?.schedule(current);
    }
    _safeNotify();
    onProjectChanged?.call();
  }

  void _onSaved(Project saved) {
    _saveState = EditorSaveState.saved;
    _lastSavedAt = DateTime.now();
    _safeNotify();
  }

  void _onSaveError(Object error) {
    _saveState = EditorSaveState.failed;
    _safeNotify();
  }

  /// Writes any pending autosave now.
  Future<void> flushEdits() async {
    final autosaver = _autosaver;
    if (autosaver != null) await autosaver.flush();
  }

  void _pruneSelection() {
    final current = project;
    if (current == null) {
      _selectedClipIds = {};
      return;
    }
    final existing = <String>{for (final clip in current.allClips) clip.id};
    _selectedClipIds = {for (final id in _selectedClipIds) if (existing.contains(id)) id};
  }

  void _clampPlayhead() {
    final maxMs = timelineDurationMs;
    if (_playheadMs > maxMs) _playheadMs = maxMs;
    if (_playheadMs < 0) _playheadMs = 0;
  }

  // ---------------------------------------------------------------------------
  // Playhead, playback flag, zoom, selection
  // ---------------------------------------------------------------------------

  void setPlayhead(int ms) {
    final maxMs = timelineDurationMs;
    final clamped = ms.clamp(0, maxMs).toInt();
    if (clamped == _playheadMs) return;
    _playheadMs = clamped;
    _safeNotify();
  }

  void setPlaying(bool playing) {
    if (_isPlaying == playing) return;
    _isPlaying = playing;
    _safeNotify();
  }

  void setPixelsPerSecond(double value) {
    if (!value.isFinite) return;
    final clamped = value.clamp(minPixelsPerSecond, maxPixelsPerSecond).toDouble();
    if ((clamped - _pixelsPerSecond).abs() < 0.001) return;
    _pixelsPerSecond = clamped;
    _safeNotify();
  }

  void zoomIn() => setPixelsPerSecond(_pixelsPerSecond * 1.4);

  void zoomOut() => setPixelsPerSecond(_pixelsPerSecond / 1.4);

  /// Selects only [clipId].
  void selectClip(String clipId) {
    if (_selectedClipIds.length == 1 && _selectedClipIds.contains(clipId)) return;
    _selectedClipIds = {clipId};
    _safeNotify();
  }

  /// Adds [clipId] to the selection, or removes it when it was selected.
  void toggleSelection(String clipId) {
    final next = {..._selectedClipIds};
    if (!next.add(clipId)) next.remove(clipId);
    _selectedClipIds = next;
    _safeNotify();
  }

  void clearSelection() {
    if (_selectedClipIds.isEmpty) return;
    _selectedClipIds = {};
    _safeNotify();
  }

  void _selectOnly(String? clipId) {
    _selectedClipIds = clipId == null ? {} : {clipId};
  }

  // ---------------------------------------------------------------------------
  // Timeline edits. Every method goes through a command so undo/redo works.
  // ---------------------------------------------------------------------------

  TrackType _trackTypeFor(MediaSource media) => switch (media.type) {
    MediaType.video => TrackType.video,
    MediaType.audio => TrackType.audio,
    MediaType.image => TrackType.image,
  };

  TimelineTrack? _firstTrackOfType(Project project, TrackType type) {
    for (final track in project.tracks) {
      if (track.type == type) return track;
    }
    return null;
  }

  String _defaultTrackName(Project project, TrackType type) {
    var count = 0;
    for (final track in project.tracks) {
      if (track.type == type) count++;
    }
    final number = count + 1;
    final builder = trackNameBuilder;
    if (builder != null) return builder(type, number);
    return '${type.name} $number';
  }

  TimelineClip _newMediaClip(MediaSource media, String id, {required int timelineStartMs}) {
    final int durationMs;
    switch (media.type) {
      case MediaType.video:
      case MediaType.audio:
        final d = media.durationMs;
        durationMs = (d != null && d > 0) ? d : fallbackClipDurationMs;
      case MediaType.image:
        durationMs = defaultImageDurationMs;
    }
    return TimelineClip(
      id: id,
      sourceRef: media.id,
      label: media.name,
      timelineStartMs: timelineStartMs,
      durationMs: durationMs,
    );
  }

  /// Adds [media] to the timeline on a matching track, creating the track when
  /// needed. The new clip is appended after the last clip of that track and
  /// becomes selected. Throws [EngineException] when the edit is rejected (for
  /// example a locked track).
  void addMediaToTimeline(MediaSource media) {
    final current = _requireHistory().project;
    final type = _trackTypeFor(media);
    final existing = _firstTrackOfType(current, type);
    final commands = <TimelineCommand>[];
    final String trackId;
    final TimelineTrack target;
    if (existing == null) {
      trackId = _ids.next('t');
      target = TimelineTrack(id: trackId, type: type, name: _defaultTrackName(current, type));
      commands.add(AddTrackCommand(track: target));
    } else {
      trackId = existing.id;
      target = existing;
    }
    var startMs = 0;
    for (final clip in target.clips) {
      startMs = math.max(startMs, clip.timelineEndMs);
    }
    final clip = _newMediaClip(media, _ids.next('c'), timelineStartMs: startMs);
    commands.add(AddClipCommand(trackId: trackId, clip: clip));
    if (commands.length == 1) {
      execute(commands.first);
    } else {
      execute(CompositeCommand(commands: commands, labelKey: 'editAddClip'));
    }
    _selectOnly(clip.id);
    _playheadMs = startMs.clamp(0, timelineDurationMs).toInt();
    _safeNotify();
    onProjectChanged?.call();
  }

  /// Adds an empty track of [type] at the end of the track list.
  TimelineTrack addTrack(TrackType type) {
    final current = _requireHistory().project;
    final track = TimelineTrack(id: _ids.next('t'), type: type, name: _defaultTrackName(current, type));
    execute(AddTrackCommand(track: track));
    return track;
  }

  /// Adds a text clip at the playhead on the first text track, creating that
  /// track when needed.
  void addTextClip({required String text}) {
    final current = _requireHistory().project;
    final existing = _firstTrackOfType(current, TrackType.text);
    final commands = <TimelineCommand>[];
    final String trackId;
    if (existing == null) {
      trackId = _ids.next('t');
      commands.add(
        AddTrackCommand(track: TimelineTrack(id: trackId, type: TrackType.text, name: _defaultTrackName(current, TrackType.text))),
      );
    } else {
      trackId = existing.id;
    }
    final clip = TimelineClip(
      id: _ids.next('c'),
      label: text,
      timelineStartMs: _playheadMs,
      durationMs: defaultTextDurationMs,
      textStyle: TextStyleSpec.standard,
      extensions: {'text': text},
    );
    commands.add(AddClipCommand(trackId: trackId, clip: clip));
    if (commands.length == 1) {
      execute(commands.first);
    } else {
      execute(CompositeCommand(commands: commands, labelKey: 'editAddClip'));
    }
    _selectOnly(clip.id);
    _safeNotify();
  }

  /// Splits every clip that covers the playhead on unlocked tracks. When
  /// clips are selected, only their tracks are split. Throws
  /// `cannot_split` when the playhead is not strictly inside a clip.
  void splitAtPlayhead() {
    final current = _requireHistory().project;
    Set<String>? trackIds;
    if (_selectedClipIds.isNotEmpty) {
      final ids = <String>{};
      for (final clipId in _selectedClipIds) {
        final location = findClip(current, clipId);
        if (location != null) ids.add(location.track.id);
      }
      if (ids.isNotEmpty) trackIds = ids;
    }
    final willSplit = current.tracks.any(
      (track) =>
          !track.locked &&
          (trackIds == null || trackIds.contains(track.id)) &&
          track.clips.any((clip) => clip.timelineStartMs < _playheadMs && _playheadMs < clip.timelineEndMs),
    );
    if (!willSplit) {
      throw const EngineException('cannot_split', 'No clip covers the playhead.');
    }
    execute(
      SplitAtCommand(
        atTimelineMs: _playheadMs,
        newId: () => _ids.next('c'),
        trackIds: trackIds,
      ),
    );
  }

  /// Ripple-deletes every selected clip (each on its own track), as one step.
  void deleteSelected() {
    final current = project;
    if (current == null || _selectedClipIds.isEmpty) return;
    final locations = <ClipLocation>[];
    for (final clipId in _selectedClipIds) {
      final location = findClip(current, clipId);
      if (location != null && !location.track.locked) locations.add(location);
    }
    if (locations.isEmpty) return;
    // Remove from the end of the timeline backwards so earlier deletions do
    // not move the clips that are still to be removed.
    locations.sort((a, b) => b.clip.timelineStartMs.compareTo(a.clip.timelineStartMs));
    final commands = <TimelineCommand>[
      for (final location in locations) RippleDeleteCommand(clipId: location.clip.id),
    ];
    execute(commands.length == 1 ? commands.first : CompositeCommand(commands: commands, labelKey: 'editRippleDelete'));
    _selectedClipIds = {};
    _safeNotify();
  }

  /// Duplicates the first selected clip right after itself.
  void duplicateSelected() {
    final clip = singleSelectedClip ?? (selectedClips.isEmpty ? null : selectedClips.first);
    if (clip == null) return;
    final newId = _ids.next('c');
    execute(DuplicateClipCommand(clipId: clip.id, newId: newId, timelineStartMs: clip.timelineEndMs));
    _selectOnly(newId);
    _safeNotify();
  }

  void moveClip(String clipId, {required String toTrackId, required int timelineStartMs}) {
    execute(MoveClipCommand(clipId: clipId, toTrackId: toTrackId, timelineStartMs: timelineStartMs));
  }

  void trimClip(String clipId, {int? newTimelineStartMs, int? newTimelineEndMs}) {
    execute(
      TrimClipCommand(clipId: clipId, newTimelineStartMs: newTimelineStartMs, newTimelineEndMs: newTimelineEndMs),
    );
  }

  void setClipSpeed(String clipId, double speed) => execute(SetClipSpeedCommand(clipId: clipId, speed: speed));

  void setClipVolume(String clipId, double volume) => execute(SetClipVolumeCommand(clipId: clipId, volume: volume));

  void setClipOpacity(String clipId, double opacity) =>
      execute(SetClipOpacityCommand(clipId: clipId, opacity: opacity));

  void setClipEnabled(String clipId, bool enabled) =>
      execute(SetClipEnabledCommand(clipId: clipId, enabled: enabled));

  void setClipText(String clipId, String text) => execute(SetClipTextCommand(clipId: clipId, text: text));

  void setTrackFlags(String trackId, {bool? muted, bool? solo, bool? locked, bool? enabled}) {
    execute(SetTrackFlagsCommand(trackId: trackId, muted: muted, solo: solo, locked: locked, enabled: enabled));
  }

  void toggleTrackMuted(String trackId) {
    final track = _findTrack(trackId);
    if (track != null) setTrackFlags(trackId, muted: !track.muted);
  }

  void toggleTrackSolo(String trackId) {
    final track = _findTrack(trackId);
    if (track != null) setTrackFlags(trackId, solo: !track.solo);
  }

  void toggleTrackLocked(String trackId) {
    final track = _findTrack(trackId);
    if (track != null) setTrackFlags(trackId, locked: !track.locked);
  }

  /// Moves a track one position up (negative [delta]) or down (positive).
  bool moveTrack(String trackId, int delta) {
    final current = project;
    if (current == null) return false;
    final index = current.tracks.indexWhere((t) => t.id == trackId);
    if (index < 0) return false;
    final target = index + delta;
    if (target < 0 || target >= current.tracks.length) return false;
    execute(ReorderTracksCommand(fromIndex: index, toIndex: target));
    return true;
  }

  void removeTrack(String trackId) {
    execute(RemoveTrackCommand(trackId: trackId));
  }

  TimelineTrack? _findTrack(String trackId) {
    final current = project;
    if (current == null) return null;
    return trackById(current, trackId);
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }


  // ---------------------------------------------------------------------------
  // Phase 3 edit tools
  // ---------------------------------------------------------------------------

  /// Splits every clip that covers the playhead on every unlocked track
  /// (ignores the selection).
  void splitAllAtPlayhead() {
    final current = _requireHistory().project;
    final willSplit = current.tracks.any(
      (track) => !track.locked && track.clips.any((clip) => clip.timelineStartMs < _playheadMs && _playheadMs < clip.timelineEndMs),
    );
    if (!willSplit) {
      throw const EngineException('cannot_split', 'No clip covers the playhead.');
    }
    execute(SplitAllAtCommand(atTimelineMs: _playheadMs, newId: () => _ids.next('c')));
  }

  /// Lift-deletes every selected clip: the gap stays where the clips were.
  void liftDeleteSelected() {
    final current = project;
    if (current == null || _selectedClipIds.isEmpty) return;
    final ids = <String>[];
    for (final clipId in _selectedClipIds) {
      final location = findClip(current, clipId);
      if (location != null && !location.track.locked) ids.add(location.clip.id);
    }
    if (ids.isEmpty) return;
    final commands = <TimelineCommand>[for (final id in ids) LiftDeleteCommand(clipId: id)];
    execute(commands.length == 1 ? commands.first : CompositeCommand(commands: commands, labelKey: 'editLiftDelete'));
    _selectedClipIds = {};
    _safeNotify();
  }

  /// Replaces the transform of [clipId] as one undoable step.
  void setClipTransform(String clipId, ClipTransform transform) {
    execute(SetClipTransformCommand(clipId: clipId, transform: transform));
  }

  /// Replaces the colour adjustments of [clipId] (null = neutral).
  void setClipColor(String clipId, ColorAdjustments? color) {
    execute(SetClipColorCommand(clipId: clipId, color: color));
  }

  /// Replaces the keyframes of [clipId].
  void setClipKeyframes(String clipId, List<Keyframe> keyframes) {
    execute(SetClipKeyframesCommand(clipId: clipId, keyframes: keyframes));
  }

  /// Sets the pitch handling of a speed change (`preserve` or `change`).
  void setClipPitchMode(String clipId, String mode) {
    execute(SetClipPitchCommand(clipId: clipId, pitchMode: mode));
  }

  /// Sets the transition from [fromClipId] to [toClipId] on one track.
  void setTransition({
    required String trackId,
    required String fromClipId,
    required String toClipId,
    required String transitionId,
    required int durationMs,
  }) {
    execute(
      SetTransitionCommand(
        trackId: trackId,
        fromClipId: fromClipId,
        toClipId: toClipId,
        transitionId: transitionId,
        durationMs: durationMs,
      ),
    );
  }

  /// Removes the transition between two clips of one track.
  void removeTransition({required String trackId, required String fromClipId, required String toClipId}) {
    execute(RemoveTransitionCommand(trackId: trackId, fromClipId: fromClipId, toClipId: toClipId));
  }

  /// Adds or replaces the keyframe of [property] at clip-local [timeMs].
  void upsertKeyframe(String clipId, {required String property, required int timeMs, double? value, KeyframeInterpolation? interpolation}) {
    final current = project;
    final location = current == null ? null : findClip(current, clipId);
    if (location == null) return;
    final next = upsertKeyframeOnClip(location.clip, newId: _ids.next('k'), property: property, timeMs: timeMs, value: value, interpolation: interpolation);
    setClipKeyframes(clipId, next);
  }

  /// Removes one keyframe from a clip.
  void removeKeyframe(String clipId, String keyframeId) {
    final current = project;
    final location = current == null ? null : findClip(current, clipId);
    if (location == null) return;
    setClipKeyframes(clipId, [for (final k in location.clip.keyframes) if (k.id != keyframeId) k]);
  }

  /// Moves one keyframe to a new clip-local time.
  void moveKeyframe(String clipId, String keyframeId, int newTimeMs) {
    final current = project;
    final location = current == null ? null : findClip(current, clipId);
    if (location == null) return;
    setClipKeyframes(clipId, moveKeyframeOnClip(location.clip, keyframeId, newTimeMs));
  }

  @override
  void dispose() {
    _disposed = true;
    final autosaver = _autosaver;
    _autosaver = null;
    if (autosaver != null) {
      unawaited(
        autosaver.flush().whenComplete(() {
          autosaver.dispose();
        }),
      );
    }
    mediaCache.dispose();
    super.dispose();
  }
}
