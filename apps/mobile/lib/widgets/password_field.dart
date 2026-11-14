import 'package:flutter/material.dart';

/// Password input with an eye toggle inside the field. Masked by default; the toggle is a real button (focusable, labelled, tooltip). The value is never logged.
class PasswordField extends StatefulWidget {
  final TextEditingController controller;
  final String label; final String? errorText; final bool enabled;
  final ValueChanged<String>? onChanged, onSubmitted; final TextInputAction? textInputAction;
  const PasswordField({super.key, required this.controller, this.label = 'Password', this.errorText, this.enabled = true, this.onChanged, this.onSubmitted, this.textInputAction});
  @override State<PasswordField> createState() => _PasswordFieldState();
}
class _PasswordFieldState extends State<PasswordField> {
  bool _shown = false;
  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller, enabled: widget.enabled, obscureText: !_shown, autocorrect: false, enableSuggestions: false,
    autofillHints: const [AutofillHints.password], textInputAction: widget.textInputAction, onChanged: widget.onChanged, onSubmitted: widget.onSubmitted,
    decoration: InputDecoration(
      labelText: widget.label, errorText: widget.errorText, floatingLabelBehavior: FloatingLabelBehavior.always,
      suffixIcon: IconButton(
        key: const Key('password-toggle'),
        tooltip: _shown ? 'Hide password' : 'Show password',
        icon: Icon(_shown ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
        onPressed: () => setState(() => _shown = !_shown),
      ),
    ),
  );
}
