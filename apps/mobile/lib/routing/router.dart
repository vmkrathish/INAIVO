import '../features/about/about_screen.dart';
import '../features/queries/queries_screen.dart';
import '../features/inventory/vehicle_day_screen.dart';
import '../features/inventory/line_sale.dart';
import '../features/inventory/load_screens.dart';
import '../features/inventory/load_form.dart';
import '../features/reports/sales_report_screen.dart';
import '../features/reports/stock_report_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../data/auth_repository.dart';
import '../design/brand.dart';
import '../features/auth/password_reset_request_screen.dart';
import '../features/legal/privacy_policy_screen.dart';
import '../features/legal/terms_screen.dart';
import '../features/auth/reset_with_code_screen.dart';
import '../features/admin/password_resets_screen.dart';
import '../features/auth/sign_in_screen.dart';
import '../features/auth/splash_screen.dart';
import '../features/admin/agency_screen.dart';
import '../features/admin/agency_card_screen.dart';
import '../features/routes/routes_screen.dart';
import '../features/admin/my_profile_screen.dart';
import '../features/admin/approvals_screen.dart';
import '../features/admin/change_password_screen.dart';
import '../features/catalogue/masters_screen.dart';
import '../features/catalogue/pricing_screen.dart';
import '../features/catalogue/product_detail_screen.dart';
import '../features/catalogue/product_form_screen.dart';
import '../features/catalogue/products_screen.dart';
import '../features/catalogue/product_master_screen.dart';
import '../features/common/common.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/inventory/vehicle_history.dart';
import '../features/inventory/ops_screens.dart';
import '../features/inventory/stock_screens.dart';
import '../features/orders/edit_order_screen.dart';
import '../features/invoices/invoice_editor_screen.dart';
import '../features/invoices/invoice_screens.dart';
import '../features/orders/orders_screens.dart';
import '../features/orders/returns_closing_screens.dart';
import '../features/deliveries/delivery_screens.dart';
import '../features/settings/settings_screen.dart';
import '../features/dispatch/dispatch_screens.dart';
import '../features/payments/payment_screens.dart';
import '../features/payments/payments_pause.dart';
import '../features/orders/sale_screen.dart';
import '../features/orders/create_bill_screen.dart';
import '../features/orders/order_workspace.dart';
import '../features/orders/discount_requests_screen.dart';
import '../features/requests/customer_request_form.dart';
import '../features/requests/requests_screens.dart';
import '../features/shell/app_shell.dart';
import '../features/common/coming_soon.dart';
import '../features/users/user_detail_screen.dart';
import '../features/users/user_form_screen.dart';
import '../features/customers/customers_screen.dart';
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

const _public = {'/sign-in', '/request-password-reset', '/reset-password'};
const _open = {'/privacy-policy', '/terms-and-conditions'};   // readable by anyone, signed in or not, and without waiting for the saved session to be checked
const _forced = '/set-password';   // a person on a temporary password sees only this screen until they choose their own

