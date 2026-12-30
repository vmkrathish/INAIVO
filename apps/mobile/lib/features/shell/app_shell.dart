import 'agency_logo_preview.dart';
import 'notifications.dart';
import '../payments/payments_pause.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../queries/queries_screen.dart' show queriesProvider;
import '../../design/brand.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../admin/password_resets_screen.dart' show passwordResetCountProvider;
import '../catalogue/catalogue_api.dart' show StoredImage;
import '../common/coming_soon.dart';
import 'back_handler.dart';

enum NavBadge { approvals, customerRequests, passwordResets, queries }

class NavItem {
  final String label; final IconData icon; final String? path, perm; final List<String> anyOf, hideFor, soonFor; final NavBadge? badge; final bool paused;
  const NavItem(this.label, this.icon, {this.path, this.perm, this.anyOf = const [], this.hideFor = const [], this.soonFor = const [], this.badge, this.paused = false});   // no path = under development, shown greyed like the web app
  /// The same visibility rule as the web sidebar: a permission, any of several, and roles it is hidden from. The server enforces the real rule.
  bool _allowed(AuthUser u) => (perm == null || u.can(perm!)) && (anyOf.isEmpty || anyOf.any(u.can)) && !hideFor.contains(u.role);
  /// Roles in [soonFor] always see the entry; when the server does not grant it (or it is paused) the entry is marked SOON and opens a Coming Soon page.
  /// The label this person sees: a customer's Orders entry is "My Orders".
  String labelFor(AuthUser? u) => path == '/orders' && u?.role == 'CUSTOMER' ? 'My Orders' : label;
  bool visibleTo(AuthUser? u) => u != null && (_allowed(u) || soonFor.contains(u.role));
  bool comingSoon(AuthUser? u) => path == null || paused || (u != null && soonFor.contains(u.role) && !_allowed(u));
}
class NavGroup { final String title; final Color color; final List<NavItem> items; const NavGroup(this.title, this.color, this.items); }

