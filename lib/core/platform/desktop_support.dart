import 'dart:io';

import 'package:path/path.dart' as p;

/// True when the Windows-style desktop shell is active: a menu bar, keyboard
/// shortcuts, resizable panels and context menus.
///
/// Windows turns it on by default. Other platforms and tests keep the touch
/// layout unless they set [desktopUiOverride].
bool desktopUiOverride = false;

/// True on the desktop UI (Windows, or when a test turns the override on).
bool get isDesktopUi => Platform.isWindows || desktopUiOverride;

/// Title shown in the window title bar for a project.
String desktopWindowTitle(String projectName) {
  final name = projectName.trim();
  return name.isEmpty ? 'ZERON AI Video Studio' : '$name — ZERON AI Video Studio';
}

/// Finds a tool bundled with the desktop build.
///
/// Order: `<exe dir>/ffmpeg/<name>.exe`, then `<exe dir>/<name>.exe`, then
/// [fallback] (a PATH lookup by the process runner). [windows] only controls
/// the `.exe` suffix so the logic can be tested on any host.
String resolveDesktopTool(
  String name, {
  required String executablePath,
  required String fallback,
  bool windows = true,
  bool Function(String path)? exists,
}) {
  final exe = windows ? '$name.exe' : name;
  final dir = p.dirname(executablePath);
  final has = exists ?? (String candidate) => File(candidate).existsSync();
  for (final candidate in [p.join(dir, 'ffmpeg', exe), p.join(dir, exe)]) {
    if (has(candidate)) return candidate;
  }
  return fallback;
}

/// Path of the running executable on desktop platforms (empty elsewhere).
String currentExecutablePath() {
  if (!isDesktopPlatform) return '';
  try {
    return Platform.resolvedExecutable;
  } catch (_) {
    return '';
  }
}

/// True on Windows, Linux or macOS.
bool get isDesktopPlatform => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
