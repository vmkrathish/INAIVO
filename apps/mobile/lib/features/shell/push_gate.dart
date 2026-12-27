import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../data/push.dart';
import '../../routing/router.dart';
import 'notifications.dart';

final pushMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Ties push to the session: registers this phone after sign-in, shows an alert while the app is open, and opens the right screen on tap.
class PushGate extends ConsumerStatefulWidget {
  final Widget child;
  const PushGate({super.key, required this.child});
  @override
  ConsumerState<PushGate> createState() => _PushGateState();
}

class _PushGateState extends ConsumerState<PushGate> {
  final _subs = <StreamSubscription<Object?>>[];
  String? _registeredFor;   // the person this phone was last registered for
  Map<String, dynamic>? _pending;   // tapped before the session was ready

  bool get _signedIn {
    final s = ref.read(sessionProvider);
    return s.status == SessionStatus.signedIn && s.user?.mustChangePassword != true;
  }

  @override
  void initState() {
    super.initState();
    final push = ref.read(pushProvider);
    if (push == null) return;
    _subs.add(push.opened.listen((d) { _pending = d; _openPending(); }));
    _subs.add(push.foreground.listen(_show));
    _subs.add(push.tokenChanges.listen((t) { if (_signedIn) _send(t); }));
    ref.listenManual(sessionProvider, (_, __) => _sessionChanged(), fireImmediately: true);
  }

  Future<void> _sessionChanged() async {
    if (!_signedIn) { if (ref.read(sessionProvider).status == SessionStatus.signedOut) _registeredFor = null; return; }
    _openPending();
    final user = ref.read(sessionProvider).user!.id;
    if (_registeredFor == user) return;
    _registeredFor = user;
    final token = await ref.read(pushProvider)!.register();
    if (token == null || !mounted || !_signedIn) return;
    await _send(token);
  }

  Future<void> _send(String token) async {
    try {
      await ref.read(apiProvider).post('/auth/devices', {'token': token, 'platform': 'android'});
    } catch (_) { _registeredFor = null; }   // tried again at the next session change
  }

  void _openPending() {
    final d = _pending;
    if (d == null || !_signedIn) return;
    _pending = null;
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) ref.read(routerProvider).go(pushPath(d)); });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _show(PushNote n) {
    if (!_signedIn) return;
    ref.invalidate(notificationsProvider);
    pushMessengerKey.currentState?.showSnackBar(SnackBar(
      content: Text(n.body.isEmpty ? n.title : '${n.title}\n${n.body}'),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(label: 'Open', onPressed: () { _pending = n.data; _openPending(); }),
    ));
  }

  @override
  void dispose() {
    for (final s in _subs) { s.cancel(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