/// The menu is grouped by the job being done, and each group has its own soft colour. Same groups, order, labels, colours and permission rules
/// as the web sidebar (apps/web/src/features/layout/Layout.tsx). Every entry has its own icon.
const navGroups = <NavGroup>[
  NavGroup('Home', Color(0xFFB7E07A), [NavItem('Dashboard', Icons.space_dashboard_outlined, path: '/')]),
  NavGroup('Orders & Bills', Color(0xFF86D9A6), [
    NavItem('Create Bill', Icons.post_add, path: '/create-bill', perm: 'order:create'),   // staff and salesmen: it submits an order for a customer;
    NavItem('Shop', Icons.storefront_outlined, path: '/shop', perm: 'order:place'),   // the customer's own storefront (customers never see Create Bill); a manual invoice starts from Invoices
    NavItem('Orders', Icons.shopping_cart_outlined, path: '/orders', perm: 'order:read'), NavItem('Invoices', Icons.receipt_long_outlined, path: '/invoices', perm: 'invoice:read'),
    NavItem('Returns', Icons.assignment_return_outlined, path: '/returns', anyOf: ['return:read', 'return:inspect'])]),
  NavGroup('Money', Color(0xFFF4CF77), [
    NavItem('Payments', Icons.account_balance_wallet_outlined, path: '/payments', perm: 'payment:read', soonFor: paymentRoles, paused: kPaymentsPaused),
    NavItem('Daily Closing', Icons.event_available_outlined, path: '/closing', perm: 'closing:read'),
    NavItem('Sales Report', Icons.bar_chart, path: '/reports/sales', perm: 'payment:verify', hideFor: ['SALESMAN', 'CUSTOMER'])]),
  NavGroup('Delivery', Color(0xFF8EC7F4), [
    NavItem('Routes', Icons.route_outlined, path: '/routes', anyOf: ['route:read', 'route:manage']),
    NavItem('Route Dispatches', Icons.send_outlined, path: '/dispatches', perm: 'dispatch:read'),
    NavItem('Vehicles & Loading', Icons.airport_shuttle_outlined, path: '/inventory/vehicles', perm: 'inventory:read'),
    NavItem('Deliveries', Icons.local_shipping_outlined, path: '/deliveries', perm: 'delivery:read', soonFor: deliveryRoles)]),
  NavGroup('Stock', Color(0xFFF0AC85), [
    NavItem('My Stock', Icons.shopping_bag_outlined, path: '/my-stock', perm: 'stock:mine'),
    NavItem('Godown Stock', Icons.warehouse_outlined, path: '/inventory/stock', perm: 'inventory:read'), NavItem('Stock Inward', Icons.move_to_inbox_outlined, path: '/inventory/inwards', perm: 'inventory:read'),
    NavItem('Stock Movements', Icons.swap_horiz, path: '/inventory/movements', perm: 'inventory:read'),
    NavItem('Damage & Adjustments', Icons.report_problem_outlined, path: '/inventory/adjustments', perm: 'inventory:read'), NavItem('Stock Reports', Icons.pie_chart_outline, path: '/inventory/reports', perm: 'inventory:read')]),
  NavGroup('Products', Color(0xFFC5B3F5), [NavItem('Products', Icons.inventory_2_outlined, path: '/products'), NavItem('Categories', Icons.category_outlined, path: '/categories', hideFor: ['SALESMAN', 'CUSTOMER']),
    NavItem('Brands', Icons.workspace_premium_outlined, path: '/brands', hideFor: ['SALESMAN', 'CUSTOMER']), NavItem('Manufacturers', Icons.factory_outlined, path: '/manufacturers', hideFor: ['SALESMAN', 'CUSTOMER']),
    NavItem('Pricing', Icons.currency_rupee, path: '/pricing', perm: 'product:write')]),
  NavGroup('People', Color(0xFFF3AFC8), [
    // Administrators reach every account type through Users; office staff and salesmen cannot open Users, so they keep the Customers page.
    NavItem('Customers', Icons.store_mall_directory_outlined, path: '/customers', perm: 'user:read:customer'), NavItem('Users', Icons.groups_outlined, path: '/users', perm: 'user:create:staff'),
    NavItem('Customer Requests', Icons.person_add_alt_outlined, path: '/customer-requests', anyOf: ['request:customer:create', 'request:review'], badge: NavBadge.customerRequests)]),
  NavGroup('Action Needed', Color(0xFFF59E94), [NavItem('Approvals', Icons.check_circle_outline, path: '/approvals', perm: 'product:write', badge: NavBadge.approvals), NavItem('Discount Requests', Icons.percent, path: '/discount-requests', perm: 'discount:approve'),
    NavItem('Password Reset Requests', Icons.lock_reset, path: '/password-reset-requests', perm: 'user:reset-password', badge: NavBadge.passwordResets), NavItem('Query Inbox', Icons.forum_outlined, path: '/queries', perm: 'query:manage', badge: NavBadge.queries)]),
  NavGroup('Help & Account', Color(0xFFC3D3C7), [NavItem('Help Desk', Icons.support_agent, path: '/queries', perm: 'query:raise'), NavItem('Agency Profile', Icons.apartment_outlined, path: '/agency', perm: 'agency:write'), NavItem('My Profile', Icons.person_outline, path: '/my-profile'),
    NavItem('Settings', Icons.tune, path: '/settings', perm: 'settings:read', soonFor: settingsRoles), NavItem('About', Icons.info_outline, path: '/about')]),
];

final agencyProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/agency/profile'));
final approvalsProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/approvals'));
/// Open items for the sidebar badges: what the office must review, or what a salesman has open. The server decides which keys apply.
final requestCountsProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/requests/counts'));

