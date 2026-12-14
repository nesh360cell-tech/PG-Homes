import 'package:material_ui/material_ui.dart';

Future<String?> showConfirmWithReasonDialog({
  required BuildContext context,
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  String cancelLabel = 'Cancel',
  String reasonLabel = 'Reason',
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _ConfirmReasonDialog(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      reasonLabel: reasonLabel,
    ),
  );
}

class _ConfirmReasonDialog extends StatefulWidget {
  const _ConfirmReasonDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.reasonLabel,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final String cancelLabel;
  final String reasonLabel;

  @override
  State<_ConfirmReasonDialog> createState() => _ConfirmReasonDialogState();
}

class _ConfirmReasonDialogState extends State<_ConfirmReasonDialog> {
  final _formKey = GlobalKey<FormState>();
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    if (_formKey.currentState?.validate() ?? false) {
      Navigator.pop(context, _controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.message),
            const SizedBox(height: 16),
            TextFormField(
              controller: _controller,
              maxLength: 500,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: widget.reasonLabel,
                alignLabelWithHint: true,
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'A reason is required'
                  : null,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(onPressed: _confirm, child: Text(widget.confirmLabel)),
      ],
    );
  }
}
