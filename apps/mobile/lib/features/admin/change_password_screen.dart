import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../data/password_policy.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';

/// POST /auth/change-password. Same rule as the web app: at least 6 characters, nothing else. Changing it signs the other devices out.
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key, this.forced = false});
  /// First sign-in with a temporary password: shown on its own, without the app menu, until the person chooses their own password.
  final bool forced;
  @override ConsumerState<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _cur = TextEditingController(), _new = TextEditingController(), _rep = TextEditingController();
  bool _busy = false, _show = false; String? _error;
  @override void dispose() { _cur.dispose(); _new.dispose(); _rep.dispose(); super.dispose(); }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).post('/auth/change-password', {'currentPassword': _cur.text, 'newPassword': _new.text});
      if (!mounted) return;
      if (widget.forced) { ref.read(sessionProvider.notifier).updateUser(AuthUser.fromJson(await ref.read(apiProvider).map('/auth/me'))); }
      if (!mounted) return;
      notify(context, 'Password changed. Your other sessions were signed out.');
      if (!widget.forced) context.go('/');
    } catch (e) { if (mounted) setState(() { _busy = false; _error = failureText(e); }); }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.forced) return _page();
    final name = ref.watch(authUserProvider)?.fullName ?? '';
    return Scaffold(body: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 12), Text('Welcome, $name', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: InaivoColors.ink)), const SizedBox(height: 6),
      const Text('Choose your own password to continue. The password you signed in with was set for you and is only temporary.', style: TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 16),
      _card(), const SizedBox(height: 8),
      TextButton(onPressed: () => ref.read(sessionProvider.notifier).signOut(), child: const Text('Sign out')),
    ]))))));
  }

  Widget _page() => PageScaffold(refreshable: false, 
    title: 'Change password', subtitle: 'Changing it signs you out of every other device.',
    child: Align(alignment: Alignment.topLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: _card())),
  );

  Widget _card() => SectionCard(child: Form(key: _form, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextFormField(controller: _cur, obscureText: !_show, autofillHints: const [AutofillHints.password], decoration: deco('Current password'), validator: (v) => (v == null || v.isEmpty) ? 'Enter your current password' : null),
      const SizedBox(height: 14),
      TextFormField(controller: _new, obscureText: !_show, autofillHints: const [AutofillHints.newPassword], decoration: deco('New password', help: 'At least $minPasswordLength characters. Do not use your phone number or email.'), validator: (v) => validateNewPassword(v ?? '')),
      const SizedBox(height: 14),
      TextFormField(controller: _rep, obscureText: !_show, decoration: deco('Repeat new password'), validator: (v) => v == _new.text ? null : 'The two passwords do not match'),
      CheckboxListTile(contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: _show, onChanged: (v) => setState(() => _show = v ?? false), title: const Text('Show passwords')),
      if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(170, 48)), onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Change password')),
    ])));
}
