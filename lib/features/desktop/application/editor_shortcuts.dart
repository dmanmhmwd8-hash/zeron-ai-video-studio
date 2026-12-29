import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keyboard commands of the desktop editor. Pure data so the mapping can be
/// unit tested without a widget tree.
enum EditorShortcutAction {
  split,
  splitAll,
  duplicate,
  deleteRipple,
  deleteLift,
  undo,
  redo,
  togglePlay,
  zoomIn,
  zoomOut,
  zoomReset,
  export,
  openTools,
  fullscreen,
}

/// Maps a key press to an editor action.
///
/// Undo/redo: Ctrl+Z, Ctrl+Shift+Z, Ctrl+Y. Split: Ctrl+K or Ctrl+B.
/// Split all: Ctrl+Shift+K. Duplicate: Ctrl+D. Delete: Delete/Backspace.
/// Delete and leave gap: Shift+Delete. Play/pause: Space.
/// Zoom: Ctrl+= / Ctrl+- / Ctrl+0. Export: Ctrl+E. Clip tools: Ctrl+T.
/// Full screen: F11.
EditorShortcutAction? editorShortcutFor(
  LogicalKeyboardKey key, {
  bool control = false,
  bool shift = false,
  bool alt = false,
}) {
  if (alt) return null;
  if (control) {
    if (key == LogicalKeyboardKey.keyZ) return shift ? EditorShortcutAction.redo : EditorShortcutAction.undo;
    if (key == LogicalKeyboardKey.keyY) return EditorShortcutAction.redo;
    if (key == LogicalKeyboardKey.keyK || key == LogicalKeyboardKey.keyB) {
      return shift ? EditorShortcutAction.splitAll : EditorShortcutAction.split;
    }
    if (key == LogicalKeyboardKey.keyD) return EditorShortcutAction.duplicate;
    if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.numpadAdd || key == LogicalKeyboardKey.add) {
      return EditorShortcutAction.zoomIn;
    }
    if (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract) {
      return EditorShortcutAction.zoomOut;
    }
    if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
      return EditorShortcutAction.zoomReset;
    }
    if (key == LogicalKeyboardKey.keyE) return EditorShortcutAction.export;
    if (key == LogicalKeyboardKey.keyT) return EditorShortcutAction.openTools;
    return null;
  }
  if (key == LogicalKeyboardKey.space) return EditorShortcutAction.togglePlay;
  if (key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) {
    return shift ? EditorShortcutAction.deleteLift : EditorShortcutAction.deleteRipple;
  }
  if (key == LogicalKeyboardKey.f11) return EditorShortcutAction.fullscreen;
  return null;
}

/// The shortcut activators to register with `CallbackShortcuts`, mapped to the
/// action they trigger.
Map<ShortcutActivator, EditorShortcutAction> editorShortcutActivators() {
  final map = <ShortcutActivator, EditorShortcutAction>{};
  void add(LogicalKeyboardKey key, EditorShortcutAction action, {bool control = false, bool shift = false}) {
    map[SingleActivator(key, control: control, shift: shift)] = action;
  }

  // Single keys.
  add(LogicalKeyboardKey.space, EditorShortcutAction.togglePlay);
  add(LogicalKeyboardKey.delete, EditorShortcutAction.deleteRipple);
  add(LogicalKeyboardKey.backspace, EditorShortcutAction.deleteRipple);
  add(LogicalKeyboardKey.delete, EditorShortcutAction.deleteLift, shift: true);
  add(LogicalKeyboardKey.f11, EditorShortcutAction.fullscreen);
  // Control combinations.
  add(LogicalKeyboardKey.keyZ, EditorShortcutAction.undo, control: true);
  add(LogicalKeyboardKey.keyZ, EditorShortcutAction.redo, control: true, shift: true);
  add(LogicalKeyboardKey.keyY, EditorShortcutAction.redo, control: true);
  add(LogicalKeyboardKey.keyK, EditorShortcutAction.split, control: true);
  add(LogicalKeyboardKey.keyB, EditorShortcutAction.split, control: true);
  add(LogicalKeyboardKey.keyK, EditorShortcutAction.splitAll, control: true, shift: true);
  add(LogicalKeyboardKey.keyD, EditorShortcutAction.duplicate, control: true);
  add(LogicalKeyboardKey.equal, EditorShortcutAction.zoomIn, control: true);
  add(LogicalKeyboardKey.numpadAdd, EditorShortcutAction.zoomIn, control: true);
  add(LogicalKeyboardKey.add, EditorShortcutAction.zoomIn, control: true);
  add(LogicalKeyboardKey.minus, EditorShortcutAction.zoomOut, control: true);
  add(LogicalKeyboardKey.numpadSubtract, EditorShortcutAction.zoomOut, control: true);
  add(LogicalKeyboardKey.digit0, EditorShortcutAction.zoomReset, control: true);
  add(LogicalKeyboardKey.numpad0, EditorShortcutAction.zoomReset, control: true);
  add(LogicalKeyboardKey.keyE, EditorShortcutAction.export, control: true);
  add(LogicalKeyboardKey.keyT, EditorShortcutAction.openTools, control: true);
  return map;
}

/// Human-readable shortcut label for menus (English keys, platform neutral).
String editorShortcutLabel(EditorShortcutAction action) => switch (action) {
  EditorShortcutAction.split => 'Ctrl+K',
  EditorShortcutAction.splitAll => 'Ctrl+Shift+K',
  EditorShortcutAction.duplicate => 'Ctrl+D',
  EditorShortcutAction.deleteRipple => 'Delete',
  EditorShortcutAction.deleteLift => 'Shift+Delete',
  EditorShortcutAction.undo => 'Ctrl+Z',
  EditorShortcutAction.redo => 'Ctrl+Shift+Z',
  EditorShortcutAction.togglePlay => 'Space',
  EditorShortcutAction.zoomIn => 'Ctrl+=',
  EditorShortcutAction.zoomOut => 'Ctrl+-',
  EditorShortcutAction.zoomReset => 'Ctrl+0',
  EditorShortcutAction.export => 'Ctrl+E',
  EditorShortcutAction.openTools => 'Ctrl+T',
  EditorShortcutAction.fullscreen => 'F11',
};
