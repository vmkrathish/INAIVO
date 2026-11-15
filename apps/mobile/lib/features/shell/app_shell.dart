import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/brand.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'back_handler.dart';

class NavItem {
  final String label; final IconData icon; final String? path; final String? perm; final bool badge;
  const NavItem(this.label, this.icon, {this.path, this.perm, this.badge = false});   // no path = under development, shown greyed like the web app
}
class NavGroup { final String title; final List<NavItem> items; const NavGroup(this.title, this.items); }

/// Same sections, order and labels as the web sidebar.
const navGroups = <NavGroup>[
  NavGroup('Overview', [NavItem('Dashboard', Icons.space_dashboard_outlined, path: '/')]),
  NavGroup('Catalogue', [NavItem('Products', Icons.inventory_2_outlined, path: '/products'), NavItem('Categories', Icons.sell_outlined, path: '/categories'),
    NavItem('Brands', Icons.workspace_premium_outlined, path: '/brands'), NavItem('Manufacturers', Icons.factory_outlined, path: '/manufacturers'),
    NavItem('Pricing', Icons.currency_rupee, path: '/pricing', perm: 'product:write')]),
  NavGroup('People', [NavItem('Users', Icons.groups_outlined, path: '/users', perm: 'user:read'), NavItem('Office Staff', Icons.badge_outlined, path: '/office-staff', perm: 'user:read'),
    NavItem('Salesmen', Icons.local_shipping_outlined, path: '/salesmen', perm: 'user:read'), NavItem('Customers', Icons.storefront_outlined, path: '/customers', perm: 'user:read')]),
  NavGroup('Inventory', [NavItem('Godown Stock', Icons.warehouse_outlined), NavItem('Stock Inward', Icons.move_to_inbox_outlined), NavItem('Stock Movements', Icons.swap_horiz), NavItem('Vehicles', Icons.local_shipping_outlined)]),
  NavGroup('Business Operations', [NavItem('Orders', Icons.shopping_cart_outlined), NavItem('Invoices', Icons.description_outlined), NavItem('Deliveries', Icons.local_shipping_outlined),
    NavItem('Payments', Icons.account_balance_wallet_outlined), NavItem('Returns', Icons.undo)]),
  NavGroup('Administration', [NavItem('Approvals', Icons.check_circle_outline, path: '/approvals', perm: 'product:write', badge: true), NavItem('Agency Profile', Icons.apartment_outlined, path: '/agency'), NavItem('My Profile', Icons.person_outline, path: '/my-profile'),
    NavItem('Settings', Icons.tune)]),
];

final agencyProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/agency/profile'));
final approvalsProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/approvals'));

const _titles = <String, String>{'/': 'Dashboard', '/products': 'Products', '/categories': 'Categories', '/brands': 'Brands', '/manufacturers': 'Manufacturers', '/pricing': 'Pricing',
  '/users': 'Users', '/office-staff': 'Office staff', '/salesmen': 'Salesmen', '/customers': 'Customers', '/approvals': 'Approvals', '/agency': 'Agency profile', '/my-profile': 'My profile', '/change-password': 'Change password'};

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

class _Sidebar extends ConsumerWidget {
  final String location; final void Function(String) onNavigate;
  const _Sidebar({required this.location, required this.onNavigate});
  bool _active(NavItem i) => i.path == '/' ? location == '/' : (i.path != null && (location == i.path || location.startsWith('${i.path}/')));
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider);
    final pending = user?.can('product:write') == true ? (ref.watch(approvalsProvider).valueOrNull?['total'] as int? ?? 0) : 0;
    return Container(color: Brand.forest950, child: SafeArea(child: Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(18, 18, 18, 14), child: Row(children: [
        ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.asset(Brand.logoAsset, width: 44, height: 44)),
        const SizedBox(width: 12),
        const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('INAIVO', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 18, letterSpacing: 1.4)),
          Text('Distribution • Retail • Billing', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Color(0xFF9DBB9F), fontSize: 11)),
        ])),
      ])),
      Expanded(child: ListView(padding: const EdgeInsets.only(bottom: 16), children: [
        for (final g in navGroups) ...() {
          final items = g.items.where((i) => i.perm == null || (user?.can(i.perm!) ?? false)).toList();
          if (items.isEmpty) return <Widget>[];
          return <Widget>[
            Padding(padding: const EdgeInsets.fromLTRB(22, 16, 22, 6), child: Text(g.title.toUpperCase(), style: const TextStyle(color: Color(0xFF78A07E), fontSize: 10.5, fontWeight: FontWeight.w600, letterSpacing: 1.1))),
            for (final i in items) _NavTile(item: i, active: _active(i), count: i.badge ? pending : 0, onTap: i.path == null ? null : () => onNavigate(i.path!)),
          ];
        }(),
      ])),
      const Padding(padding: EdgeInsets.fromLTRB(18, 12, 18, 16), child: Align(alignment: Alignment.centerLeft, child: Text(Brand.tagline, style: TextStyle(color: Color(0xFF86A98A), fontSize: 11.5)))),
    ])));
  }
}

class _NavTile extends StatelessWidget {
  final NavItem item; final bool active; final int count; final VoidCallback? onTap;
  const _NavTile({required this.item, required this.active, required this.count, this.onTap});
  @override
  Widget build(BuildContext context) {
    final soon = item.path == null;
    return Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1), child: Material(
      color: active ? Brand.lime.withValues(alpha: .17) : Colors.transparent, borderRadius: BorderRadius.circular(8),
      child: InkWell(borderRadius: BorderRadius.circular(8), onTap: onTap, child: Opacity(opacity: soon ? .5 : 1, child: Container(
        constraints: const BoxConstraints(minHeight: 44), padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
          Icon(item.icon, size: 18, color: active ? Colors.white : const Color(0xFFD3E3D3)), const SizedBox(width: 11),
          Expanded(child: Text(item.label, style: TextStyle(color: active ? Colors.white : const Color(0xFFD3E3D3), fontSize: 14, fontWeight: active ? FontWeight.w500 : FontWeight.w400))),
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

    final agencyChip = InkWell(
      borderRadius: BorderRadius.circular(99), onTap: () => context.go('/agency'),
      child: Container(
        constraints: BoxConstraints(maxWidth: phone ? 168 : 280), padding: const EdgeInsets.fromLTRB(5, 4, 12, 4),
        decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          CircleAvatar(radius: 15, backgroundColor: InaivoColors.forest, child: Text(initialsOf(name), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12))),
          const SizedBox(width: 8),
          Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: InaivoColors.forest))),
        ]),
      ),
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
        CircleAvatar(radius: 17, backgroundColor: Brand.forest950, child: Text(initialsOf(user?.fullName ?? ''), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13))),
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
