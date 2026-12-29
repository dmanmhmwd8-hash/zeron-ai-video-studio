import 'package:flutter/foundation.dart';

import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// Drives the home dashboard and the project library: the on-disk project
/// list, search text, and the rename / duplicate / delete actions.
class ProjectListController extends ChangeNotifier {
  ProjectListController({required this.repository});

  final ProjectRepository repository;

  List<ProjectSummary> _projects = const [];
  bool _loading = false;
  Object? _loadError;
  String _query = '';
  bool _disposed = false;
  bool _refreshQueued = false;
  Future<void>? _activeRefresh;

  /// All projects on disk, newest first.
  List<ProjectSummary> get projects => _projects;

  bool get isLoading => _loading;

  /// Error of the last [refresh], if it failed.
  Object? get loadError => _loadError;

  String get query => _query;

  /// Projects that match [query] (case-insensitive part of the name or id).
  List<ProjectSummary> get visibleProjects {
    final needle = _query.trim().toLowerCase();
    if (needle.isEmpty) return _projects;
    return _projects
        .where((p) => p.name.toLowerCase().contains(needle) || p.id.toLowerCase().contains(needle))
        .toList(growable: false);
  }

  bool get hasProjects => _projects.isNotEmpty;

  void setQuery(String value) {
    if (value == _query) return;
    _query = value;
    _safeNotify();
  }

  /// Reloads the list from disk. Safe to call at any time; overlapping calls
  /// are merged so the newest result always wins.
  Future<void> refresh() {
    final active = _activeRefresh;
    if (active != null) {
      _refreshQueued = true;
      return active;
    }
    final future = _runRefresh();
    _activeRefresh = future.whenComplete(() => _activeRefresh = null);
    return _activeRefresh!;
  }

  Future<void> _runRefresh() async {
    do {
      _refreshQueued = false;
      _loading = true;
      _loadError = null;
      _safeNotify();
      try {
        _projects = await repository.list();
      } catch (error) {
        _loadError = error;
      } finally {
        _loading = false;
      }
    } while (_refreshQueued && !_disposed);
    _safeNotify();
  }

  /// Creates a project and refreshes the list.
  Future<Project> create(ProjectDraft draft) async {
    final project = await repository.create(draft);
    await refresh();
    return project;
  }

  /// Renames a project and refreshes the list.
  Future<Project> rename(String projectId, String newName) async {
    final project = await repository.load(projectId);
    final saved = await repository.save(project.copyWith(name: newName.trim()));
    await refresh();
    return saved;
  }

  /// Duplicates a project under [newName] and refreshes the list.
  Future<Project> duplicate(String projectId, {required String newName}) async {
    final copy = await repository.duplicate(projectId, newName: newName);
    await refresh();
    return copy;
  }

  /// Deletes a project folder and refreshes the list.
  Future<void> delete(String projectId) async {
    await repository.delete(projectId);
    _projects = _projects.where((p) => p.id != projectId).toList(growable: false);
    _safeNotify();
    await refresh();
  }

  /// Drops every project from the list after a bulk delete.
  Future<void> clearLocalState() async {
    _projects = const [];
    _safeNotify();
    await refresh();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
