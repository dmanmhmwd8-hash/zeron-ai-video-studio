import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/features/desktop/application/editor_shortcuts.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Callbacks the desktop menu bar fires. Kept in one value object so the bar
/// can be tested without an editor.
class DesktopMenuActions {
  const DesktopMenuActions({
    required this.onImport,
    required this.onExport,
    required this.onUndo,
    required this.onRedo,
    required this.canUndo,
    required this.canRedo,
    required this.onSplit,
    required this.onSplitAll,
    required this.onDuplicate,
    required this.onDelete,
    required this.onLiftDelete,
    required this.onLiftDeleteEnabled,
    required this.hasSelection,
    required this.hasClips,
    required this.onTogglePlay,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onZoomReset,
    required this.onFullscreen,
    required this.onTools,
    required this.canTools,
  });

  final VoidCallback onImport;
  final VoidCallback onExport;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback onSplit;
  final VoidCallback onSplitAll;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onLiftDelete;
  final bool onLiftDeleteEnabled;
  final bool hasSelection;
  final bool hasClips;
  final VoidCallback onTogglePlay;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomReset;
  final VoidCallback onFullscreen;
  final VoidCallback onTools;
  final bool canTools;
}

/// Windows-style menu bar for the editor: File, Edit and View menus with
/// keyboard shortcut hints. Hover highlight comes from the Material menu.
class DesktopMenuBar extends StatelessWidget {
  const DesktopMenuBar({super.key, required this.actions});

  final DesktopMenuActions actions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    Widget item(String key, IconData icon, String label, EditorShortcutAction action, VoidCallback? onPressed) {
      return MenuItemButton(
        key: ValueKey('desktopMenu-$key'),
        leadingIcon: Icon(icon, size: 18),
        onPressed: onPressed,
        trailingIcon: Padding(
          padding: const EdgeInsetsDirectional.only(start: AppSpacing.md),
          child: Text(editorShortcutLabel(action), style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary)),
        ),
        child: Text(label),
      );
    }

    return Material(
      color: AppColors.surface,
      child: Container(
        height: 36,
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.outlineSoft))),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
        child: Row(
          children: [
            MenuBar(
                style: MenuStyle(
                  backgroundColor: WidgetStatePropertyAll(AppColors.surface),
                  elevation: const WidgetStatePropertyAll(0),
                  padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                ),
                children: [
                  SubmenuButton(
                    key: const ValueKey('desktopMenu-file'),
                    menuChildren: [
                      item('import', Symbols.add_rounded, l10n.editorAddMedia, EditorShortcutAction.split, actions.onImport),
                      item('export', Symbols.ios_share_rounded, l10n.exportOpen, EditorShortcutAction.export, actions.onExport),
                    ],
                    child: Text(l10n.desktopMenuFile),
                  ),
                  SubmenuButton(
                    key: const ValueKey('desktopMenu-edit'),
                    menuChildren: [
                      item('undo', Symbols.undo_rounded, l10n.editorUndo, EditorShortcutAction.undo, actions.canUndo ? actions.onUndo : null),
                      item('redo', Symbols.redo_rounded, l10n.editorRedo, EditorShortcutAction.redo, actions.canRedo ? actions.onRedo : null),
                      const Divider(height: 1),
                      item('split', Symbols.content_cut_rounded, l10n.editorSplit, EditorShortcutAction.split, actions.hasClips ? actions.onSplit : null),
                      item('splitAll', Symbols.content_cut_rounded, l10n.editorSplitAll, EditorShortcutAction.splitAll, actions.hasClips ? actions.onSplitAll : null),
                      item('duplicate', Symbols.copy_all_rounded, l10n.editorDuplicateClip, EditorShortcutAction.duplicate, actions.hasSelection ? actions.onDuplicate : null),
                      item('delete', Symbols.delete_rounded, l10n.editorDeleteClip, EditorShortcutAction.deleteRipple, actions.hasSelection ? actions.onDelete : null),
                      item('lift', Symbols.delete_sweep_rounded, l10n.editorLiftDelete, EditorShortcutAction.deleteLift, actions.onLiftDeleteEnabled ? actions.onLiftDelete : null),
                      item('tools', Symbols.auto_fix_high_rounded, l10n.editorTools, EditorShortcutAction.openTools, actions.canTools ? actions.onTools : null),
                    ],
                    child: Text(l10n.desktopMenuEdit),
                  ),
                  SubmenuButton(
                    key: const ValueKey('desktopMenu-view'),
                    menuChildren: [
                      item('play', Symbols.play_arrow_rounded, l10n.desktopMenuPlayPause, EditorShortcutAction.togglePlay, actions.onTogglePlay),
                      const Divider(height: 1),
                      item('zoomIn', Symbols.zoom_in_rounded, l10n.editorZoomIn, EditorShortcutAction.zoomIn, actions.onZoomIn),
                      item('zoomOut', Symbols.zoom_out_rounded, l10n.editorZoomOut, EditorShortcutAction.zoomOut, actions.onZoomOut),
                      item('zoomReset', Symbols.fit_screen_rounded, l10n.desktopZoomReset, EditorShortcutAction.zoomReset, actions.onZoomReset),
                      const Divider(height: 1),
                      item('fullscreen', Symbols.fullscreen_rounded, l10n.desktopFullscreen, EditorShortcutAction.fullscreen, actions.onFullscreen),
                    ],
                    child: Text(l10n.desktopMenuView),
                  ),
                ],
              ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Text(
                  l10n.desktopShortcutsHint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
