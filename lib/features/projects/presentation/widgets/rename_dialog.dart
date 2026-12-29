import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Shows a dialog with one text field and returns the trimmed text, or null
/// when the user cancels. Save stays disabled while the field is empty.
Future<String?> showProjectNameDialog(
  BuildContext context, {
  required String title,
  required String fieldLabel,
  required String initialValue,
  required String emptyError,
}) {
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => _ProjectNameDialog(
      title: title,
      fieldLabel: fieldLabel,
      initialValue: initialValue,
      emptyError: emptyError,
    ),
  );
}

class _ProjectNameDialog extends StatefulWidget {
  const _ProjectNameDialog({
    required this.title,
    required this.fieldLabel,
    required this.initialValue,
    required this.emptyError,
  });

  final String title;
  final String fieldLabel;
  final String initialValue;
  final String emptyError;

  @override
  State<_ProjectNameDialog> createState() => _ProjectNameDialogState();
}

class _ProjectNameDialogState extends State<_ProjectNameDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialValue);
  bool _touched = false;

  bool get _isEmpty => _controller.text.trim().isEmpty;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final showError = _touched && _isEmpty;
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 60,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          labelText: widget.fieldLabel,
          errorText: showError ? widget.emptyError : null,
        ),
        onChanged: (_) => setState(() => _touched = true),
        onSubmitted: (_) {
          if (!_isEmpty) Navigator.of(context).pop(_controller.text.trim());
        },
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: const Color(0xFFA6A6BC)),
          child: Text(l10n.actionCancel),
        ),
        FilledButton(
          onPressed: _isEmpty ? null : () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(l10n.actionSave),
        ),
      ],
    );
  }
}
