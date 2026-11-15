import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../data/auth_repository.dart';
import '../design/brand.dart';
import '../features/auth/forgot_password_screen.dart';
import '../features/auth/sign_in_screen.dart';
import '../features/auth/splash_screen.dart';
import '../features/admin/agency_screen.dart';
import '../features/admin/my_profile_screen.dart';
import '../features/admin/approvals_screen.dart';
import '../features/admin/change_password_screen.dart';
import '../features/catalogue/masters_screen.dart';
import '../features/catalogue/pricing_screen.dart';
import '../features/catalogue/product_detail_screen.dart';
import '../features/catalogue/product_form_screen.dart';
import '../features/catalogue/products_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/shell/app_shell.dart';
import '../features/users/user_detail_screen.dart';
import '../features/users/user_form_screen.dart';
import '../features/users/users_screen.dart';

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
const _forced = '/set-password';   // a person on a temporary password sees only this screen until they choose their own

final routerProvider = Provider<GoRouter>((ref) {
  final listenable = _SessionListenable(ref);
  ref.onDispose(listenable.dispose);
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: listenable,
    redirect: (context, state) {
      final status = ref.read(sessionProvider).status;
      final at = state.matchedLocation;
      final mustChange = ref.read(sessionProvider).user?.mustChangePassword == true;
      switch (status) {
        case SessionStatus.checking:
        case SessionStatus.offline:
          return at == '/splash' ? null : (at == '/' ? '/splash' : '/splash?from=${Uri.encodeComponent(state.uri.toString())}');   // the saved session is not judged until the server has answered; remember where the person was going
        case SessionStatus.signedOut:
          return _public.contains(at) ? null : '/sign-in';
        case SessionStatus.signedIn:
          if (mustChange) return at == _forced ? null : _forced;
          if (at == _forced) return '/';
          if (at == '/splash') { final from = state.uri.queryParameters['from']; return (from != null && from.startsWith('/') && !_public.contains(from)) ? from : '/'; }
          return _public.contains(at) ? '/' : null;
      }
    },
    routes: [
      GoRoute(path: '/splash', pageBuilder: (_, s) => _page(s, const SplashScreen())),
      GoRoute(path: '/sign-in', pageBuilder: (_, s) => _page(s, const SignInScreen())),
      GoRoute(path: _forced, pageBuilder: (_, s) => _page(s, const ChangePasswordScreen(forced: true))),
      GoRoute(path: '/forgot-password', pageBuilder: (_, s) => _page(s, const ForgotPasswordScreen())),
      // Everything after sign-in lives inside the shell: sidebar on desktop, drawer on tablet and phone.
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/', pageBuilder: (_, s) => _page(s, const DashboardScreen())),
          GoRoute(path: '/products', pageBuilder: (_, s) => _page(s, const ProductsScreen())),
          GoRoute(path: '/products/new', pageBuilder: (_, s) => _page(s, const ProductFormScreen())),
          GoRoute(path: '/products/:id', pageBuilder: (_, s) => _page(s, ProductDetailScreen(id: s.pathParameters['id']!))),
          GoRoute(path: '/products/:id/edit', pageBuilder: (_, s) => _page(s, ProductFormScreen(id: s.pathParameters['id']))),
          GoRoute(path: '/categories', pageBuilder: (_, s) => _page(s, const MastersScreen(kind: 'categories'))),
          GoRoute(path: '/brands', pageBuilder: (_, s) => _page(s, const MastersScreen(kind: 'brands'))),
          GoRoute(path: '/manufacturers', pageBuilder: (_, s) => _page(s, const MastersScreen(kind: 'manufacturers'))),
          GoRoute(path: '/pricing', pageBuilder: (_, s) => _page(s, const PricingScreen())),
          GoRoute(path: '/approvals', pageBuilder: (_, s) => _page(s, const ApprovalsScreen())),
          GoRoute(path: '/agency', pageBuilder: (_, s) => _page(s, const AgencyScreen())),
          GoRoute(path: '/my-profile', pageBuilder: (_, s) => _page(s, const MyProfileScreen())),
          GoRoute(path: '/change-password', pageBuilder: (_, s) => _page(s, const ChangePasswordScreen())),
          GoRoute(path: '/users', pageBuilder: (_, s) => _page(s, const UsersScreen())),
          GoRoute(path: '/office-staff', pageBuilder: (_, s) => _page(s, const UsersScreen(role: 'OFFICE_STAFF'))),
          GoRoute(path: '/salesmen', pageBuilder: (_, s) => _page(s, const UsersScreen(role: 'SALESMAN'))),
          GoRoute(path: '/customers', pageBuilder: (_, s) => _page(s, const UsersScreen(role: 'CUSTOMER'))),
          GoRoute(path: '/users/new', pageBuilder: (_, s) => _page(s, UserFormScreen(initialRole: s.uri.queryParameters['role']))),
          GoRoute(path: '/users/:id', pageBuilder: (_, s) => _page(s, UserDetailScreen(id: s.pathParameters['id']!))),
          GoRoute(path: '/users/:id/edit', pageBuilder: (_, s) => _page(s, UserFormScreen(id: s.pathParameters['id']))),
        ],
      ),
    ],
  );
});

class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) { _sub = ref.listen(sessionProvider, (_, __) => notifyListeners()); }
  late final ProviderSubscription<SessionState> _sub;
  @override void dispose() { _sub.close(); super.dispose(); }
}
