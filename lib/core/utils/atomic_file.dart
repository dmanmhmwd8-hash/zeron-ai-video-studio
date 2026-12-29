import 'dart:convert';
import 'dart:io';

/// Writes files so that readers never see a half-written result.
///
/// The data goes to `<name>.tmp` first and is flushed to disk. A rename then
/// replaces the target in one step. If the process dies during the write, the
/// old target is still intact and only a stale `.tmp` file is left behind.
class AtomicFileWriter {
  const AtomicFileWriter._();

  static Future<void> writeString(File target, String contents) {
    return writeBytes(target, utf8.encode(contents));
  }

  static Future<void> writeBytes(File target, List<int> bytes) async {
    await target.parent.create(recursive: true);
    final temp = File('${target.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    try {
      await temp.rename(target.path);
    } on FileSystemException {
      // Some platforms refuse to rename over an existing file.
      if (await target.exists()) {
        await target.delete();
      }
      await temp.rename(target.path);
    }
  }

  /// Removes a stale temp file next to [target], if one exists.
  static Future<void> removeStaleTemp(File target) async {
    final temp = File('${target.path}.tmp');
    if (await temp.exists()) {
      await temp.delete();
    }
  }
}
