import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridge to the Windows runner channel `zeron/window`:
/// - `setTitle` sets the native window title.
/// - `dropFiles` (runner to Dart) reports files dropped onto the window.
///
/// On other platforms every call is a silent no-op, so mobile is unchanged.
class DesktopWindowChannel {
  DesktopWindowChannel._();

  static const MethodChannel _channel = MethodChannel('zeron/window');
  static bool _dropHandlerInstalled = false;
  static bool _windowsOverride = false;

  /// Files dropped onto the window, newest drop last. Cleared by the consumer.
  static final ValueNotifier<List<String>> droppedFiles = ValueNotifier<List<String>>(const []);

  /// Test hook: pretend to be on Windows for the channel guards.
  static bool get _isWindows => Platform.isWindows || _windowsOverride;

  @visibleForTesting
  static set windowsOverrideForTest(bool value) => _windowsOverride = value;

  static Future<void> setTitle(String title) async {
    if (!_isWindows) return;
    try {
      await _channel.invokeMethod<void>('setTitle', title);
    } catch (_) {
      // No native window (tests, unsupported host): the title is cosmetic.
    }
  }

  /// Windows: native Save dialog (IFileSaveDialog-free, GetSaveFileNameW).
  /// Returns the chosen path, or null when cancelled or not on Windows.
  static Future<String?> chooseSavePath({
    required String fileName,
    String extension = 'mp4',
    String label = 'Video',
  }) async {
    if (!_isWindows) return null;
    try {
      final path = await _channel.invokeMethod<String>('chooseSavePath', {
        'fileName': fileName,
        'extension': extension,
        'label': label,
      });
      return (path == null || path.trim().isEmpty) ? null : path;
    } catch (_) {
      return null;
    }
  }

  /// Installs the handler that receives dropped file paths from the runner.
  static void ensureDropHandler() {
    if (!_isWindows || _dropHandlerInstalled) return;
    _dropHandlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'dropFiles') {
        final args = call.arguments;
        if (args is List) {
          final paths = <String>[for (final entry in args) if (entry != null) '$entry'];
          if (paths.isNotEmpty) droppedFiles.value = paths;
        }
      }
      return null;
    });
  }

  /// Clears the dropped file list after it was handled.
  static void clearDropped() => droppedFiles.value = const [];

  /// Test hook: injects a drop event without a native runner.
  @visibleForTesting
  static void injectDropForTest(List<String> paths) {
    if (paths.isNotEmpty) droppedFiles.value = List.unmodifiable(paths);
  }
}