const _titles = <String, String>{'/': 'Dashboard', '/products': 'Products', '/categories': 'Categories', '/brands': 'Brands', '/manufacturers': 'Manufacturers', '/pricing': 'Pricing',
  '/users': 'Users', '/office-staff': 'Office staff', '/salesmen': 'Salesmen', '/customers': 'Customers', '/approvals': 'Approvals', '/discount-requests': 'Discount Requests', '/password-reset-requests': 'Password reset requests', '/agency': 'Agency profile', '/routes': 'Routes', '/my-profile': 'My profile', '/change-password': 'Change password',
  '/inventory/stock': 'Godown stock', '/inventory/inwards': 'Stock inward', '/inventory/vehicles': 'Vehicles & loading', '/dispatches': 'Route dispatches', '/deliveries': 'Deliveries', '/settings': 'Settings', '/about': 'About', '/queries': 'Queries', '/queries/new': 'New query', '/payments': 'Payments', '/dispatches/new': 'Merge bills & dispatch', '/inventory/vehicles/list': 'Vehicles', '/inventory/loads/new': 'Load / unload', '/inventory/movements': 'Stock movements', '/inventory/adjustments': 'Damage & adjustments',
  '/inventory/reports': 'Stock reports', '/reports/sales': 'Sales report', '/my-stock': 'My stock', '/line-sale': 'New line bill', '/line-bill': 'Line sale bill', '/create-bill': 'Create Bill', '/shop': 'Shop', '/sales/new': 'Direct sale', '/customer-requests': 'Customer requests', '/orders': 'Orders', '/invoices': 'Invoices', '/invoices/new': 'New order', '/returns': 'Returns', '/closing': 'Daily closing'};

/// What "exit the app" does. Replaced in tests so they can observe it.
final exitAppProvider = Provider<void Function()>((ref) => () { SystemNavigator.pop(); });

/// Desktop: the sidebar is always on screen and there is no hamburger. Tablet and phone: a compact top bar with a hamburger that opens the same navigation as a drawer.
/// Android Back: inner screens return to the previous screen; on the dashboard the first press asks, a second press within a few seconds exits.
class AppShell extends ConsumerStatefulWidget {
  final String location; final Widget child;
  const AppShell({super.key, required this.location, required this.child});
  @override ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final _key = GlobalKey<ScaffoldState>();
  final _history = NavHistory();
  final _guard = ExitGuard();
  Timer? _hideTimer;
  bool _prompt = false;

  @override void initState() { super.initState(); _history.visit(widget.location); }
  @override void didUpdateWidget(AppShell old) { super.didUpdateWidget(old); if (old.location != widget.location) { _history.visit(widget.location); _hidePrompt(); } }
  @override void dispose() { _hideTimer?.cancel(); super.dispose(); }

  String get _title {
    final l = widget.location;
    final hit = _titles.entries.where((e) => e.key == '/' ? l == '/' : l == e.key || l.startsWith('${e.key}/')).toList()..sort((a, b) => b.key.length.compareTo(a.key.length));
    return hit.isEmpty ? '' : hit.first.value;
  }

  void _hidePrompt() { _hideTimer?.cancel(); _guard.disarm(); if (_prompt && mounted) setState(() => _prompt = false); }

  void _onBack() {
    if (_key.currentState?.isDrawerOpen ?? false) { _key.currentState!.closeDrawer(); return; }
    final prev = _history.back();
    if (prev != null) { context.go(prev); return; }
    if (widget.location != '/') { context.go('/'); return; }          // an inner page is never the end of the app
    if (_guard.press(DateTime.now())) { _hidePrompt(); ref.read(exitAppProvider)(); return; }
    setState(() => _prompt = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(_guard.window, _hidePrompt);
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width, desktop = Screen.isDesktop(w);
    final sidebar = _Sidebar(location: widget.location, onNavigate: (p) { if (!desktop) Navigator.of(context).maybePop(); context.go(p); });
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) _onBack(); },
      child: Scaffold(
        key: _key,
        drawer: desktop ? null : Drawer(width: w < 340 ? w * .86 : 288, backgroundColor: Brand.forest950, child: sidebar),
        body: Stack(children: [
          Row(children: [
            if (desktop) SizedBox(width: 268, child: sidebar),
            Expanded(child: Column(children: [
              _Header(title: _title, showMenu: !desktop, onMenu: () => _key.currentState?.openDrawer()),
              Expanded(child: widget.child),
            ])),
          ]),
          if (_prompt) Positioned.fill(child: _ExitPrompt(onStay: _hidePrompt)),
        ]),
      ),
    );
  }
}