final routerProvider = Provider<GoRouter>((ref) {
  final listenable = _SessionListenable(ref);
  ref.onDispose(listenable.dispose);
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: listenable,
    onException: (context, state, router) => router.go('/'),   // an unknown address goes to the dashboard, as the web's catch-all route does
    redirect: (context, state) {
      final status = ref.read(sessionProvider).status;
      final at = state.matchedLocation;
      if (_open.contains(at)) return null;
      final mustChange = ref.read(sessionProvider).user?.mustChangePassword == true;
      switch (status) {
        case SessionStatus.checking:
        case SessionStatus.offline:
          return at == '/splash' ? null : (at == '/' ? '/splash' : '/splash?from=${Uri.encodeComponent(state.uri.toString())}');   // the saved session is not judged until the server has answered; remember where the person was going
        case SessionStatus.signedOut:
          return _public.contains(at) ? null : '/sign-in';
        case SessionStatus.signedIn:
          const legacy = {'/sales': '/create-bill', '/settings/profile': '/my-profile'};   // old addresses the web still redirects
          if (!mustChange && legacy.containsKey(at)) return legacy[at];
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
      GoRoute(path: '/request-password-reset', pageBuilder: (_, s) => _page(s, const PasswordResetRequestScreen())),
      GoRoute(path: '/reset-password', pageBuilder: (_, s) => _page(s, const ResetWithCodeScreen())),
      GoRoute(path: '/privacy-policy', pageBuilder: (_, s) => _page(s, const PrivacyPolicyScreen())),
      GoRoute(path: '/terms-and-conditions', pageBuilder: (_, s) => _page(s, const TermsScreen())),
      // Everything after sign-in lives inside the shell: sidebar on desktop, drawer on tablet and phone.
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/', pageBuilder: (_, s) => _page(s, const DashboardScreen())),
          GoRoute(path: '/products', pageBuilder: (_, s) => _page(s, const _ByRole(salesman: ProductMasterScreen(), other: ProductsScreen()))),
          GoRoute(path: '/products/new', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['product:write'], child: ProductFormScreen()))),
          // A salesman has no product detail page (React sends him back to the list).
          GoRoute(path: '/products/:id', redirect: (_, s) => ref.read(authUserProvider)?.role == 'SALESMAN' ? '/products' : null, pageBuilder: (_, s) => _page(s, ProductDetailScreen(id: s.pathParameters['id']!))),
          GoRoute(path: '/products/:id/edit', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['product:write'], child: ProductFormScreen(id: s.pathParameters['id'])))),
          GoRoute(path: '/categories', pageBuilder: (_, s) => _page(s, const Gate(hideFor: ['SALESMAN', 'CUSTOMER'], child: MastersScreen(kind: 'categories')))),
          GoRoute(path: '/brands', pageBuilder: (_, s) => _page(s, const Gate(hideFor: ['SALESMAN', 'CUSTOMER'], child: MastersScreen(kind: 'brands')))),
          GoRoute(path: '/manufacturers', pageBuilder: (_, s) => _page(s, const Gate(hideFor: ['SALESMAN', 'CUSTOMER'], child: MastersScreen(kind: 'manufacturers')))),
          GoRoute(path: '/pricing', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['product:write'], child: PricingScreen()))),
          GoRoute(path: '/discount-requests', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['discount:approve'], child: DiscountRequestsScreen()))),
          GoRoute(path: '/approvals', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['product:write'], child: ApprovalsScreen()))),
          GoRoute(path: '/password-reset-requests', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['user:reset-password'], child: PasswordResetsScreen()))),
          GoRoute(path: '/agency', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['agency:read'], child: _AgencyByRole()))),
          GoRoute(path: '/routes', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['route:read', 'route:manage'], child: RoutesScreen()))),
          GoRoute(path: '/my-profile', pageBuilder: (_, s) => _page(s, const MyProfileScreen())),
          GoRoute(path: '/about', pageBuilder: (_, s) => _page(s, const AboutScreen())),
          GoRoute(path: '/queries', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['query:read'], child: QueriesScreen()))),
          GoRoute(path: '/queries/new', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['query:raise'], child: NewQueryScreen()))),
          GoRoute(path: '/queries/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['query:read'], child: QueryDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/change-password', pageBuilder: (_, s) => _page(s, const ChangePasswordScreen())),
          GoRoute(path: '/users', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['user:create:staff'], child: UsersScreen()))),
          GoRoute(path: '/office-staff', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['user:create:staff'], child: UsersScreen(role: 'OFFICE_STAFF')))),
          GoRoute(path: '/salesmen', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['user:create:staff'], child: UsersScreen(role: 'SALESMAN')))),
          GoRoute(path: '/customers', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['user:read:customer'], hideFor: ['CUSTOMER'], child: CustomersScreen()))),
          GoRoute(path: '/customers/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['user:read:customer'], hideFor: const ['CUSTOMER'], child: CustomerDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/users/new', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['user:create:staff', 'user:create:customer'], child: UserFormScreen(initialRole: s.uri.queryParameters['role'])))),
          GoRoute(path: '/users/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['user:read:customer'], child: UserDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/users/:id/edit', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['user:update', 'user:update:customer'], child: UserFormScreen(id: s.pathParameters['id'])))),
          // Inventory
          GoRoute(path: '/inventory/stock', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['inventory:read'], child: GodownStockScreen()))),
          GoRoute(path: '/inventory/inwards', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['inventory:read'], child: InwardsScreen()))),
          GoRoute(path: '/inventory/inwards/new', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['inventory:write'], child: InwardFormScreen()))),
          GoRoute(path: '/inventory/inwards/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['inventory:read'], child: InwardDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/payments', pageBuilder: (_, s) => _page(s, const ModuleGate(module: 'Payments', perm: 'payment:read', roles: paymentRoles, paused: kPaymentsPaused, body: 'Payments is paused. Collecting, verifying and reversing payments is switched off for now, so no payment can be recorded here.', child: Gate(anyOf: ['payment:read'], child: PaymentsScreen())))),
          GoRoute(path: '/payments/:id', redirect: (_, __) => kPaymentsPaused ? '/' : null, pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['payment:read'], child: PaymentDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/settings', pageBuilder: (_, s) => _page(s, const ModuleGate(module: 'Settings', perm: 'settings:read', roles: settingsRoles, body: 'Settings is coming soon. Delivery and reminder settings are not switched on for this INAIVO server yet, so nothing can be changed here.', child: Gate(anyOf: ['settings:read'], child: SettingsScreen())))),
          GoRoute(path: '/deliveries', pageBuilder: (_, s) => _page(s, const ModuleGate(module: 'Deliveries', perm: 'delivery:read', roles: deliveryRoles, capability: deliveryReady, notReadyBody: 'Deliveries needs a database update on this INAIVO server before it can be used. Ask the administrator to apply it; nothing can be changed here until then.', body: 'Deliveries is coming soon. Recording and reviewing deliveries is not switched on for this INAIVO server yet, so nothing can be changed here.', child: Gate(anyOf: ['delivery:read'], child: DeliveriesScreen())))),
          GoRoute(path: '/deliveries/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['delivery:read'], child: DeliveryDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/dispatches', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['dispatch:read'], child: DispatchesScreen()))),
          GoRoute(path: '/dispatches/new', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['dispatch:read'], child: DispatchScreen()))),
          GoRoute(path: '/dispatches/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['dispatch:read'], child: DispatchDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/inventory/vehicles', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['inventory:read'], child: VehiclesScreen()))),
          GoRoute(path: '/inventory/vehicles/list', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['inventory:read'], child: VehicleListScreen()))),
          GoRoute(path: '/inventory/loads', redirect: (context, state) => '/inventory/vehicles'),
          GoRoute(path: '/inventory/loads/new', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['inventory:write'], child: LoadFormScreen(key: ValueKey(s.uri.toString()), vehicleId: s.uri.queryParameters['vehicle'], direction: s.uri.queryParameters['direction'])))),
          GoRoute(path: '/inventory/loads/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['inventory:read'], child: LoadDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/inventory/movements', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['inventory:read'], child: MovementsScreen()))),
          GoRoute(path: '/inventory/adjustments', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['inventory:read'], child: AdjustmentsScreen()))),
          GoRoute(path: '/reports/sales', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['payment:verify'], child: SalesReportScreen()))),
          GoRoute(path: '/inventory/reports', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['inventory:read'], child: ReportsScreen()))),
          GoRoute(path: '/vehicles/:id/history', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['inventory:read', 'stock:mine'], child: VehicleHistoryScreen(key: ValueKey('history-${s.pathParameters['id']}'), id: s.pathParameters['id']!)))),
          GoRoute(path: '/line-sale', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['sale:line'], child: LineSaleScreen(key: ValueKey('line-sale-${s.uri.queryParameters['vehicle']}'), vehicleId: s.uri.queryParameters['vehicle'])))),
          GoRoute(path: '/line-bill/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['sale:line', 'closing:review'], child: LineBillScreen(s.pathParameters['id']!)))),
          GoRoute(path: '/my-stock', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['stock:mine'], child: MyStockScreen()))),
          // Business operations
          GoRoute(path: '/create-bill', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['order:place', 'order:create'], child: CreateBillScreen(customerId: s.uri.queryParameters['customer'], customerQuery: s.uri.queryParameters['q'])))),
          GoRoute(path: '/shop', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['order:place'], child: ShopScreen()))),   // the customer's own Shop
          GoRoute(path: '/orders', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['order:read'], child: OrdersScreen()))),
          GoRoute(path: '/orders/new', redirect: (_, __) => '/create-bill', pageBuilder: (_, s) => _page(s, const SizedBox.shrink())),
          GoRoute(path: '/orders/:id/edit', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['order:manage'], child: EditOrderScreen(key: ValueKey('edit-${s.pathParameters['id']}'), id: s.pathParameters['id']!)))),
          GoRoute(path: '/orders/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['order:read'], child: OrderDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/sales/new', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['sale:direct'], child: SaleScreen()))),
          GoRoute(path: '/customer-requests', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['request:customer:create', 'request:review'], child: CustomerRequestsScreen()))),
          GoRoute(path: '/customer-requests/new', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['request:customer:create'], child: CustomerRequestFormScreen()))),
          GoRoute(path: '/customer-requests/:id/edit', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['request:customer:create'], child: CustomerRequestFormScreen(id: s.pathParameters['id'])))),
          GoRoute(path: '/customer-requests/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['request:customer:create', 'request:review'], child: CustomerRequestDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/invoices', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['invoice:read'], child: InvoicesScreen()))),
          GoRoute(path: '/invoices/new', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['invoice:manage'], child: InvoiceEditorScreen()))),
          GoRoute(path: '/invoices/:id', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['invoice:read'], child: InvoiceDetailScreen(id: s.pathParameters['id']!)))),
          GoRoute(path: '/invoices/:id/edit', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['invoice:manage'], child: InvoiceEditorScreen(id: s.pathParameters['id'])))),
          GoRoute(path: '/returns', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['return:read', 'return:inspect'], child: ReturnsScreen(presetOrder: s.uri.queryParameters['order'])))),
          GoRoute(path: '/closing', pageBuilder: (_, s) => _page(s, const Gate(anyOf: ['closing:read'], child: ClosingScreen()))),
          GoRoute(path: '/closing/vehicle-day', pageBuilder: (_, s) => _page(s, Gate(anyOf: const ['closing:review'], child: VehicleDayScreen(key: ValueKey(s.uri.toString()), vehicleId: s.uri.queryParameters['vehicle'])))),
        ],
      ),
    ],
  );
});

/// The products page differs by role, as on the web: a salesman sees the read-only product master.
class _ByRole extends ConsumerWidget {
  final Widget salesman, other;
  const _ByRole({required this.salesman, required this.other});
  @override Widget build(BuildContext context, WidgetRef ref) => ref.watch(authUserProvider)?.role == 'SALESMAN' ? salesman : other;
}

class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) { _sub = ref.listen(sessionProvider, (_, __) => notifyListeners()); }
  late final ProviderSubscription<SessionState> _sub;
  @override void dispose() { _sub.close(); super.dispose(); }
}

/// The administrator edits the agency profile; everyone else sees the read-only agency card.
class _AgencyByRole extends ConsumerWidget {
  const _AgencyByRole();
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(authUserProvider)?.can('agency:write') ?? false ? const AgencyScreen() : const AgencyCardScreen();
}
