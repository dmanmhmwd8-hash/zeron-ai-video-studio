/// Shared JSON helpers for the project (timeline) document.
///
/// Decoding is strict: a wrong type or a missing required field throws a
/// [ProjectFormatException] that names the exact path of the problem. Failing
/// loudly is better than silently loading a damaged project.
library;

typedef JsonMap = Map<String, dynamic>;

class ProjectFormatException implements Exception {
  ProjectFormatException(this.message, {this.path});

  final String message;
  final String? path;

  String get fullMessage =>
      path == null || path!.isEmpty ? message : '$path: $message';

  @override
  String toString() => 'ProjectFormatException: $fullMessage';
}

/// Copies a value that must be plain JSON (maps, lists, strings, numbers,
/// booleans, null). Throws if the value cannot be stored in JSON.
dynamic deepCopyJson(dynamic value, {String path = r'$'}) {
  if (value == null || value is String || value is bool) return value;
  if (value is num) {
    if (value.isNaN || value.isInfinite) {
      throw ProjectFormatException(
        'Non-finite numbers are not valid JSON',
        path: path,
      );
    }
    return value;
  }
  if (value is Map) {
    final result = <String, dynamic>{};
    value.forEach((key, entry) {
      if (key is! String) {
        throw ProjectFormatException(
          'JSON object keys must be strings, got ${key.runtimeType}',
          path: path,
        );
      }
      result[key] = deepCopyJson(entry, path: '$path.$key');
    });
    return result;
  }
  if (value is List) {
    return <dynamic>[
      for (var i = 0; i < value.length; i++)
        deepCopyJson(value[i], path: '$path[$i]'),
    ];
  }
  throw ProjectFormatException(
    'Unsupported JSON value of type ${value.runtimeType}',
    path: path,
  );
}

JsonMap deepCopyJsonMap(JsonMap source, {String path = r'$'}) =>
    deepCopyJson(source, path: path) as JsonMap;

/// Typed readers with path-aware error messages.
abstract final class JsonRead {
  static JsonMap requireMap(JsonMap map, String key, String path) {
    final value = map[key];
    if (value == null) {
      throw ProjectFormatException('Missing object', path: '$path.$key');
    }
    return _asMap(value, '$path.$key');
  }

  static JsonMap optionalMap(
    JsonMap map,
    String key,
    String path, {
    JsonMap fallback = const {},
  }) {
    final value = map[key];
    if (value == null) return fallback;
    return _asMap(value, '$path.$key');
  }

  /// Casts an arbitrary decoded value to a JSON object or throws with [path].
  static JsonMap asMap(Object? value, String path) => _asMap(value, path);