/// A centred message over the page. It never blocks the Back button: a second press exits.
class _ExitPrompt extends StatelessWidget {
  final VoidCallback onStay;
  const _ExitPrompt({required this.onStay});
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(32), child: Material(
    key: const ValueKey('exit-prompt'), color: Brand.forest950, elevation: 8, borderRadius: BorderRadius.circular(14),
    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 320), child: Padding(padding: const EdgeInsets.fromLTRB(22, 20, 22, 12), child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.logout, color: Colors.white70, size: 26), const SizedBox(height: 10),
      const Text('Do you want to exit INAIVO? Press back again to exit.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 15, height: 1.35, fontWeight: FontWeight.w500)),
      const SizedBox(height: 6),
      TextButton(onPressed: onStay, child: const Text('Stay in INAIVO', style: TextStyle(color: Brand.lime, fontWeight: FontWeight.w600))),
    ]))),
  )));
}

class _Sidebar extends ConsumerStatefulWidget {
  final String location; final void Function(String) onNavigate;
  const _Sidebar({required this.location, required this.onNavigate});
  @override ConsumerState<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends ConsumerState<_Sidebar> {
  final _current = GlobalKey();
  String get location => widget.location;
  void Function(String) get onNavigate => widget.onNavigate;

  /// The drawer is built afresh each time it opens: bring the current page's entry into view, near the top.
  @override void initState() { super.initState(); _showCurrent(); }
  @override void didUpdateWidget(_Sidebar old) { super.didUpdateWidget(old); if (old.location != widget.location) _showCurrent(); }
  void _showCurrent() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final c = _current.currentContext;
    if (c != null && mounted) Scrollable.ensureVisible(c, alignment: .12);
  });
  bool _active(NavItem i) => i.path == '/' ? location == '/' : (i.path != null && (location == i.path || location.startsWith('${i.path}/')) && !(i.path == '/invoices' && location == '/invoices/new'))
      || (i.path == '/inventory/vehicles' && location.startsWith('/inventory/loads'));
  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authUserProvider);
    final pending = user?.can('product:write') == true ? (ref.watch(approvalsProvider).valueOrNull?['total'] as int? ?? 0) : 0;
    final resets = user?.can('user:reset-password') == true ? (ref.watch(passwordResetCountProvider).valueOrNull ?? 0) : 0;
    final queries = user?.can('query:manage') == true ? (ref.watch(queriesProvider).valueOrNull?['waiting'] as int? ?? 0) : 0;
    final reviewer = user?.can('request:review') == true, requester = user?.can('request:customer:create') == true;
    final counts = (reviewer || requester) ? (ref.watch(requestCountsProvider).valueOrNull ?? const <String, dynamic>{}) : const <String, dynamic>{};
    int c(String k) => (counts[k] as num?)?.toInt() ?? 0;
    int badge(NavBadge? b) => switch (b) { NavBadge.approvals => pending, NavBadge.customerRequests => c('customerRequestsPending'), NavBadge.passwordResets => resets, NavBadge.queries => queries, null => 0 };
    return Container(color: Brand.forest950, child: SafeArea(child: Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(18, 18, 18, 14), child: Row(children: [
        ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.asset(Brand.logoAsset, width: 44, height: 44)),
        const SizedBox(width: 12),
        const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('INAIVO', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 18, letterSpacing: 1.4)),
          Text('Distribution • Retail • Billing', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Color(0xFF9DBB9F), fontSize: 11)),
        ])),
      ])),
      Expanded(child: SingleChildScrollView(key: const Key('menu-scroll'), padding: const EdgeInsets.only(bottom: 16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final g in navGroups) ...() {
          final items = g.items.where((i) => i.visibleTo(user)).toList();
          if (items.isEmpty) return <Widget>[];
          return <Widget>[
            Padding(padding: const EdgeInsets.fromLTRB(22, 18, 22, 8), child: Row(children: [
              Text(g.title.toUpperCase(), style: TextStyle(color: g.color, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.1)),
              const SizedBox(width: 10),
              Expanded(child: Container(height: 1, color: g.color.withValues(alpha: .22))),
            ])),
            for (final i in items) KeyedSubtree(key: _active(i) ? _current : null, child: _NavTile(item: i, color: g.color, label: i.labelFor(user), soon: i.comingSoon(user), active: _active(i), count: badge(i.badge), onTap: i.path == null ? null : () => onNavigate(i.path!))),
          ];
        }(),
      ]))),
      const Padding(padding: EdgeInsets.fromLTRB(18, 12, 18, 16), child: Align(alignment: Alignment.centerLeft, child: Text(Brand.tagline, style: TextStyle(color: Color(0xFF86A98A), fontSize: 11.5)))),
    ])));
  }
}

