import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../data/auth_repository.dart';
import '../../data/validators.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'my_shop_card.dart';
import 'profile_photo.dart';

/// The signed-in person's OWN account (name, phone, email): GET/PATCH /auth/me. Not the agency's business profile.
/// Role, status and permissions are shown but cannot be edited here; the server ignores nothing, it rejects unknown fields.
class MyProfileScreen extends ConsumerStatefulWidget {
  const MyProfileScreen({super.key});
  @override ConsumerState<MyProfileScreen> createState() => _MyProfileScreenState();
}

class _MyProfileScreenState extends ConsumerState<MyProfileScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _phone = TextEditingController(), _email = TextEditingController(), _pw = TextEditingController();
  AuthUser? _saved;
  bool _busy = false, _loading = true;
  String? _error, _phoneErr, _emailErr, _pwErr, _loadError;

  @override void initState() { super.initState(); _load(); }
  @override void dispose() { _name.dispose(); _phone.dispose(); _email.dispose(); _pw.dispose(); super.dispose(); }

  void _fill(AuthUser u) { _saved = u; _name.text = u.fullName; _phone.text = u.phone; _email.text = u.email ?? ''; _pw.clear(); }

  Future<void> _load() async {
    setState(() { _loading = true; _loadError = null; });
    try {
      final u = AuthUser.fromJson(await ref.read(apiProvider).map('/auth/me'));
      if (!mounted) return;
      setState(() { _fill(u); _loading = false; });
    } catch (e) {
      if (!mounted) return;
      final cached = ref.read(authUserProvider);
      setState(() { if (cached != null) _fill(cached); _loading = false; _loadError = cached == null ? failureText(e) : null; });
    }
  }

  bool get _signinChanged {
    final s = _saved; if (s == null) return false;
    return _phone.text.trim() != s.phone || _email.text.trim().toLowerCase() != (s.email ?? '').toLowerCase();
  }

  Future<void> _save() async {
    setState(() { _error = _phoneErr = _emailErr = _pwErr = null; });
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final email = _email.text.trim();
      final res = await ref.read(apiProvider).patch('/auth/me', {
        'fullName': _name.text.trim(), 'phone': _phone.text.trim(), 'email': email.isEmpty ? null : email,
        if (_pw.text.isNotEmpty) 'currentPassword': _pw.text,
      });
      final u = AuthUser.fromJson(Map<String, dynamic>.from(res as Map));
      ref.read(sessionProvider.notifier).updateUser(u);   // the header and account menu refresh from the saved result
      if (!mounted) return;
      setState(() { _fill(u); _busy = false; });
      notify(context, 'Your profile was updated.');
    } catch (e) {
      final f = ApiFailure.from(e);
      if (!mounted) return;
      setState(() {
        _busy = false;
        switch (f.code) {
          case 'WRONG_PASSWORD': case 'PASSWORD_REQUIRED': _pwErr = f.message;
          case 'PHONE_IN_USE': _phoneErr = f.message;
          case 'EMAIL_IN_USE': _emailErr = f.message;
          default: _error = f.message;
        }
      });
    }
  }

  static String _role(String r) => switch (r) { 'ADMIN' => 'Administrator', 'OFFICE_STAFF' => 'Office staff', 'SALESMAN' => 'Salesman', 'CUSTOMER' => 'Customer', _ => r };

  /// The same soft box for every field: white, rounded, a quiet line and a small icon.
  static InputDecoration _soft(InputDecoration d, IconData icon) {
    OutlineInputBorder b(Color c, [double w = 1]) => OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: c, width: w));
    return d.copyWith(filled: true, fillColor: Colors.white, prefixIcon: Icon(icon, size: 20, color: InaivoColors.inkMuted),
      border: b(InaivoColors.line), enabledBorder: b(InaivoColors.line), focusedBorder: b(InaivoColors.forest, 1.6));
  }

  @override
  Widget build(BuildContext context) {
    final body = _loading
        ? const LoadingPanel(label: 'Loading your profile')
        : _loadError != null
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_loadError!, style: const TextStyle(color: InaivoColors.brick)), const SizedBox(height: 12), OutlinedButton(onPressed: _load, child: const Text('Retry'))])
            : Form(key: _form, onChanged: () => setState(() {}), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.forestTint.withValues(alpha: .45), borderRadius: BorderRadius.circular(10)),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Icon(Icons.lock_outline, size: 18, color: InaivoColors.forest), const SizedBox(width: 10),
                    Expanded(child: Text('${_role(_saved?.role ?? '')} account. Your role and permissions are managed by an administrator.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)))])),
                const SizedBox(height: 16),
                TextFormField(key: const Key('mp-name'), controller: _name, autofillHints: const [AutofillHints.name], textCapitalization: TextCapitalization.words, decoration: _soft(deco('Full name *'), Icons.person_outline), validator: (v) => Rules.required(v, 'Enter your full name')),
                const SizedBox(height: 14),
                TextFormField(key: const Key('mp-phone'), controller: _phone, keyboardType: TextInputType.phone, maxLength: 10, autofillHints: const [AutofillHints.telephoneNumberNational], decoration: _soft(deco('Phone number *', help: '10 digits. This is also your sign-in.'), Icons.call_outlined).copyWith(errorText: _phoneErr, counterText: ''), validator: Rules.phone),
                const SizedBox(height: 14),
                TextFormField(key: const Key('mp-email'), controller: _email, keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.email], decoration: _soft(deco('Email address', help: 'Optional. You can also sign in with it.'), Icons.mail_outline).copyWith(errorText: _emailErr), validator: Rules.optionalEmail),
                if (_signinChanged) ...[
                  const SizedBox(height: 14),
                  TextFormField(key: const Key('mp-password'), controller: _pw, obscureText: true, autofillHints: const [AutofillHints.password], decoration: _soft(deco('Current password *', help: 'Needed to change your phone number or email, because they are how you sign in.'), Icons.key_outlined).copyWith(errorText: _pwErr), validator: (v) => (v == null || v.isEmpty) ? 'Enter your current password to confirm this change' : null),
                ],
                if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
                const SizedBox(height: 18),
                SizedBox(width: double.infinity, child: FilledButton(key: const Key('mp-save'), style: FilledButton.styleFrom(minimumSize: const Size(170, 48)), onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save changes'))),
              ]));
    return PageScaffold(refreshable: false, 
      title: 'My profile', subtitle: "Your own sign-in details. The agency's business details are under Agency Profile.",
      child: Align(alignment: Alignment.topLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const ProfilePhotoCard(), const SizedBox(height: 14), SectionCard(title: 'Account details', subtitle: 'What you use to sign in', icon: Icons.badge_outlined, accent: InaivoColors.forest, child: body),
        if (_saved?.role == 'CUSTOMER') ...[const SizedBox(height: 16), const MyShopCard()]]))),
    );
  }
}
