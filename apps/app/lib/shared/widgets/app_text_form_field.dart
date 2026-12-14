import 'package:material_ui/material_ui.dart';

class AppTextFormField extends StatefulWidget {
  const AppTextFormField({
    required this.label,
    this.controller,
    this.validator,
    this.initialValue,
    this.hintText,
    this.helperText,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.obscureText = false,
    this.maxLines = 1,
    this.maxLength,
    this.enabled = true,
    this.prefixIcon,
    this.suffixIcon,
    this.onChanged,
    this.onFieldSubmitted,
    this.autofillHints,
    super.key,
  }) : assert(controller == null || initialValue == null),
       assert(maxLines > 0);

  final String label;
  final TextEditingController? controller;
  final String? Function(String?)? validator;
  final String? initialValue;
  final String? hintText;
  final String? helperText;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final bool obscureText;
  final int maxLines;
  final int? maxLength;
  final bool enabled;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;
  final Iterable<String>? autofillHints;

  @override
  State<AppTextFormField> createState() => _AppTextFormFieldState();
}

class _AppTextFormFieldState extends State<AppTextFormField> {
  late bool _obscureText = widget.obscureText;

  @override
  void didUpdateWidget(covariant AppTextFormField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.obscureText != widget.obscureText) {
      _obscureText = widget.obscureText;
    }
  }

  void _toggleVisibility() {
    final controller = widget.controller;
    final selection = controller?.selection;
    setState(() {
      _obscureText = !_obscureText;
    });
    if (controller != null &&
        selection != null &&
        selection.isValid &&
        selection.end <= controller.text.length) {
      controller.selection = selection;
    }
  }

  @override
  Widget build(BuildContext context) {
    final suffixIcon = widget.obscureText
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.suffixIcon != null) widget.suffixIcon!,
              IconButton(
                tooltip: _obscureText ? 'Show password' : 'Hide password',
                onPressed: _toggleVisibility,
                icon: Icon(
                  _obscureText
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ],
          )
        : widget.suffixIcon;
    return TextFormField(
      controller: widget.controller,
      initialValue: widget.initialValue,
      validator: widget.validator,
      keyboardType: widget.keyboardType,
      textCapitalization: widget.textCapitalization,
      obscureText: _obscureText,
      maxLines: _obscureText ? 1 : widget.maxLines,
      maxLength: widget.maxLength,
      enabled: widget.enabled,
      onChanged: widget.onChanged,
      onFieldSubmitted: widget.onFieldSubmitted,
      autofillHints: widget.autofillHints,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hintText,
        helperText: widget.helperText,
        prefixIcon: widget.prefixIcon,
        suffixIcon: suffixIcon,
      ),
    );
  }
}

class AppDropdownOption<T> {
  const AppDropdownOption({required this.value, required this.label});

  final T value;
  final String label;
}

class AppDropdownFormField<T> extends StatelessWidget {
  const AppDropdownFormField({
    required this.label,
    required this.options,
    required this.onChanged,
    this.value,
    this.validator,
    this.enabled = true,
    super.key,
  });

  final String label;
  final List<AppDropdownOption<T>> options;
  final ValueChanged<T?> onChanged;
  final T? value;
  final String? Function(T?)? validator;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<T>(
      initialValue: value,
      isExpanded: true,
      items: [
        for (final option in options)
          DropdownMenuItem<T>(value: option.value, child: Text(option.label)),
      ],
      onChanged: enabled ? onChanged : null,
      validator: validator,
      decoration: InputDecoration(labelText: label),
    );
  }
}