class _NavTile extends StatelessWidget {
  final NavItem item; final Color color; final String label; final bool soon, active; final int count; final VoidCallback? onTap;
  const _NavTile({required this.item, required this.color, required this.label, required this.soon, required this.active, required this.count, this.onTap});
  @override
  Widget build(BuildContext context) {
    return Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1), child: Material(
      color: active ? color.withValues(alpha: .2) : Colors.transparent, borderRadius: BorderRadius.circular(10),
      child: InkWell(borderRadius: BorderRadius.circular(10), onTap: onTap, hoverColor: active || soon ? Colors.transparent : Colors.white.withValues(alpha: .07), child: Opacity(opacity: soon ? .5 : 1, child: Container(
        constraints: const BoxConstraints(minHeight: 46), padding: const EdgeInsets.symmetric(horizontal: 10), child: Row(children: [
          Container(width: 32, height: 32, decoration: BoxDecoration(color: active ? color : color.withValues(alpha: .15), borderRadius: BorderRadius.circular(9)),
            child: Icon(item.icon, size: 18, color: active ? Brand.forest950 : color)), const SizedBox(width: 12),
          Expanded(child: Text(label, style: TextStyle(color: active ? Colors.white : const Color(0xFFD3E3D3), fontSize: 14, fontWeight: active ? FontWeight.w700 : FontWeight.w500))),
          if (soon) Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1), decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(99)),
            child: const Text('SOON', style: TextStyle(color: Color(0xFFB5CDB7), fontSize: 10, fontWeight: FontWeight.w600))),
          if (count > 0) Container(padding: const EdgeInsets.symmetric(horizontal: 7), constraints: const BoxConstraints(minWidth: 20), decoration: BoxDecoration(color: Brand.lime, borderRadius: BorderRadius.circular(99)),
            child: Text('$count', textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF17310F), fontSize: 11.5, fontWeight: FontWeight.w700))),
        ]),
      ))),
    ));
  }
}

