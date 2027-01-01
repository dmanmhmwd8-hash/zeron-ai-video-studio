import 'dart:io';

import 'package:path/path.dart' as p;

/// A snapshot of how much disk space the studio uses on this device.
class StorageUsage {
  const StorageUsage({
    required this.projectsDirectoryBytes,
    required this.mediaBytes,
    required this.thumbnailBytes,
    required this.projectCount,
    required this.mediaFileCount,
    required this.thumbnailFileCount,
  });

  static const StorageUsage empty = StorageUsage(
    projectsDirectoryBytes: 0,
    mediaBytes: 0,
    thumbnailBytes: 0,
    projectCount: 0,
    mediaFileCount: 0,
    thumbnailFileCount: 0,
  );

  /// Total bytes of every file inside the projects folder.
  final int projectsDirectoryBytes;

  /// Bytes of imported media files.
  final int mediaBytes;

  /// Bytes of generated thumbnails.
  final int thumbnailBytes;

  final int projectCount;
  final int mediaFileCount;
  final int thumbnailFileCount;

  @override
  bool operator ==(Object other) =>
      other is StorageUsage &&
      other.projectsDirectoryBytes == projectsDirectoryBytes &&
      other.mediaBytes == mediaBytes &&
      other.thumbnailBytes == thumbnailBytes &&
      other.projectCount == projectCount &&
      other.mediaFileCount == mediaFileCount &&
      other.thumbnailFileCount == thumbnailFileCount;

  @override
  int get hashCode => Object.hash(
    projectsDirectoryBytes,
    mediaBytes,
    thumbnailBytes,
    projectCount,
    mediaFileCount,
    thumbnailFileCount,
  );
}

/// Owns the on-disk layout of the studio.
///
/// Everything lives under one root directory inside the app documents folder:
///
/// ```text
/// <root>/
///   projects/
///     <projectId>/
///       project.json        versioned timeline document
///       media/              imported or copied source files
///       thumbnails/         generated preview images
/// ```
///
/// Nothing is stored in a temporary or cache directory. The OS may delete
/// those at any time, and projects must survive that.
class StorageManager {
  StorageManager({required Directory baseDirectory}) : _base = baseDirectory;

  /// Creates a storage manager rooted at `<documents>/zeron_studio`.
  factory StorageManager.inAppDocuments(Directory documentsDirectory) {
    return StorageManager(
      baseDirectory: Directory(p.join(documentsDirectory.path, 'zeron_studio')),
    );
  }

  final Directory _base;

