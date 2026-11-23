import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../data/identifier.dart';
import '../../design/tokens.g.dart';
import '../../widgets/password_field.dart';
import 'auth_shell.dart';
import 'password_reset_request_screen.dart' show AuthNotice;

/// The person enters the one-time code their Admin gave them (after approving the request) and chooses their OWN new password.
class ResetWithCodeScreen extends ConsumerStatefulWidget {
  const ResetWithCodeScreen({super.key});
  @override ConsumerState<ResetWithCodeScreen> createState() => _ResetWithCodeScreenState();
}

class _ResetWithCodeScreenState extends ConsumerState<ResetWithCodeScreen> {
  final _id = TextEditingController(), _code = TextEditingController(), _pw = TextEditingController(), _pw2 = TextEditingController();
  String? _idErr, _codeErr, _pwErr, _pw2Err;
  bool _busy = false, _done = false;
  ApiFailure? _failure;
  @override void dispose() { _id.dispose(); _code.dispose(); _pw.dispose(); _pw2.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_busy) return;
    final idErr = validateIdentifier(_id.text);
    final codeErr = _code.text.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').length < 6 ? 'Enter the reset code from your Admin' : null;
    final pwErr = _pw.text.length < 6 ? 'Use at least 6 characters' : null;
    final pw2Err = _pw2.text != _pw.text ? 'The two passwords do not match' : null;
    setState(() { _idErr = idErr; _codeErr = codeErr; _pwErr = pwErr; _pw2Err = pw2Err; _failure = null; });
    if (idErr != null || codeErr != null || pwErr != null || pw2Err != null) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).post('/auth/password-reset/complete', {'identifier': _id.text.trim(), 'code': _code.text.trim(), 'newPassword': _pw.text});
      _pw.clear(); _pw2.clear();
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
        Text('Password changed', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 18),
        const AuthNotice(child: Text('Your password has been changed. Sign in with your new password.')),
        FilledButton(onPressed: () => context.go('/sign-in'), child: const Text('Go to sign in')),
      ]));
    }
    final f = _failure;
    return AuthShell(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Set a new password', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      const Text('Enter the reset code your Admin gave you, then choose your own new password. The code works once and expires after 30 minutes.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 14)),
      const SizedBox(height: 22),
      TextField(controller: _id, enabled: !_busy, keyboardType: TextInputType.emailAddress, textInputAction: TextInputAction.next, autocorrect: false, onChanged: (_) => setState(() => _idErr = null),
        decoration: InputDecoration(labelText: 'Phone number or email', errorText: _idErr, floatingLabelBehavior: FloatingLabelBehavior.always)),
      const SizedBox(height: 16),
      TextField(controller: _code, enabled: !_busy, textCapitalization: TextCapitalization.characters, textInputAction: TextInputAction.next, autocorrect: false, enableSuggestions: false, onChanged: (_) => setState(() => _codeErr = null),
        decoration: InputDecoration(labelText: 'Reset code', errorText: _codeErr, floatingLabelBehavior: FloatingLabelBehavior.always)),
      const SizedBox(height: 16),
      PasswordField(controller: _pw, label: 'New password', enabled: !_busy, errorText: _pwErr, textInputAction: TextInputAction.next, onChanged: (_) { if (_pwErr != null) setState(() => _pwErr = null); }),
      const SizedBox(height: 16),
      PasswordField(controller: _pw2, label: 'Confirm new password', enabled: !_busy, errorText: _pw2Err, textInputAction: TextInputAction.done, onSubmitted: (_) => _submit(), onChanged: (_) { if (_pw2Err != null) setState(() => _pw2Err = null); }),
      const SizedBox(height: 18),
      if (f != null) AuthNotice(error: true, child: Text(f.isNetwork ? kNetworkMessage : f.message)),
      FilledButton(onPressed: _busy ? null : _submit, child: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: InaivoColors.inkMuted)) : const Text('Change password')),
      const SizedBox(height: 8),
      TextButton.icon(onPressed: () => context.go('/sign-in'), icon: const Icon(Icons.chevron_left, size: 20), label: const Text('Back to sign in')),
    ]));
  }
}