/// The top bar. It sits below the system status bar and any display cut-out (the safe-area inset), so nothing is hidden on Android.
class _Header extends ConsumerWidget {
  final String title; final bool showMenu; final VoidCallback onMenu;
  const _Header({required this.title, required this.showMenu, required this.onMenu});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider), agency = ref.watch(agencyProvider).valueOrNull;
    final mq = MediaQuery.of(context), w = mq.size.width, phone = Screen.isPhone(w);
    final name = (agency?['displayName'] as String?)?.trim().isNotEmpty == true ? agency!['displayName'] as String : 'Your agency';
    final insets = EdgeInsets.only(top: mq.padding.top, left: showMenu ? mq.padding.left : 0, right: mq.padding.right);

    final logoId = agency?['logoFileId'] != null ? '${agency!['logoFileId']}' : null;
    final agencyChip = Container(
      constraints: BoxConstraints(maxWidth: phone ? (w < 360 ? 92 : w < 400 ? 124 : 160) : 280), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        // the logo has its own tap target (it opens the preview); the name beside it opens the profile
        Semantics(button: true, label: logoId != null ? 'View $name logo' : '$name: no logo uploaded', excludeSemantics: true, child: InkWell(
          key: const ValueKey('header-logo-btn'), borderRadius: BorderRadius.circular(99), onTap: () => showAgencyLogo(context, ref, fileId: logoId, name: name),
          child: Padding(padding: const EdgeInsets.fromLTRB(5, 4, 8, 4), child: logoId != null
              ? Container(key: const ValueKey('header-logo'), width: 30, height: 30, clipBehavior: Clip.antiAlias, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: StoredImage(viewable: false, fileId: logoId, name: name, size: 30, round: true))
              : CircleAvatar(radius: 15, backgroundColor: InaivoColors.forest, child: Text(initialsOf(name), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)))))),
        Flexible(child: InkWell(
          borderRadius: BorderRadius.circular(99), onTap: () => context.go('/agency'),   // the administrator edits it, everyone else reads it
          child: Padding(padding: const EdgeInsets.fromLTRB(0, 4, 12, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: InaivoColors.forest)),
            if (!phone) Text((agency?['ownerName'] as String?)?.trim().isNotEmpty == true ? 'Owner: ${agency!['ownerName']}' : 'Agency', key: const ValueKey('header-agency-sub'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: InaivoColors.inkMuted)),   // hidden on a phone, as on the web
          ])))),
      ]),
    );

    final account = PopupMenuButton<String>(
      tooltip: 'Account menu', offset: const Offset(0, 48),
      onSelected: (v) async { if (v == 'profile') { context.go('/my-profile'); } else if (v == 'pw') { context.go('/change-password'); } else { await ref.read(sessionProvider.notifier).signOut(); } },
      itemBuilder: (_) => [
        PopupMenuItem(enabled: false, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(user?.fullName ?? '', style: const TextStyle(fontWeight: FontWeight.w600, color: InaivoColors.ink)), Text('${user?.phone ?? ''} · ${_roleLabel(user?.role)}', style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))])),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'profile', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.person_outline), title: Text('My profile'))),
        const PopupMenuItem(value: 'pw', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.key_outlined), title: Text('Change password'))),
        const PopupMenuItem(value: 'out', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.logout), title: Text('Sign out'))),
      ],
      child: Padding(padding: const EdgeInsets.all(4), child: Row(mainAxisSize: MainAxisSize.min, children: [
        (user?.avatarFileId != null ? Container(key: const ValueKey('header-avatar'), width: 34, height: 34, clipBehavior: Clip.antiAlias, decoration: const BoxDecoration(shape: BoxShape.circle), child: StoredImage(viewable: false, fileId: user!.avatarFileId, name: user.fullName, size: 34, round: true)) : CircleAvatar(radius: 17, backgroundColor: Brand.forest950, child: Text(initialsOf(user?.fullName ?? ''), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)))),
        if (!phone) Padding(padding: const EdgeInsets.only(left: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(user?.fullName ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)), Text(_roleLabel(user?.role), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5))])),
      ])),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.dark, statusBarBrightness: Brightness.light),
      child: Container(
        key: const ValueKey('app-header'), padding: insets,
        decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: Brand.lime, width: 3), bottom: BorderSide(color: InaivoColors.line))),
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 60), child: Padding(padding: EdgeInsets.symmetric(horizontal: phone ? 4 : 20, vertical: 4), child: Row(children: [
          if (showMenu) IconButton(tooltip: 'Open navigation', onPressed: onMenu, icon: const Icon(Icons.menu), iconSize: 26, constraints: const BoxConstraints(minWidth: 48, minHeight: 48)),
          if (!showMenu || !phone) const SizedBox(width: 4),
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: InaivoColors.ink, letterSpacing: -.1))),
          const SizedBox(width: 8),
          const NotificationBell(),
          const SizedBox(width: 2),
          Flexible(flex: 0, child: agencyChip),
          const SizedBox(width: 6),
          account,
        ]))),
      ),
    );
  }
}

String _roleLabel(String? r) => switch (r) { 'ADMIN' => 'Administrator', 'OFFICE_STAFF' => 'Office staff', 'SALESMAN' => 'Salesman', 'CUSTOMER' => 'Customer', _ => '' };
String roleLabel(String? r) => _roleLabel(r);
