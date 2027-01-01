import 'dart:io';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/utils/atomic_file.dart';
import 'package:zeron_ai_video_studio/core/utils/id_generator.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_codec.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_validation.dart';

/// Thrown when a project id does not exist on disk.
class ProjectNotFoundException implements Exception {
  ProjectNotFoundException(this.projectId);

  final String projectId;

  @override
  String toString() => 'ProjectNotFoundException($projectId)';
}

/// Thrown when the project could not be written to disk.
class ProjectStorageException implements Exception {
  ProjectStorageException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'ProjectStorageException: $message${cause == null ? '' : ' ($cause)'}';
}

/// The project manager: create, load, save, list, delete and duplicate
/// projects. The interface keeps the UI independent from the on-disk format.
abstract interface class ProjectRepository {
  /// Creates a new project folder and writes its first `project.json`.
  Future<Project> create(ProjectDraft draft);

  /// Loads a project. Throws [ProjectNotFoundException] when it is missing.
  Future<Project> load(String projectId);

  /// Validates and writes [project] atomically. Stamps `updatedAt` with the
  /// current time and returns the saved project.
  Future<Project> save(Project project);

  /// All projects on disk, newest first. Unreadable project folders come back
  /// as corrupted summaries instead of disappearing.
  Future<List<ProjectSummary>> list();

  /// Deletes the project folder with all copied media and thumbnails.
  Future<void> delete(String projectId);

  /// Copies a project, including copied media and thumbnails, under a new id
  /// and [newName]. The copy starts with fresh timestamps.
  Future<Project> duplicate(String projectId, {required String newName});

  Future<bool> exists(String projectId);
}

/// Stores every project as `projects/<id>/project.json` plus media folders.
class JsonProjectRepository implements ProjectRepository {
  JsonProjectRepository({
    required this.storage,
    ProjectCodec? codec,
    IdGenerator? idGenerator,
    DateTime Function()? clock,
  }) : _codec = codec ?? ProjectCodec(),
       _ids = idGenerator ?? IdGenerator(),
       _clock = clock ?? DateTime.now;

  final StorageManager storage;
  final ProjectCodec _codec;
  final IdGenerator _ids;
  final DateTime Function() _clock;

  /// Exposed for tests and for later phases that extend the codec.
  ProjectCodec get codec => _codec;

  // Phase 14 caches, keyed by project id and checked against the file size and
  // modification time on every access, so a file changed outside the app is
  // still read again.
  final Map<String, ({int size, int modifiedMs, Project project})> _loadCache = {};
  final Map<String, ({int size, int modifiedMs, ProjectSummary summary})> _summaryCache = {};
  static int loadCacheHits = 0;
  static int summaryCacheHits = 0;

