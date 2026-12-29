import 'dart:convert';

import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// Thrown when a project file was written by a newer version of the app.
class ProjectSchemaVersionException implements Exception {
  ProjectSchemaVersionException({required this.found, required this.supported});

  final int found;
  final int supported;

  @override
  String toString() =>
      'ProjectSchemaVersionException: file uses schema version $found, this app supports up to $supported';
}

/// One step of a schema upgrade.
///
/// To change the schema later: bump [ProjectCodec.currentSchemaVersion] and
/// register a migration with `fromVersion = old`, `toVersion = old + 1` that
/// takes the old JSON map and returns the new one. Decoding then upgrades old
/// files automatically. Never edit a shipped migration after release.
abstract class ProjectMigration {
  const ProjectMigration();

  int get fromVersion;
  int get toVersion;

  /// Receives a deep copy of the old document (including `schemaVersion`) and
  /// returns the document in [toVersion]. The returned map's `schemaVersion`
  /// is overwritten with [toVersion].
  JsonMap migrate(JsonMap json);
}

/// Reads and writes the versioned `project.json` document.
class ProjectCodec {
  ProjectCodec({List<ProjectMigration> migrations = const []})
    : _migrations = [...migrations]..sort((a, b) => a.fromVersion.compareTo(b.fromVersion));

  /// Schema version written by this build of the app.
  static const int currentSchemaVersion = 1;

  final List<ProjectMigration> _migrations;

  /// Parses and upgrades [source], then decodes a [Project].
  ///
  /// Throws [ProjectFormatException] for damaged JSON, [ProjectSchemaVersionException]
  /// for files from a newer app version.
  Project decode(String source) {
    final dynamic raw;
    try {
      raw = jsonDecode(source);
    } on FormatException catch (error) {
      throw ProjectFormatException('Invalid JSON: ${error.message}');
    }
    if (raw is! Map<String, dynamic>) {
      throw ProjectFormatException('The project document must be a JSON object');
    }
    return decodeMap(raw);
  }

  /// Same as [decode] for an already parsed map.
  Project decodeMap(JsonMap raw) {
    final upgraded = migrateToCurrent(raw);
    return Project.fromJson(upgraded);
  }

  /// Runs the migration chain on [raw] and returns a copy at
  /// [currentSchemaVersion].
  JsonMap migrateToCurrent(JsonMap raw) {
    final versionRaw = raw['schemaVersion'];
    if (versionRaw == null) {
      throw ProjectFormatException('Missing schema version', path: 'schemaVersion');
    }
    if (versionRaw is! int) {
      throw ProjectFormatException(
        'Expected an integer, got ${versionRaw.runtimeType}',
        path: 'schemaVersion',
      );
    }
    if (versionRaw < 0) {
      throw ProjectFormatException('Schema version must not be negative', path: 'schemaVersion');
    }
    if (versionRaw > currentSchemaVersion) {
      throw ProjectSchemaVersionException(
        found: versionRaw,
        supported: currentSchemaVersion,
      );
    }

    var version = versionRaw;
    var document = deepCopyJsonMap(raw);
    while (version < currentSchemaVersion) {
      ProjectMigration? step;
      for (final migration in _migrations) {
        if (migration.fromVersion == version) {
          step = migration;
          break;
        }
      }
      if (step == null) {
        throw ProjectFormatException(
          'No migration is registered from schema version $version',
          path: 'schemaVersion',
        );
      }
      if (step.toVersion <= step.fromVersion || step.toVersion > currentSchemaVersion) {
        throw StateError(
          'Migration ${step.runtimeType} has an invalid version range '
          '(${step.fromVersion} -> ${step.toVersion})',
        );
      }
      document = deepCopyJsonMap(step.migrate(document));
      document['schemaVersion'] = step.toVersion;
      version = step.toVersion;
    }
    return document;
  }

  /// Serializes [project] as pretty-printed JSON with a trailing newline.
  String encode(Project project) {
    final map = project.toJson();
    map['schemaVersion'] = currentSchemaVersion;
    return '${const JsonEncoder.withIndent('  ').convert(map)}\n';
  }
}
