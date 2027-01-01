import 'dart:convert';
import 'dart:io';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/features/style/domain/style_profile.dart';

/// Reads, writes and deletes the single local style profile file inside the
/// app data root. No network access.
class StyleProfileStore {
  StyleProfileStore(this.storage);

  final StorageManager storage;

  File get file => storage.styleProfileFile;
  Directory get directory => storage.styleDirectory;

  bool get exists => file.existsSync();

  /// Loads the saved profile, or returns null when no profile was learned or
  /// the file cannot be parsed.
  Future<StyleProfile?> load() async {
    try {
      if (!await file.exists()) return null;
      final text = await file.readAsString();
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      return StyleProfile.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  /// Writes the profile with versioned JSON (version inside the file).
  Future<void> save(StyleProfile profile) async {
    await directory.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(profile.toJson()),
      flush: true,
    );
  }

  /// Deletes the profile file and its folder. After this call no style file
  /// remains under the app data root.
  Future<void> delete() async {
    if (await file.exists()) {
      await file.delete();
    }
    if (await directory.exists()) {
      final leftovers = await directory.list(followLinks: false).toList();
      if (leftovers.isEmpty) {
        await directory.delete();
      } else {
        for (final e in leftovers) {
          await e.delete(recursive: true);
        }
        if (await directory.exists()) await directory.delete();
      }
    }
  }

  /// Every file that currently exists under the style folder (used by tests
  /// to prove deletion).
  Future<List<String>> listFiles() async {
    if (!await directory.exists()) return const [];
    return [
      await for (final e in directory.list(recursive: true, followLinks: false))
        if (e is File) e.path,
    ];
  }
}
