import 'dart:math';

/// Generates unique, filesystem-safe identifiers.
///
/// Ids look like `p_m4k2v9x1a3f9c2e1`. The timestamp keeps them sortable by
/// creation time and the random suffix makes collisions negligible, even when
/// several ids are created in the same microsecond.
class IdGenerator {
  IdGenerator({Random? random}) : _random = random ?? Random.secure();

  final Random _random;

  /// Returns a new id with [prefix], for example `p` for projects or `m` for
  /// media sources.
  String next(String prefix) =>
      '${_normalizePrefix(prefix)}_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${randomHex(8)}';

  /// Returns [length] lowercase hexadecimal characters.
  String randomHex(int length) {
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(_random.nextInt(16).toRadixString(16));
    }
    return buffer.toString();
  }

  static String _normalizePrefix(String prefix) {
    final cleaned = prefix.replaceAll(RegExp('[^a-zA-Z0-9]'), '');
    return cleaned.isEmpty ? 'id' : cleaned;
  }
}
