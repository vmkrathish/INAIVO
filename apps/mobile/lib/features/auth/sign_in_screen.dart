import 'package:flutter/services.dart' show TextInputFormatter, TextEditingValue;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_failure.dart';
import '../../data/auth_repository.dart';
import '../../data/google_identity.dart';
import '../../data/identifier.dart';
import '../../design/tokens.g.dart';
import '../../widgets/google_button.dart';
import '../../widgets/password_field.dart';
import 'auth_shell.dart';

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});
  @override ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _id = TextEditingController();
  final _pw = TextEditingController();
  bool _busy = false;
  String? _idError, _pwError;
  ApiFailure? _failure;
  bool _googleBusy = false;
  String? _googleNote;          // a cancelled Google window: a quiet note, not an error
  String? _googleError;

  @override void dispose() { _id.dispose(); _pw.dispose(); super.dispose(); }

  /// Shown as soon as the text can no longer become a valid phone number or email (letters or symbols), or when it is too long.
  String? get _liveError => _id.text.trim().isEmpty ? null : (RegExp(r'[^0-9@\s]').hasMatch(_id.text) || _id.text.trim().length > 10 && RegExp(r'^[0-9]+$').hasMatch(_id.text.trim()) ? validateIdentifier(_id.text) : null);

  Future<void> _submit() async {
    if (_busy) return;   // no duplicate submissions
    final idErr = validateIdentifier(_id.text);
    final pwErr = _pw.text.isEmpty ? 'Enter your password' : null;
    setState(() { _idError = idErr; _pwError = pwErr; _failure = null; });
    if (idErr != null || pwErr != null) return;
    setState(() => _busy = true);
    try {
      await ref.read(sessionProvider.notifier).signIn(_id.text.trim(), _pw.text);
      _pw.clear();   // the router now moves to the app
    } catch (e) {
      if (mounted) setState(() => _failure = ApiFailure.from(e));   // typed values stay in the form
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _google() async {
    if (_busy || _googleBusy) return;
    setState(() { _googleBusy = true; _googleNote = null; _googleError = null; _failure = null; });
    try {
      final idToken = await ref.read(googleTokenProvider)();
      await ref.read(sessionProvider.notifier).signInWithGoogle(idToken);   // the router now moves to the app
    } on GoogleSignInFailure catch (e) {
      if (mounted) setState(() { if (e.kind == GoogleFailureKind.cancelled) { _googleNote = e.message; } else { _googleError = e.message; } });
    } catch (e) {
      if (mounted) setState(() => _googleError = ApiFailure.from(e).googleMessage);
    } finally {
      if (mounted) setState(() => _googleBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _failure;
    return AuthShell(child: AutofillGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Sign in', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      const Text('Use the phone number or email your administrator registered.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 14)),
      const SizedBox(height: 22),
      TextField(controller: _id, enabled: !_busy, autofocus: false, keyboardType: TextInputType.emailAddress, textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.username], autocorrect: false,
        inputFormatters: [_TenDigitCap()],
        onChanged: (_) => setState(() => _idError = null),
        decoration: InputDecoration(labelText: 'Phone number or email', errorText: _idError ?? _liveError, floatingLabelBehavior: FloatingLabelBehavior.always)),
      const SizedBox(height: 16),
      PasswordField(controller: _pw, enabled: !_busy, errorText: _pwError, textInputAction: TextInputAction.done, onSubmitted: (_) => _submit(),
        onChanged: (_) { if (_pwError != null) setState(() => _pwError = null); }),
      Align(alignment: Alignment.centerRight, child: TextButton(onPressed: _busy ? null : () => context.push('/forgot-password'), child: const Text('Forgot password?'))),
      if (f != null) Padding(padding: const EdgeInsets.only(bottom: 14), child: _ErrorBanner(failure: f, onRetry: f.isNetwork ? _submit : null)),
      if (_googleError != null) Padding(padding: const EdgeInsets.only(bottom: 14), child: _ErrorBanner(failure: ApiFailure(FailureKind.other, _googleError!))),
      if (_googleNote != null) Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(_googleNote!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13.5))),
      FilledButton(
        onPressed: (_busy || _googleBusy || validateIdentifier(_id.text) != null) ? null : _submit,
        child: _busy ? const Row(mainAxisAlignment: MainAxisAlignment.center, children: [SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: InaivoColors.inkMuted)), SizedBox(width: 10), Text('Signing in')]) : const Text('Sign in'),
      ),
      const _OrDivider(),
      GoogleButton(onPressed: _busy ? null : _google, loading: _googleBusy),
    ])));
  }
}

/// Keeps a purely numeric entry to 10 digits; an email or anything else is left for the validator to explain.
class _TenDigitCap extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue next) =>
      RegExp(r'^[0-9]+$').hasMatch(next.text) && next.text.length > 10 ? old : next;
}

class _ErrorBanner extends StatelessWidget {
  final ApiFailure failure; final VoidCallback? onRetry;
  const _ErrorBanner({required this.failure, this.onRetry});
  @override
  Widget build(BuildContext context) => Semantics(liveRegion: true, child: Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: InaivoColors.brickTint, borderRadius: BorderRadius.circular(InaivoRadius.radiusLg), border: Border.all(color: const Color(0xFFEFC7BE))),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(failure.isNetwork ? Icons.cloud_off_outlined : Icons.error_outline, size: 18, color: InaivoColors.brick),
      const SizedBox(width: 10),
      Expanded(child: Text.rich(TextSpan(style: const TextStyle(color: InaivoColors.brick, fontSize: 13.5), children: [
        TextSpan(text: failure.signInMessage),
        if (onRetry != null) WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: const EdgeInsets.only(left: 8), child: InkWell(onTap: onRetry, child: const Text('Retry', style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600, decoration: TextDecoration.underline))))),
      ]))),
    ]),
  ));
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();
  @override
  Widget build(BuildContext context) => const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Row(children: [
    Expanded(child: Divider()), Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('or', style: TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted))), Expanded(child: Divider()),
  ]));
}