  Future<({int size, int modifiedMs})?> _stamp(String projectId) async {
    try {
      final stat = await storage.projectFile(projectId).stat();
      if (stat.type == FileSystemEntityType.notFound) return null;
      return (size: stat.size, modifiedMs: stat.modified.millisecondsSinceEpoch);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Project> create(ProjectDraft draft) async {
    final id = await _allocateProjectId();
    final now = _clock().toUtc();
    final project = Project.fromDraft(id: id, draft: draft, now: now);
    ensureValidProject(project);
    try {
      await storage.ensureProjectLayout(id);
      await _write(project);
    } on FileSystemException catch (error) {
      await _safeDeleteFolder(id);
      throw ProjectStorageException('Could not create the project folder', cause: error);
    }
    return project;
  }

  @override
  Future<Project> load(String projectId) async {
    final file = storage.projectFile(projectId);
    final stamp = await _stamp(projectId);
    if (stamp == null) {
      throw ProjectNotFoundException(projectId);
    }
    final cached = _loadCache[projectId];
    if (cached != null && cached.size == stamp.size && cached.modifiedMs == stamp.modifiedMs) {
      loadCacheHits++;
      return cached.project;
    }
    final String source;
    try {
      source = await file.readAsString();
    } on FileSystemException catch (error) {
      throw ProjectStorageException('Could not read the project file', cause: error);
    }
    final project = _codec.decode(source);
    _loadCache[projectId] = (size: stamp.size, modifiedMs: stamp.modifiedMs, project: project);
    return project;
  }

  @override
  Future<Project> save(Project project) async {
    final stamped = project.copyWith(updatedAt: _clock().toUtc());
    ensureValidProject(stamped);
    try {
      await storage.ensureProjectLayout(stamped.id);
      await _write(stamped);
      _loadCache.remove(stamped.id);
      _summaryCache.remove(stamped.id);
    } on FileSystemException catch (error) {
      throw ProjectStorageException('Could not write the project file', cause: error);
    }
    return stamped;
  }

  @override
  Future<List<ProjectSummary>> list() async {
    final ids = await storage.listProjectIds();
    // Phase 14: read the projects in parallel (each one was awaited in turn
    // before) and reuse the summary when the file did not change.
    final entries = await Future.wait(ids.map(_summaryForId));
    final summaries = <ProjectSummary>[for (final e in entries) e];
    summaries.sort((a, b) {
      final byDate = b.updatedAt.compareTo(a.updatedAt);
      return byDate != 0 ? byDate : a.name.compareTo(b.name);
    });
    return summaries;
  }

  Future<ProjectSummary> _summaryForId(String id) async {
    try {
      final stamp = await _stamp(id);
      if (stamp == null) {
        return ProjectSummary.corrupted(id: id, errorMessage: 'ProjectNotFoundException($id)');
      }
      final cached = _summaryCache[id];
      if (cached != null && cached.size == stamp.size && cached.modifiedMs == stamp.modifiedMs) {
        summaryCacheHits++;
        return cached.summary;
      }
      final project = await load(id);
      final summary = _summaryFor(project);
      _summaryCache[id] = (size: stamp.size, modifiedMs: stamp.modifiedMs, summary: summary);
      return summary;
    } on ProjectNotFoundException {
      return ProjectSummary.corrupted(id: id, errorMessage: 'ProjectNotFoundException($id)');
    } catch (error) {
      // Keep unreadable projects visible so the user can delete them.
      return ProjectSummary.corrupted(id: id, errorMessage: error.toString());
    }
  }

  @override
  Future<void> delete(String projectId) async {
    _loadCache.remove(projectId);
    _summaryCache.remove(projectId);
    try {
      await storage.deleteProject(projectId);
    } on FileSystemException catch (error) {
      throw ProjectStorageException('Could not delete the project folder', cause: error);
    }
  }

  @override
  Future<Project> duplicate(String projectId, {required String newName}) async {
    final source = await load(projectId);
    final newId = await _allocateProjectId();
    final now = _clock().toUtc();
    final copy = Project(
      id: newId,
      name: newName.trim(),
      createdAt: now,
      updatedAt: now,
      settings: source.settings,
      exportSettings: source.exportSettings,
      mediaSources: source.mediaSources,
      tracks: source.tracks,
      extensions: source.extensions,
    );
    ensureValidProject(copy);
    try {
      await storage.ensureProjectLayout(newId);
      await _copyDirectory(storage.mediaDirectory(projectId), storage.mediaDirectory(newId));
      await _copyDirectory(
        storage.thumbnailsDirectory(projectId),
        storage.thumbnailsDirectory(newId),
      );
      await _write(copy);
    } on FileSystemException catch (error) {
      await _safeDeleteFolder(newId);
      throw ProjectStorageException('Could not duplicate the project', cause: error);
    }
    return copy;
  }

  @override
  Future<bool> exists(String projectId) => storage.projectExists(projectId);

  Future<void> _write(Project project) {
    return AtomicFileWriter.writeString(storage.projectFile(project.id), _codec.encode(project));
  }

  Future<String> _allocateProjectId() async {
    for (var attempt = 0; attempt < 8; attempt++) {
      final id = _ids.next('p');
      if (!await storage.projectDirectory(id).exists()) return id;
    }
    throw ProjectStorageException('Could not allocate a unique project id');
  }

  ProjectSummary _summaryFor(Project project) {
    MediaSourceCover? cover;
    for (final media in project.mediaSources) {
      final thumbnail = media.thumbnailPath;
      if (thumbnail == null || thumbnail.isEmpty) continue;
      final resolved = storage.resolveProjectPath(project.id, thumbnail);
      if (resolved != null && File(resolved).existsSync()) {
        cover = MediaSourceCover(media.type, resolved);
        break;
      }
    }
    cover ??= project.mediaSources.isEmpty
        ? null
        : MediaSourceCover(project.mediaSources.first.type, null);

    return ProjectSummary(
      id: project.id,
      name: project.name,
      createdAt: project.createdAt,
      updatedAt: project.updatedAt,
      aspectRatio: project.settings.aspectRatio,
      resolution: project.settings.resolution,
      fps: project.settings.fps,
      mediaCount: project.mediaSources.length,
      durationMs: project.durationMs,
      totalMediaBytes: project.totalMediaBytes,
      thumbnailAbsolutePath: cover?.thumbnailPath,
      coverMediaType: cover?.type,
    );
  }

  Future<void> _copyDirectory(Directory source, Directory destination) async {
    if (!await source.exists()) return;
    await destination.create(recursive: true);
    await for (final entity in source.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final relative = entity.path.substring(source.path.length + 1);
      final target = File('${destination.path}${Platform.pathSeparator}$relative');
      await target.parent.create(recursive: true);
      await entity.copy(target.path);
    }
  }

  Future<void> _safeDeleteFolder(String projectId) async {
    try {
      await storage.deleteProject(projectId);
    } catch (_) {
      // Best-effort cleanup after a failed write.
    }
  }
}

/// Internal helper that pairs a cover thumbnail with its media type.
class MediaSourceCover {
  const MediaSourceCover(this.type, this.thumbnailPath);

  final MediaType type;
  final String? thumbnailPath;
}
