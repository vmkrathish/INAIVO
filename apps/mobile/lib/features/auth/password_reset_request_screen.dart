import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter, LengthLimitingTextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../design/tokens.g.dart';
import 'auth_shell.dart';

const resetSubmittedMessage = 'Your password reset request has been submitted successfully. Please contact your Admin if you need further assistance.';

/// Per-field problems for the request form. At least one field is needed; a field that is given must be well formed. Same rules as the web app and the server.
({String? phone, String? email, String? form}) validateResetRequest(String phone, String email) {
  final p = phone.trim(), e = email.trim();
  if (p.isEmpty && e.isEmpty) return (phone: null, email: null, form: 'Enter your registered phone number or email address.');
  return (
    phone: p.isNotEmpty && !RegExp(r'^[0-9]{10}$').hasMatch(p) ? 'Enter a 10-digit phone number (digits only)' : null,
    email: e.isNotEmpty && !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(e) ? 'Enter a valid email address' : null,
    form: null,
  );
}

/// Public screen. The answer is always the same generic confirmation: it never says whether an account exists, and it cannot change a password.
class PasswordResetRequestScreen extends ConsumerStatefulWidget {
  const PasswordResetRequestScreen({super.key});
  @override ConsumerState<PasswordResetRequestScreen> createState() => _PasswordResetRequestScreenState();
}

class _PasswordResetRequestScreenState extends ConsumerState<PasswordResetRequestScreen> {
  final _phone = TextEditingController(), _email = TextEditingController();
  String? _phoneError, _emailError, _formError;
  bool _busy = false, _done = false;
  ApiFailure? _failure;
  @override void dispose() { _phone.dispose(); _email.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_busy) return;
    final v = validateResetRequest(_phone.text, _email.text);
    setState(() { _phoneError = v.phone; _emailError = v.email; _formError = v.form; _failure = null; });
    if (v.phone != null || v.email != null || v.form != null) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).post('/auth/password-reset-requests', {
        if (_phone.text.trim().isNotEmpty) 'phone': _phone.text.trim(),
        if (_email.text.trim().isNotEmpty) 'email': _email.text.trim(),
      });
      if (mounted) setState(() => _done = true);
    } catch (e) {
      if (mounted) setState(() => _failure = ApiFailure.from(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_done) {
      return AuthShell(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Request Password Reset', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 18),
        const AuthNotice(child: Text(resetSubmittedMessage)),
        TextButton.icon(onPressed: () => context.go('/sign-in'), icon: const Icon(Icons.chevron_left, size: 20), label: const Text('Back to sign in')),
      ]));
    }
    final f = _failure;
    return AuthShell(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Request Password Reset', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      const Text('Enter your registered phone number or email address. Your request will be sent to the Admin for verification.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 14)),
      const SizedBox(height: 22),
      TextField(controller: _phone, enabled: !_busy, keyboardType: TextInputType.number, textInputAction: TextInputAction.next, autofillHints: const [AutofillHints.telephoneNumber],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
        onChanged: (_) => setState(() { _phoneError = null; _formError = null; }),
        decoration: InputDecoration(labelText: 'Registered Phone Number', errorText: _phoneError, floatingLabelBehavior: FloatingLabelBehavior.always)),
      const SizedBox(height: 16),
      TextField(controller: _email, enabled: !_busy, keyboardType: TextInputType.emailAddress, textInputAction: TextInputAction.done, autocorrect: false, autofillHints: const [AutofillHints.email],
        onSubmitted: (_) => _submit(), onChanged: (_) => setState(() { _emailError = null; _formError = null; }),
        decoration: InputDecoration(labelText: 'Registered Email Address', helperText: 'Either one is enough.', errorText: _emailError, floatingLabelBehavior: FloatingLabelBehavior.always)),
      const SizedBox(height: 18),
      if (_formError != null) AuthNotice(error: true, child: Text(_formError!)),
      if (f != null) AuthNotice(error: true, child: Text(f.isNetwork ? kNetworkMessage : f.kind == FailureKind.rateLimited ? 'Too many requests. Please wait a few minutes and try again.' : 'Something went wrong. Please try again.')),
      FilledButton(onPressed: _busy ? null : _submit, child: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: InaivoColors.inkMuted)) : const Text('Submit Reset Request')),
      const SizedBox(height: 8),
      TextButton(onPressed: _busy ? null : () => context.push('/reset-password'), child: const Text('I have a reset code from my Admin')),
      TextButton.icon(onPressed: () => context.go('/sign-in'), icon: const Icon(Icons.chevron_left, size: 20), label: const Text('Back to sign in')),
    ]));
  }
}

/// A coloured note inside the auth card (success by default, error when asked).
class AuthNotice extends StatelessWidget {
  final Widget child; final bool error;
  const AuthNotice({super.key, required this.child, this.error = false});
  @override
  Widget build(BuildContext context) {
    final fg = error ? InaivoColors.brick : InaivoColors.forest, bg = error ? InaivoColors.brickTint : InaivoColors.forestTint;
    return Semantics(liveRegion: true, child: Container(
      margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(InaivoRadius.radiusLg)),
      child: DefaultTextStyle.merge(style: TextStyle(color: fg, fontSize: 13.5), child: child),
    ));
  }
}