  static final RegExp _safeIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,80}$');

  /// Ids become folder names, so they must never contain path separators or
  /// `..` segments.
  static bool isSafeProjectId(String id) => _safeIdPattern.hasMatch(id);

  Directory get rootDirectory => _base;

  Directory get projectsDirectory => Directory(p.join(_base.path, 'projects'));

  Directory projectDirectory(String projectId) {
    _ensureSafeId(projectId);
    return Directory(p.join(projectsDirectory.path, projectId));
  }

  File projectFile(String projectId) =>
      File(p.join(projectDirectory(projectId).path, 'project.json'));

  Directory mediaDirectory(String projectId) =>
      Directory(p.join(projectDirectory(projectId).path, 'media'));

  Directory thumbnailsDirectory(String projectId) =>
      Directory(p.join(projectDirectory(projectId).path, 'thumbnails'));

  /// Low-resolution preview proxies for heavy sources, one per media id.
  /// Lives inside the project folder so a project stays self-contained.
  Directory proxiesDirectory(String projectId) =>
      Directory(p.join(projectDirectory(projectId).path, 'proxies'));

  /// Root of disposable derived data (preview frames, waveform peaks,
  /// temporary files). Everything here can be rebuilt or deleted at any time.
  /// Finished exports. They stay until the user deletes them.
  Directory get exportsDirectory => Directory(p.join(_base.path, 'exports'));

  /// Learned local style profile (Phase 13). Lives next to projects and
  /// exports inside the app data root; never inside a temporary folder.
  Directory get styleDirectory => Directory(p.join(_base.path, 'style'));

  File get styleProfileFile =>
      File(p.join(styleDirectory.path, 'style_profile.json'));

  Directory get cacheDirectory => Directory(p.join(_base.path, 'cache'));

  /// Disk cache for extracted preview frames and thumbnail tiles.
  Directory get previewCacheDirectory => Directory(p.join(cacheDirectory.path, 'previews'));

  /// Disk cache for computed waveform peaks (JSON).
  Directory get waveformCacheDirectory => Directory(p.join(cacheDirectory.path, 'waveforms'));

  /// Scratch folder for temporary PCM dumps and single frames.
  Directory get scratchDirectory => Directory(p.join(cacheDirectory.path, 'scratch'));

  /// Resolves a path stored in the project JSON (relative to the project
  /// folder) to an absolute path. Returns `null` for unsafe or empty paths.
  String? resolveProjectPath(String projectId, String relativePath) {
    if (relativePath.isEmpty || p.isAbsolute(relativePath)) return null;
    final projectDir = projectDirectory(projectId).path;
    final resolved = p.normalize(p.join(projectDir, relativePath));
    if (!p.isWithin(projectDir, resolved)) return null;
    return resolved;
  }

  Future<void> ensureRoot() async {
    await _base.create(recursive: true);
  }

  Future<void> ensureProjectLayout(String projectId) async {
    await ensureRoot();
    await projectDirectory(projectId).create(recursive: true);
    await mediaDirectory(projectId).create(recursive: true);
    await thumbnailsDirectory(projectId).create(recursive: true);
    await proxiesDirectory(projectId).create(recursive: true);
  }

  /// Project folder names that contain a `project.json` file.
  Future<List<String>> listProjectIds() async {
    if (!await projectsDirectory.exists()) return const [];
    final ids = <String>[];
    await for (final entity in projectsDirectory.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (!isSafeProjectId(name)) continue;
      if (await File(p.join(entity.path, 'project.json')).exists()) {
        ids.add(name);
      }
    }
    return ids;
  }

  Future<bool> projectExists(String projectId) =>
      projectFile(projectId).exists();

  /// Deletes one project folder, including all copied media and thumbnails.
  Future<void> deleteProject(String projectId) async {
    final dir = projectDirectory(projectId);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Deletes every project folder. Language and accent preferences are stored
  /// outside this root and stay untouched.
  Future<void> deleteAll() async {
    final dir = projectsDirectory;
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await ensureRoot();
  }

  /// Walks the projects folder and adds up file sizes.
  ///
  /// Pass [projectId] to measure a single project. The scan is asynchronous
  /// and never reads file contents.
  Future<StorageUsage> computeUsage({String? projectId}) async {
    final roots = <Directory>[];
    if (projectId != null) {
      if (!await projectDirectory(projectId).exists()) return StorageUsage.empty;
      roots.add(projectDirectory(projectId));
    } else {
      if (!await projectsDirectory.exists()) return StorageUsage.empty;
      await for (final entity in projectsDirectory.list(followLinks: false)) {
        if (entity is Directory) roots.add(entity);
      }
    }

    var projectCount = 0;
    var mediaBytes = 0;
    var thumbnailBytes = 0;
    var mediaFiles = 0;
    var thumbnailFiles = 0;
    var totalBytes = 0;

    for (final root in roots) {
      projectCount++;
      final mediaDir = p.join(root.path, 'media');
      final thumbsDir = p.join(root.path, 'thumbnails');
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final int size;
        try {
          size = await entity.length();
        } on FileSystemException {
          continue;
        }
        totalBytes += size;
        if (p.isWithin(mediaDir, entity.path)) {
          mediaBytes += size;
          mediaFiles++;
        } else if (p.isWithin(thumbsDir, entity.path)) {
          thumbnailBytes += size;
          thumbnailFiles++;
        }
      }
    }

    return StorageUsage(
      projectsDirectoryBytes: totalBytes,
      mediaBytes: mediaBytes,
      thumbnailBytes: thumbnailBytes,
      projectCount: projectCount,
      mediaFileCount: mediaFiles,
      thumbnailFileCount: thumbnailFiles,
    );
  }

  void _ensureSafeId(String projectId) {
    if (!isSafeProjectId(projectId)) {
      throw ArgumentError.value(projectId, 'projectId', 'Unsafe project id');
    }
  }
}
