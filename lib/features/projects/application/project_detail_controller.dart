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
      p