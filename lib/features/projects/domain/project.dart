import 'dart:math' as math;

import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_extensions.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Input needed to create a new project. Everything else is derived.
class ProjectDraft {
  const ProjectDraft({
    required this.name,
    required this.aspectRatio,
    required this.fps,
    required this.resolutionPreset,
  });

  final String name;
  final AspectRatioSpec aspectRatio;
  final int fps;
  final ResolutionPreset resolutionPreset;

  ProjectDraft copyWith({
    String? name,
    AspectRatioSpec? aspectRatio,
    int? fps,
    ResolutionPreset? resolutionPreset,
  }) {
    return ProjectDraft(
      name: name ?? this.name,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      fps: fps ?? this.fps,
      resolutionPreset: resolutionPreset ?? this.resolutionPreset,
    );
  }
}

/// The root object of `project.json`.
///
/// A project owns its media sources, its timeline tracks and its extension
/// block. The schema version is written and checked by `ProjectCodec`.
class Project {
  const Project({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.lastOpenedAt,
    required this.settings,
    required this.exportSettings,
    required this.mediaSources,
    required this.tracks,
    required this.extensions,
  });

  /// Maximum length of a project name in the schema.
  static const int maxNameLength = 120;

  /// Builds a fresh, empty project from a draft.
  factory Project.fromDraft({
    required String id,
    required ProjectDraft draft,
    required DateTime now,
  }) {
    final resolution = ResolutionSpec.forRatio(draft.aspectRatio, draft.resolutionPreset);
    final settings = ProjectSettings(
      aspectRatio: draft.aspectRatio,
      fps: draft.fps,
      resolution: resolution,
    );
    return Project(
      id: id,
      name: draft.name.trim(),
      createdAt: now,
      updatedAt: now,
      settings: settings,
      exportSettings: ExportSettings.defaultsFor(settings),
      mediaSources: const [],
      tracks: const [],
      extensions: const ProjectExtensions(),
    );
  }

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? lastOpenedAt;
  final ProjectSettings settings;
  final ExportSettings exportSettings;
  final List<MediaSource> mediaSources;
  final List<TimelineTrack> tracks;
  final ProjectExtensions extensions;

  /// End of the last clip on any track, in milliseconds. Zero when empty.
  int get durationMs {
    var result = 0;
    for (final track in tracks) {
      result = math.max(result, track.durationMs);
    }
    return result;
  }

  /// Sum of the sizes of all registered media files.
  int get totalMediaBytes {
    var total = 0;
    for (final media in mediaSources) {
      total += media.sizeBytes;
    }
    return total;
  }

  MediaSource? mediaById(String mediaId) {
    for (final media in mediaSources) {
      if (media.id == mediaId) return media;
    }
    return null;
  }

  /// Every clip of every track, in track order.
  Iterable<TimelineClip> get allClips sync* {
    for (final track in tracks) {
      yield* track.clips;
    }
  }

  Project copyWith({
    String? name,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? lastOpenedAt,
    bool clearLastOpenedAt = false,
    ProjectSettings? settings,
    ExportSettings? exportSettings,
    List<MediaSource>? mediaSources,
    List<TimelineTrack>? tracks,
    ProjectExtensions? extensions,
  }) {
    return Project(
      id: id,
      name: name ?? this.name,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastOpenedAt: clearLastOpenedAt ? null : (lastOpenedAt ?? this.lastOpenedAt),
      settings: settings ?? this.settings,
      exportSettings: exportSettings ?? this.exportSettings,
      mediaSources: mediaSources ?? this.mediaSources,
      tracks: tracks ?? this.tracks,
      extensions: extensions ?? this.extensions,
    );
  }

  factory Project.fromJson(JsonMap json, {String path = 'project'}) {
    final settingsRaw = JsonRead.requireMap(json, 'settings', path);
    final exportRaw = JsonRead.optionalMap(json, 'exportSettings', path);
    final mediaRaw = JsonRead.list(json, 'mediaSources', path, required: false);
    final tracksRaw = JsonRead.list(json, 'tracks', path, required: false);
    final extensionsRaw = JsonRead.optionalMap(json, 'extensions', path);

    final settings = ProjectSettings.fromJson(settingsRaw, path: '$path.settings');
    return Project(
      id: JsonRead.string(json, 'id', path),
      name: JsonRead.string(json, 'name', path),
      createdAt: JsonRead.dateTime(json, 'createdAt', path),
      updatedAt: JsonRead.dateTime(json, 'updatedAt', path),
      lastOpenedAt: JsonRead.dateTimeOrNull(json, 'lastOpenedAt', path),
      settings: settings,
      exportSettings: exportRaw.isEmpty
          ? ExportSettings.defaultsFor(settings)
          : ExportSettings.fromJson(exportRaw, path: '$path.exportSettings'),
      mediaSources: [
        for (var i = 0; i < mediaRaw.length; i++)
          MediaSource.fromJson(
            JsonRead.asMap(mediaRaw[i], '$path.mediaSources[$i]'),
            path: '$path.mediaSources[$i]',
          ),
      ],
      tracks: [
        for (var i = 0; i < tracksRaw.length; i++)
          TimelineTrack.fromJson(
            JsonRead.asMap(tracksRaw[i], '$path.tracks[$i]'),
            path: '$path.tracks[$i]',
          ),
      ],
      extensions: extensionsRaw.isEmpty
          ? const ProjectExtensions()
          : ProjectExtensions.fromJson(extensionsRaw, path: '$path.extensions'),
    );
  }

  /// Body of `project.json`. `ProjectCodec` adds `schemaVersion`.
  JsonMap toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'lastOpenedAt': lastOpenedAt?.toUtc().toIso8601String(),
    'settings': settings.toJson(),
    'exportSettings': exportSettings.toJson(),
    'mediaSources': [for (final media in mediaSources) media.toJson()],
    'tracks': [for (final track in tracks) track.toJson()],
    'extensions': extensions.toJson(),
  };
}

/// Lightweight project row for the dashboard and the library.
class ProjectSummary {
  const ProjectSummary({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.aspectRatio,
    this.resolution,
    this.fps,
    this.mediaCount = 0,
    this.durationMs = 0,
    this.totalMediaBytes = 0,
    this.thumbnailAbsolutePath,
    this.coverMediaType,
    this.isCorrupted = false,
    this.errorMessage,
  });

  /// A placeholder row for a project folder whose `project.json` cannot be
  /// read. It stays visible so the user can delete it.
  factory ProjectSummary.corrupted({
    required String id,
    required String errorMessage,
  }) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    return ProjectSummary(
      id: id,
      name: id,
      createdAt: epoch,
      updatedAt: epoch,
      isCorrupted: true,
      errorMessage: errorMessage,
    );
  }

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final AspectRatioSpec? aspectRatio;
  final ResolutionSpec? resolution;
  final int? fps;
  final int mediaCount;
  final int durationMs;
  final int totalMediaBytes;

  /// Absolute path of the first available media thumbnail, if any.
  final String? thumbnailAbsolutePath;

  /// Media type of the item shown on the cover, used to pick a placeholder
  /// icon when there is no thumbnail.
  final MediaType? coverMediaType;
  final bool isCorrupted;
  final String? errorMessage;
}
