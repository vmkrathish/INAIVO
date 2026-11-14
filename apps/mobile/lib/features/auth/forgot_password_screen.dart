import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_failure.dart';
import '../../data/identifier.dart';
import '../../data/recovery_service.dart';
import '../../design/tokens.g.dart';
import 'auth_shell.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});
  @override State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _id = TextEditingController();
  String? _error; bool _busy = false; RecoveryResult? _result; ApiFailure? _failure;
  @override void dispose() { _id.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_busy) return;
    final err = validateIdentifier(_id.text);
    setState(() { _error = err; _result = null; _failure = null; });
    if (err != null) return;
    setState(() => _busy = true);
    try {
      final r = await requestPasswordRecovery(_id.text.trim());
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _failure = ApiFailure.from(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AuthShell(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text('Reset your password', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
    const SizedBox(height: 6),
    const Text('Enter the phone number or email on your account.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 14)),
    const SizedBox(height: 22),
    TextField(controller: _id, enabled: !_busy, keyboardType: TextInputType.emailAddress, textInputAction: TextInputAction.done, autocorrect: false,
      onSubmitted: (_) => _submit(), onChanged: (_) { if (_error != null) setState(() => _error = null); },
      decoration: InputDecoration(labelText: 'Phone number or email', errorText: _error, floatingLabelBehavior: FloatingLabelBehavior.always)),
    const SizedBox(height: 18),
    if (_result == RecoveryResult.notActivated) const _Notice(warn: true, child: Text.rich(TextSpan(children: [
      TextSpan(text: 'Self-service reset is not activated yet. ', style: TextStyle(fontWeight: FontWeight.w700)),
      TextSpan(text: "No reset has been done and nothing was sent. Please ask your agency's administrator to set a temporary password for you; you will choose your own at your next sign-in."),
    ]))),
    if (_result == RecoveryResult.sent) const _Notice(warn: false, child: Text('If that account exists, recovery instructions have been sent.')),
    if (_failure != null) _Notice(warn: false, error: true, child: Text(_failure!.isNetwork ? kNetworkMessage : 'Something went wrong. Please try again.')),
    FilledButton(onPressed: _busy ? null : _submit, child: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: InaivoColors.inkMuted)) : const Text('Continue')),
    const SizedBox(height: 8),
    TextButton.icon(onPressed: () => context.go('/sign-in'), icon: const Icon(Icons.chevron_left, size: 20), label: const Text('Back to sign in')),
  ]));
}

class _Notice extends StatelessWidget {
  final Widget child; final bool warn, error;
  const _Notice({required this.child, required this.warn, this.error = false});
  @override
  Widget build(BuildContext context) {
    final fg = error ? InaivoColors.brick : warn ? InaivoColors.amber : InaivoColors.forest;
    final bg = error ? InaivoColors.brickTint : warn ? InaivoColors.amberTint : InaivoColors.forestTint;
    return Semantics(liveRegion: true, child: Container(
      margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(InaivoRadius.radiusLg)),
      child: DefaultTextStyle.merge(style: TextStyle(color: fg, fontSize: 13.5), child: child),
    ));
  }
}
