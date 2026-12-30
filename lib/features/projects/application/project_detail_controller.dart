import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_picker.dart';
import 'package:zeron_ai_video_studio/features/media/domain/picked_media_file.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_autosaver.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_validation.dart';

/// Problems a project screen has to show to the user.
enum ProjectActionError {
  loadFailed,
  saveFailed,
  removeFailed,
  mediaInUse,
  permissionDenied,
  permissionPermanentlyDenied,
  permissionRestricted,
  pickerFailed,
  importBusy,
}

/// State of one open project: loading, media import (permission → picker →
/// engine → save) and media removal. Renames are saved through the autosaver.
class ProjectDetailController extends ChangeNotifier {
  ProjectDetailController({
    required this.repository,
    required this.storage,
    required this.importEngine,
    required this.permissionGate,
    required this.mediaPicker,
    required this.projectId,
    Duration autosaveDebounce = const Duration(milliseconds: 700),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _autosaver = ProjectAutosaver(
      repository: repository,
      debounce: autosaveDebounce,
      onError: (error) => _setError(ProjectActionError.saveFailed, detail: error.toString()),
    );
  }

  final ProjectRepository repository;
  final StorageManager storage;
  final MediaImportEngine importEngine;
  final MediaPermissionGate permissionGate;
  final MediaPicker mediaPicker;
  final String projectId;
  final DateTime Function() _clock;

  late final ProjectAutosaver _autosaver;

  Project? _project;
  bool _loading = true;
  bool _loadFailed = false;
  bool _disposed = false;
  bool _importing = false;
  ImportProgress? _progress;
  ImportResult? _lastImportResult;
  ProjectActionError? _actionError;
  String? _actionErrorDetail;
  MediaType? _actionErrorMediaType;

  Project? get project => _project;
  bool get isLoading => _loading;
  bool get loadFailed => _loadFailed;
  bool get isImporting => _importing;
  ImportProgress? get importProgress => _progress;
  ImportResult? get lastImportResult => _lastImportResult;

  /// Set when the last import was blocked before any file was read, for
  /// example because the user denied the permission.
  ProjectActionError? get actionError => _actionError;
  String? get actionErrorDetail => _actionErrorDetail;

  /// Media type of a permission error, used to name it in the message.
  MediaType? get actionErrorMediaType => _actionErrorMediaType;

  /// Loads the project from disk.
  Future<void> load() async {
    _loading = true;
    _loadFailed = false;
    _safeNotify();
    try {
      _project = await repository.load(projectId);
    } catch (_) {
      _loadFailed = true;
      _project = null;
    } finally {
      _loading = false;
      _safeNotify();
    }
  }

  /// Runs the import pipeline for one media type:
  /// permission → picker → engine → save project.
  ///
  /// Nothing happens when the user cancels the picker. Permission and picker
  /// problems are stored in [actionError] and shown by the screen.
  Future<void> importMedia(MediaType type, {MediaStorageMode mode = MediaStorageMode.copy, List<PickedMediaFile>? files}) async {
    final project = _project;
    if (project == null) return;
    if (_importing) {
      _setError(ProjectActionError.importBusy);
      _safeNotify();
      return;
    }

    _actionError = null;
    _actionErrorDetail = null;
    _actionErrorMediaType = null;
    _lastImportResult = null;

    final MediaAccessStatus status;
    try {
      status = await permissionGate.requestAccess(type);
    } catch (error) {
      _setError(ProjectActionError.permissionDenied, detail: error.toString());
      _safeNotify();
      return;
    }
    if (!status.allowsImport) {
      _actionErrorMediaType = type;
      _setError(
        switch (status) {
          MediaAccessStatus.permanentlyDenied => ProjectActionError.permissionPermanentlyDenied,
          MediaAccessStatus.restricted => ProjectActionError.permissionRestricted,
          _ => ProjectActionError.permissionDenied,
        },
      );
      _safeNotify();
      return;
    }

    final List<PickedMediaFile> picked;
    try {
      picked = files ?? await mediaPicker.pick(type);
    } on MediaPickException catch (error) {
      _setError(ProjectActionError.pickerFailed, detail: error.toString());
      _safeNotify();
      return;
    } catch (error) {
      _setError(ProjectActionError.pickerFailed, detail: error.toString());
      _safeNotify();
      return;
    }
    if (picked.isEmpty) {
      debugPrint('ProjectDetailController.importMedia: picker returned no files (cancelled or unsupported)');
      return; // The user cancelled the picker.
    }

    _importing = true;
    _progress = null;
    _safeNotify();
    try {
      // Save any pending rename first so it cannot overwrite the import.
      await _autosaver.flush();
      final latest = _project ?? project;
      final result = await importEngine.importFiles(
        projectId: latest.id,
        files: picked,
        mode: mode,
        onProgress: (progress) {
          _progress = progress;
          _safeNotify();
        },
      );
      _lastImportResult = result;
      if (result.imported.isNotEmpty) {
        final updated = latest.copyWith(
          mediaSources: [...latest.mediaSources, ...result.imported],
          lastOpenedAt: _clock().toUtc(),
        );
        _project = await repository.save(updated);
      }
    } on ProjectValidationException catch (error) {
      _setError(ProjectActionError.saveFailed, detail: error.summary);
    } catch (error) {
      _setError(ProjectActionError.saveFailed, detail: error.toString());
    } finally {
      _importing = false;
      _progress = null;
      _safeNotify();
    }
  }

  /// Removes a media source from the project. Copied files and their
  /// thumbnails are deleted from the project folder; referenced originals
  /// are never touched. Media used by a clip is kept.
  Future<void> removeMedia(MediaSource media) async {
    final project = _project;
    if (project == null) return;

    final inUse = project.allClips.any((clip) => clip.sourceRef == media.id);
    if (inUse) {
      _setError(ProjectActionError.mediaInUse);
      _safeNotify();
      return;
    }

    try {
      await _autosaver.flush();
      final latest = _project ?? project;
      final updated = latest.copyWith(
        mediaSources: latest.mediaSources.where((m) => m.id != media.id).toList(growable: false),
        lastOpenedAt: _clock().toUtc(),
      );
      _project = await repository.save(updated);

      if (media.isCopied && media.relativePath.isNotEmpty) {
        await _deleteProjectFile(project.id, media.relativePath);
      }
      if (media.hasThumbnail) {
        await _deleteProjectFile(project.id, media.thumbnailPath!);
      }
      _actionError = null;
      _actionErrorDetail = null;
    } catch (error) {
      _setError(ProjectActionError.removeFailed, detail: error.toString());
    }
    _safeNotify();
  }

  /// Renames the project in memory and schedules an autosaved write.
  void renameProject(String name) {
    final project = _project;
    final trimmed = name.trim();
    if (project == null || trimmed.isEmpty || trimmed == project.name) return;
    final updated = project.copyWith(name: trimmed, lastOpenedAt: _clock().toUtc());
    _project = updated;
    _autosaver.schedule(updated);
    _safeNotify();
  }

  /// Hides the import result summary.
  void clearImportResult() {
    if (_lastImportResult == null) return;
    _lastImportResult = null;
    _safeNotify();
  }

  void clearActionError() {
    if (_actionError == null && _actionErrorDetail == null) return;
    _actionError = null;
    _actionErrorDetail = null;
    _actionErrorMediaType = null;
    _safeNotify();
  }

  /// Writes any pending autosave now (for example when the app pauses).
  Future<void> flushPendingEdits() => _autosaver.flush();

  Future<void> _deleteProjectFile(String projectId, String relativePath) async {
    final resolved = storage.resolveProjectPath(projectId, relativePath);
    if (resolved == null) return;
    final file = File(resolved);
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // The project JSON no longer references the file; a leftover copy is
      // harmless and can be removed by "Delete all data".
    }
  }

  void _setError(ProjectActionError error, {String? detail}) {
    _actionError = error;
    _actionErrorDetail = detail;
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_flushAndDispose());
    super.dispose();
  }

  Future<void> _flushAndDispose() async {
    await _autosaver.flush();
    _autosaver.dispose();
  }
}
