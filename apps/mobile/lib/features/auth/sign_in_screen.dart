import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});
  @override ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  final _pw = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    setState(() { _busy = true; _error = null; });
    try {
      final user = await ref.read(authRepoProvider).signIn(_email.text.trim(), _pw.text);
      ref.read(authUserProvider.notifier).state = user;
      if (mounted) context.go('/');
    } catch (e) {
      setState(() => _error = 'Could not sign in. Check your email and password.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(InaivoSpacing.space6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('INAIVO', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, letterSpacing: 0.5, color: InaivoColors.forest)),
                  const SizedBox(height: 8),
                  const Text('Trade Smarter. Grow Together.', style: TextStyle(color: InaivoColors.inkMuted)),
                  const SizedBox(height: 32),
                  TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Phone number or email')),
                  const SizedBox(height: 16),
                  TextField(controller: _pw, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
                  if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
                  const SizedBox(height: 24),
                  FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Signing in…' : 'Sign in')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
