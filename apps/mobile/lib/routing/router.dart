import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../data/auth_repository.dart';
import '../design/brand.dart';
import '../features/auth/forgot_password_screen.dart';
import '../features/auth/sign_in_screen.dart';
import '../features/auth/splash_screen.dart';
import '../features/home/home_screen.dart';

/// Short fade with a small upward slide; no animation at all under reduced motion. Same timing as the web route transition.
CustomTransitionPage<void> _page(GoRouterState s, Widget child) => CustomTransitionPage<void>(
  key: s.pageKey, child: child, transitionDuration: Motion.base, reverseTransitionDuration: Motion.fast,
  transitionsBuilder: (context, anim, _, c) {
    if (Motion.reduced(context)) return c;
    final curved = CurvedAnimation(parent: anim, curve: Motion.ease);
    return FadeTransition(opacity: curved, child: SlideTransition(position: Tween(begin: const Offset(0, .015), end: Offset.zero).animate(curved), child: c));
  },
);

const _public = {'/sign-in', '/forgot-password'};

final routerProvider = Provider<GoRouter>((ref) {
  final listenable = _SessionListenable(ref);
  ref.onDispose(listenable.dispose);
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: listenable,
    redirect: (context, state) {
      final status = ref.read(sessionProvider).status;
      final at = state.matchedLocation;
      switch (status) {
        case SessionStatus.checking:
        case SessionStatus.offline:
          return at == '/splash' ? null : '/splash';   // the saved session is not judged until the server has answered
        case SessionStatus.signedOut:
          return _public.contains(at) ? null : '/sign-in';
        case SessionStatus.signedIn:
          return (at == '/splash' || _public.contains(at)) ? '/' : null;
      }
    },
    routes: [
      GoRoute(path: '/splash', pageBuilder: (_, s) => _page(s, const SplashScreen())),
      GoRoute(path: '/sign-in', pageBuilder: (_, s) => _page(s, const SignInScreen())),
      GoRoute(path: '/forgot-password', pageBuilder: (_, s) => _page(s, const ForgotPasswordScreen())),
      GoRoute(path: '/', pageBuilder: (_, s) => _page(s, const HomeScreen())),
    ],
  );
});

class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) { _sub = ref.listen(sessionProvider, (_, __) => notifyListeners()); }
  late final ProviderSubscription<SessionState> _sub;
  @override void dispose() { _sub.close(); super.dispose(); }
}