  static JsonMap _asMap(Object? value, String path) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), v));
    }
    throw ProjectFormatException(
      'Expected an object, got ${value.runtimeType}',
      path: path,
    );
  }

  static List<dynamic> list(
    JsonMap map,
    String key,
    String path, {
    bool required = true,
  }) {
    final value = map[key];
    if (value == null) {
      if (required) {
        throw ProjectFormatException('Missing list', path: '$path.$key');
      }
      return const [];
    }
    if (value is List) return value;
    throw ProjectFormatException(
      'Expected a list, got ${value.runtimeType}',
      path: '$path.$key',
    );
  }

  static String string(JsonMap map, String key, String path) {
    final value = map[key];
    if (value is String) return value;
    if (value == null) {
      throw ProjectFormatException('Missing text value', path: '$path.$key');
    }
    throw ProjectFormatException(
      'Expected a string, got ${value.runtimeType}',
      path: '$path.$key',
    );
  }

  static String? stringOrNull(JsonMap map, String key, String path) {
    final value = map[key];
    if (value == null) return null;
    if (value is String) return value;
    throw ProjectFormatException(
      'Expected a string or null, got ${value.runtimeType}',
      path: '$path.$key',
    );
  }

  static int integer(
    JsonMap map,
    String key,
    String path, {
    int? fallback,
  }) {
    final value = map[key];
    if (value == null) {
      if (fallback != null) return fallback;
      throw ProjectFormatException('Missing integer', path: '$path.$key');
    }
    return _asInt(value, '$path.$key');
  }

  static int? integerOrNull(JsonMap map, String key, String path) {
    final value = map[key];
    if (value == null) return null;
    return _asInt(value, '$path.$key');
  }

  static int _asInt(Object? value, String path) {
    if (value is int) return value;
    if (value is double && value.isFinite && value == value.roundToDouble()) {
      return value.toInt();
    }
    throw ProjectFormatException(
      'Expected an integer, got ${value.runtimeType} ($value)',
      path: path,
    );
  }

  static double number(
    JsonMap map,
    String key,
    String path, {
    double? fallback,
  }) {
    final value = map[key];
    if (value == null) {
      if (fallback != null) return fallback;
      throw ProjectFormatException('Missing number', path: '$path.$key');
    }
    return _asDouble(value, '$path.$key');
  }

  static double? numberOrNull(JsonMap map, String key, String path) {
    final value = map[key];
    if (value == null) return null;
    return _asDouble(value, '$path.$key');
  }

  static double _asDouble(Object? value, String path) {
    if (value is num) {
      final result = value.toDouble();
      if (result.isFinite) return result;
    }
    throw ProjectFormatException(
      'Expected a finite number, got $value',
      path: path,
    );
  }

  static bool boolean(JsonMap map, String key, String path, {bool? fallback}) {
    final value = map[key];
    if (value is bool) return value;
    if (value == null) {
      if (fallback != null) return fallback;
      throw ProjectFormatException('Missing boolean', path: '$path.$key');
    }
    throw ProjectFormatException(
      'Expected true or false, got ${value.runtimeType}',
      path: '$path.$key',
    );
  }

  static DateTime dateTime(JsonMap map, String key, String path) {
    final raw = string(map, key, path);
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw ProjectFormatException(
        'Expected an ISO-8601 date, got "$raw"',
        path: '$path.$key',
      );
    }
    return parsed;
  }

  static DateTime? dateTimeOrNull(JsonMap map, String key, String path) {
    final raw = stringOrNull(map, key, path);
    if (raw == null) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw ProjectFormatException(
        'Expected an ISO-8601 date, got "$raw"',
        path: '$path.$key',
      );
    }
    return parsed;
  }

  /// Reads an enum stored by its Dart name.
  static T enumByName<T extends Enum>(
    List<T> values,
    String? raw,
    String path, {
    T? fallback,
  }) {
    if (raw == null) {
      if (fallback != null) return fallback;
      throw ProjectFormatException('Missing value', path: path);
    }
    for (final value in values) {
      if (value.name == raw) return value;
    }
    if (fallback != null) return fallback;
    final allowed = values.map((v) => v.name).join(', ');
    throw ProjectFormatException(
      'Unknown value "$raw". Expected one of: $allowed',
      path: path,
    );
  }

  /// Reads a free-form object that is preserved as-is (unknown extension
  /// data). Returns a deep copy with plain JSON types.
  static JsonMap custom(JsonMap map, String key, String path) {
    final value = map[key];
    if (value == null) return <String, dynamic>{};
    final copy = deepCopyJson(value, path: '$path.$key');
    if (copy is JsonMap) return copy;
    throw ProjectFormatException('Expected an object', path: '$path.$key');
  }

  /// Reads a map of typed values, for example named text styles.
  static Map<String, T> typedMap<T>(
    JsonMap map,
    String key,
    String path,
    T Function(JsonMap json, String path) decode,
  ) {
    final raw = optionalMap(map, key, path);
    final result = <String, T>{};
    raw.forEach((name, value) {
      result[name] = decode(
        _asMap(value, '$path.$key.$name'),
        '$path.$key.$name',
      );
    });
    return result;
  }
}
