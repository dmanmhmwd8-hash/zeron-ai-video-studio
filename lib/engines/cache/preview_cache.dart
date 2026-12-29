import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// A disk cache for small derived files (preview frames, thumbnail tiles,
/// waveform JSON) keyed by a string such as `frame|<source>|<time>|<size>`.
///
/// Least-recently-used eviction: reading a key touches the file's
/// modification time, and a write that pushes the folder above [maxBytes]
/// deletes the oldest files until the folder fits again. All file system
/// work is asynchronous.
class PreviewCache {
  PreviewCache({
    required this.directory,
    this.maxBytes = 64 * 1024 * 1024,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Directory directory;

  /// Upper size limit of the cache folder in bytes.
  final int maxBytes;
  final DateTime Function() _clock;

  Future<void> _queue = Future<void>.value();

  /// File name for [key]: a SHA-1 of the key, so keys with paths and colons
  /// are safe on every file system.
  static String fileNameForKey(String key) => '${sha1.convert(utf8.encode(key))}.bin';

  File _fileFor(String key) => File(p.join(directory.path, fileNameForKey(key)));

  Future<void> _enqueue(Future<void> Function() task) {
    final next = _queue.then((_) => task());
    _queue = next.catchError((_) {});
    return next;
  }

  /// Returns the cached bytes for [key], or null when missing. A hit marks
  /// the entry as recently used.
  Future<Uint8List?> get(String key) async {
    final file = _fileFor(key);
    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      // Touch for LRU ordering; failure to update the timestamp is harmless.
      try {
        await file.setLastModified(_clock());
      } catch (_) {}
      return bytes;
    } on FileSystemException {
      return null;
    }
  }

  /// Stores [bytes] under [key] and evicts the least recently used entries
  /// when the cache exceeds [maxBytes].
  ///
  /// Entries larger than 90% of [maxBytes] are not stored: they would evict
  /// the whole cache and fit poorly.
  Future<void> put(String key, List<int> bytes) {
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    if (data.length > maxBytes * 0.9) return Future<void>.value();
    return _enqueue(() async {
      try {
        if (!await directory.exists()) await directory.create(recursive: true);
        final file = _fileFor(key);
        final temp = File('${file.path}.tmp');
        await temp.writeAsBytes(data, flush: false);
        await temp.rename(file.path);
        await file.setLastModified(_clock());
        await _evict();
      } on FileSystemException {
        // Caching is best effort; the caller still has the data.
      }
    });
  }

  /// Removes the entry for [key] if it exists.
  Future<void> remove(String key) {
    return _enqueue(() async {
      try {
        final file = _fileFor(key);
        if (await file.exists()) await file.delete();
      } on FileSystemException {
        // Ignore.
      }
    });
  }

  Future<void> _evict() async {
    final entries = <({File file, int size, DateTime modified})>[];
    var total = 0;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      if (entity.path.endsWith('.tmp')) {
        try {
          await entity.delete();
        } catch (_) {}
        continue;
      }
      try {
        final stat = await entity.stat();
        entries.add((file: entity, size: stat.size, modified: stat.modified));
        total += stat.size;
      } on FileSystemException {
        continue;
      }
    }
    if (total <= maxBytes) return;
    entries.sort((a, b) => a.modified.compareTo(b.modified));
    final target = (maxBytes * 0.9).round();
    for (final entry in entries) {
      if (total <= target) break;
      try {
        await entry.file.delete();
        total -= entry.size;
      } on FileSystemException {
        continue;
      }
    }
  }

  /// Total bytes currently stored.
  Future<int> sizeBytes() async {
    if (!await directory.exists()) return 0;
    var total = 0;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } on FileSystemException {
          continue;
        }
      }
    }
    return total;
  }

  /// Number of cached entries.
  Future<int> entryCount() async {
    if (!await directory.exists()) return 0;
    var count = 0;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File && !entity.path.endsWith('.tmp')) count++;
    }
    return count;
  }

  /// Deletes everything in the cache folder.
  Future<void> clear() {
    return _enqueue(() async {
      try {
        if (await directory.exists()) await directory.delete(recursive: true);
      } on FileSystemException {
        // Ignore.
      }
    });
  }
}
