import 'package:flutter/material.dart';
import '../common/common.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'dash_kit.dart';
import 'role_dashboards.dart';
import 'customer_dashboard.dart';
import '../admin/password_resets_screen.dart' show passwordResetCountProvider;
import '../../data/startup_timing.dart';
import '../shell/app_shell.dart' show requestCountsProvider;

/// Real figures from GET /dashboard: nothing here is estimated or filled in by the app.
/// The route the administrator narrowed the dashboard to (null = all routes). Only customers and sales follow it; stock and approvals stay company-wide.
final dashRouteProvider = StateProvider<String?>((ref) => null);
final _dashRoutesProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) => ref.watch(apiProvider).list('/routes'));
final dashboardProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) {
  final route = ref.watch(dashRouteProvider);
  return ref.watch(apiProvider).map('/dashboard', query: {if (route != null) 'routeId': route});
});
/// Waiting-for-the-office counts (GET /requests/counts) and the customer-list summary (GET /customers): the only sources for the "waiting" and "outstanding" figures.
final _adminOwedProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/customers', query: {'limit': 1}));

Map<String, dynamic> _m(Object? o) => (o as Map).cast<String, dynamic>();
List<Map<String, dynamic>> _l(Object? o) => ((o as List?) ?? const []).cast<Map<String, dynamic>>();
int _i(Object? o) => (o as num?)?.toInt() ?? 0;
double _d(Object? o) => o is num ? o.toDouble() : double.tryParse('${o ?? ''}') ?? 0;

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider);
    if (user == null) return const SizedBox.shrink();   // the session just ended: the router is already sending the person to sign-in
    WidgetsBinding.instance.addPostFrameCallback((_) => startupMark('T7 dashboard first frame'));
    final first = user.fullName.split(' ').first;
    if (user.role == 'CUSTOMER') return const CustomerDashboardScreen();
    if (user.role == 'OFFICE_STAFF') return const OfficeDashboard();      // each role lands on its own dashboard, as on the web
    if (user.role == 'SALESMAN') return const SalesmanDashboard();
    if (!user.can('dashboard:read')) {
      return PageScaffold(title: '${greeting()}, $first', subtitle: 'Browse the approved catalogue from the menu.', child: SectionCard(child: Column(children: [
        const EmptyState(title: 'Welcome to INAIVO', body: 'Your dashboard is for agency staff. You can browse the approved product catalogue.', icon: Icons.inventory_2_outlined),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(160, 46)), onPressed: () => context.go('/products'), child: const Text('View products')),
      ])));
    }
    final q = ref.watch(dashboardProvider);
    final counts = user.can('request:review') ? ref.watch(requestCountsProvider).valueOrNull : null;
    final route = ref.watch(dashRouteProvider);
    final owed = user.can('user:read:customer') && route == null ? ref.watch(_adminOwedProvider).valueOrNull : null;   // outstanding is company-wide: not shown against one route
    if (q.hasValue) startupMark('T8 dashboard figures loaded');
    final routes = (ref.watch(_dashRoutesProvider).valueOrNull ?? const <Map<String, dynamic>>[]).where((r) => r['active'] != false).toList();
    return PageScaffold(
      title: '${greeting()}, $first', refreshable: true,
      header: _AdminHero(user: user, d: q.valueOrNull),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (routes.isNotEmpty) Padding(key: const Key('dashboard-route-filter'), padding: const EdgeInsets.only(bottom: 12), child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 4, children: [
          const Text('Route', style: TextStyle(fontSize: 13, color: InaivoColors.inkMuted)),
          DropdownButton<String?>(key: const Key('dashboard-route'), value: routes.any((r) => r['id'] == route) ? route : null, items: [
            const DropdownMenuItem<String?>(value: null, child: Text('All routes')),
            for (final r in routes) DropdownMenuItem<String?>(value: '${r['id']}', child: Text('${r['name']}')),
          ], onChanged: (v) => ref.read(dashRouteProvider.notifier).state = v),
          if (route != null) const Text('Customers, orders, invoices and payments are for this route. Stock and approvals are company-wide.', style: TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
        ])),
        AsyncView<Map<String, dynamic>>(value: q, onRetry: () => ref.invalidate(dashboardProvider), builder: (d) => _Body(d: d, user: user, counts: counts, owed: owed, resetCount: user.can('user:reset-password') ? (ref.watch(passwordResetCountProvider).valueOrNull ?? 0) : 0)),
      ]),
    );
  }
}

/// The welcome band. "Create invoice" leads because it is the most frequent job and exists on the web too (`invoice:manage`); without it the admin lands on Orders.
class _AdminHero extends StatelessWidget {
  final AuthUser user; final Map<String, dynamic>? d;
  const _AdminHero({required this.user, this.d});
  @override
  Widget build(BuildContext context) {
    final people = d == null ? null : _m(d!['people']), stock = d == null ? null : _m(d!['stock']);
    return DashHero(kicker: 'Administrator', title: '${greeting()}, ${user.fullName.split(' ').first}',
      sub: d == null ? 'Loading your agency…' : '${whole(people!['customers'])} active customers · ${mixedText(stock!['godownCases'], stock['godownLoosePieces'], stock['godownPieces'])} in the godown',
      actions: [
        if (user.can('order:create')) const DashAction('Create Bill', '/create-bill', Icons.add_shopping_cart_outlined, primary: true),
        if (user.can('order:read') && !user.can('order:create')) const DashAction('View orders', '/orders', Icons.shopping_cart_outlined, primary: true),
        if (user.can('user:create:staff')) const DashAction('Create user', '/users/new', Icons.group_add_outlined),
      ]);
  }
}

/// The smaller lines under the godown total: whole cases (each product in its own pack size) and the loose pieces left over.
List<String> godownSplitLines(Map<String, dynamic> stock) => [
  '+ ${whole((stock['godownLoosePieces'] as num?) ?? 0)} Loose Pieces',
  '${whole((stock['godownPieces'] as num?) ?? 0)} pieces in all',
];

/// The godown total's two small lines as one widget (cases and loose pieces).
Widget godownHint(Map<String, dynamic> stock) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
  for (final l in godownSplitLines(stock)) Text(l, style: const TextStyle(fontSize: 12, color: Color(0xFF6A776E))),
]);

/// Sales and collections, one period at a time: what happened today, or the running totals.
class _SalesPanel extends StatefulWidget {
  final Map<String, dynamic> sales; final AuthUser user; final double? outstanding; final String? outstandingText; final int draftCount;
  const _SalesPanel({required this.sales, required this.user, required this.outstanding, required this.outstandingText, required this.draftCount});
  @override State<_SalesPanel> createState() => _SalesPanelState();
}

class _SalesPanelState extends State<_SalesPanel> {
  bool _today = true;
  @override
  Widget build(BuildContext context) {
    final sales = widget.sales, user = widget.user, today = sales['today'] as Map<String, dynamic>?, open = sales['openOrders'] as Map<String, dynamic>?;
    final orders = user.can('order:read') ? '/orders' : null;
    num count(Object? v) => (v as num?) ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(alignment: Alignment.centerLeft, child: SegmentedButton<bool>(key: const Key('sales-period'), showSelectedIcon: false,
        segments: const [ButtonSegment(value: true, label: Text('Today')), ButtonSegment(value: false, label: Text('Overall'))],
        selected: {_today}, onSelectionChanged: (v) => setState(() => _today = v.first))),
      const SizedBox(height: 12),
      if (_today && today == null) const Text("Today's figures will appear after the server is updated.", key: Key('sales-today-wait'), style: TextStyle(color: InaivoColors.inkMuted))
      else if (_today) DashGrid(children: [
        KpiCard('Sales today', money(today!['invoicedTotal']), Icons.trending_up, tone: DashTone.green, hint: '${count(today['invoices'])} ${count(today['invoices']) == 1 ? 'bill' : 'bills'} issued today'),
        KpiCard('Collected today', money(today['collectedTotal']), Icons.check_circle_outline, tone: DashTone.green, hint: 'Confirmed payments today'),
        KpiCard('Payments received today', '${count(today['payments'])}', Icons.account_balance_wallet_outlined, tone: DashTone.green, to: user.can('payment:read') ? '/payments' : null, hint: 'Number of payments'),
        KpiCard('Orders today', '${count(today['orders'])}', Icons.shopping_cart_outlined, tone: DashTone.teal, to: orders, hint: 'Placed today'),
      ])
      else DashGrid(children: [
        if (widget.outstanding != null) KpiCard('Outstanding balances', widget.outstandingText!, Icons.currency_rupee, tone: widget.outstanding! > 0 ? DashTone.red : DashTone.slate, to: user.can('user:read:customer') ? '/customers' : null, hint: 'Owed by customers from the start until now; not invoiced minus collected'),
        KpiCard('Pending orders', open == null ? '—' : '${count(open['total'])}', Icons.shopping_cart_outlined, tone: DashTone.teal, to: orders,
          hint: open == null ? 'Appears after the server is updated' : '${count(open['waitingApproval'])} not approved · ${count(open['notDelivered'])} not delivered'),
        KpiCard('Invoiced (issued invoices)', money(sales['invoicedTotal']), Icons.trending_up, tone: DashTone.green, hint: 'All issued invoices'),
        KpiCard('Collected', money(sales['collectedTotal']), Icons.check_circle_outline, tone: DashTone.green, hint: '${count(sales['payments'])} confirmed payments'),
      ]),
      if (!_today && widget.draftCount > 0) Padding(key: const Key('draft-note'), padding: const EdgeInsets.only(top: 12), child: Text('Not counted: ${widget.draftCount} draft ${widget.draftCount == 1 ? 'invoice' : 'invoices'} worth ${money(sales['draftTotal'])}.', style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted))),
    ]);
  }
}

class _Body extends StatelessWidget {
  final Map<String, dynamic> d; final AuthUser user; final int resetCount; final Map<String, dynamic>? counts, owed;
  const _Body({required this.d, required this.user, this.counts, this.owed, this.resetCount = 0});
  @override
  Widget build(BuildContext context) {
    final products = _m(d['products']), people = _m(d['people']), stock = _m(d['stock']), approvals = _m(d['approvals']), sales = _m(d['sales']);
    final low = _l(stock['lowStock']), cats = _l(stock['byCategory']), best = _l(d['bestSellers']);
    final activity = d['recentActivity'] == null ? null : _l(d['recentActivity']);
    final threshold = stock['lowStockThresholdCases'], godown = _i(stock['godownPieces']);
    final pendingTotal = _i(approvals['total']);
    final summary = owed == null ? null : _m(owed!['summary']);
    final outstanding = summary == null ? null : _d(summary['totalOutstanding']);
    final draftCount = _i(sales['draftCount']);
    final custWaiting = counts == null ? 0 : _i(counts!['customerRequestsPending']);
    final waiting = pendingTotal + custWaiting;
    String share(num part) { if (godown <= 0) return ''; final p = part / godown * 100; return p > 0 && p < 0.1 ? '<0.1% of godown' : '${p.toStringAsFixed(1)}% of godown'; }

    final salesCard = SectionCard(title: 'Sales and collections', subtitle: d['route'] != null ? 'Today and all time, for shops on ${_m(d['route'])['name']}' : 'From recorded orders, issued invoices and confirmed payments', child: sales['hasData'] != true
      ? const DashEmpty(icon: Icons.trending_up, title: 'No sales recorded yet', body: 'Orders, invoices and payments will be summarised here as soon as they exist. Nothing is estimated.')
      : _SalesPanel(sales: sales, user: user, outstanding: outstanding, outstandingText: outstanding == null ? null : money(summary!['totalOutstanding']), draftCount: draftCount));

    final wideCols = MediaQuery.sizeOf(context).width >= 820;
    final productsGroup = MetricGroup(title: 'Products and inventory', icon: Icons.inventory_2_outlined, tone: DashTone.blue, wideColumns: wideCols ? 4 : 2,
      footer: SplitBar(label: 'Products by approval status', parts: [('Approved', _d(products['approved']), DashTone.green), ('Pending', _d(products['pending']), DashTone.amber), ('Inactive', _d(products['inactive']), DashTone.slate), ('Rejected', _d(products['rejected']), DashTone.red)]),
      children: [
        KpiCard('All products', _i(products['total']), Icons.inventory_2_outlined, tone: DashTone.blue, to: '/products', hint: '${products['approved']} approved · ${products['inactive']} inactive · ${products['pending']} pending · ${products['rejected']} rejected'),
        KpiCard('Approved products', _i(products['approved']), Icons.check_circle_outline, tone: DashTone.teal, to: '/products', hint: 'Approved and on sale; inactive ones are not counted'),
        KpiCard('Godown stock', '${whole((stock['godownCases'] as num?) ?? 0)} Cases', Icons.warehouse_outlined, tone: DashTone.blue, to: user.can('inventory:read') ? '/inventory/stock' : null, hint: godownHint(stock)),
        KpiCard('Low-stock products', _i(stock['lowStockCount']), Icons.warning_amber_outlined, tone: _i(stock['lowStockCount']) > 0 ? DashTone.amber : DashTone.slate, hot: _i(stock['lowStockCount']) > 0, hint: 'Under $threshold cases in the godown'),
      ]);
    final peopleGroup = MetricGroup(title: 'Customers and team', icon: Icons.groups_outlined, tone: DashTone.purple, wideColumns: wideCols ? 3 : 2,
      footer: SplitBar(label: 'Team accounts', parts: [('Office staff', _d(people['officeStaff']), DashTone.purple), ('Salesmen', _d(people['salesmen']), DashTone.teal)]),
      children: [
        KpiCard('Customers', _i(people['customers']), Icons.storefront_outlined, tone: DashTone.purple, to: '/customers', hint: 'Active shops'),
        KpiCard('Office staff', _i(people['officeStaff']), Icons.badge_outlined, tone: DashTone.purple, to: '/office-staff', hint: 'Active accounts'),
        KpiCard('Salesmen', _i(people['salesmen']), Icons.local_shipping_outlined, tone: DashTone.purple, to: '/salesmen', hint: 'Active accounts'),
      ]);
    final waitingGroup = MetricGroup(title: 'Waiting for a decision', icon: Icons.schedule, tone: DashTone.amber, wideColumns: wideCols ? 4 : 2,
      footer: waiting > 0 ? SplitBar(label: 'Waiting items by kind', parts: [('Approvals', pendingTotal.toDouble(), DashTone.amber), if (counts != null) ...[('Customer requests', custWaiting.toDouble(), DashTone.purple)]]) : null,
      children: [
        KpiCard('Product approvals', _i(approvals['products']), Icons.inventory_2_outlined, tone: DashTone.amber, hot: _i(approvals['products']) > 0, to: '/approvals', hint: 'New products to approve'),
        KpiCard('Price approvals', _i(approvals['prices']), Icons.currency_rupee, tone: DashTone.amber, hot: _i(approvals['prices']) > 0, to: '/approvals', hint: 'Proposed prices to approve'),
        KpiCard('Pending changes', _i(approvals['changeRequests']), Icons.tune, tone: DashTone.amber, hot: _i(approvals['changeRequests']) > 0, to: '/approvals', hint: 'Product change requests'),
        KpiCard('Stock inwards', _i(approvals['stockInwards']), Icons.move_to_inbox_outlined, tone: DashTone.amber, hot: _i(approvals['stockInwards']) > 0, to: '/approvals', hint: 'Waiting for approval'),
        if (counts != null) ...[
          KpiCard('Customer requests', _i(counts!['customerRequestsPending']), Icons.person_add_alt_outlined, tone: DashTone.amber, hot: _i(counts!['customerRequestsPending']) > 0, to: '/customer-requests', hint: 'New shops and locations'),
        ],
      ]);

    final categoryCard = SectionCard(title: 'Stock by category', subtitle: 'Pieces held in the godown, largest categories first', child: godown == 0
      ? const DashEmpty(icon: Icons.warehouse_outlined, title: 'No stock recorded yet', body: 'Godown stock appears here once stock inward is approved.')
      : RankBars(tone: DashTone.blue, unit: ' pcs', rows: [for (final c in cats) RankRow('${c['name']}', _d(c['pieces']), sub: share(_d(c['pieces'])), display: mixedText(c['cases'], c['loosePieces'], c['pieces']))]));
    final lowCard = SectionCard(title: 'Low-stock products', subtitle: 'Below $threshold cases in the godown (default rule)', child: low.isEmpty
      ? DashEmpty(icon: Icons.check_circle_outline, title: 'Nothing is running low', body: 'Every approved product has at least $threshold cases.')
      : WarnList([for (final p in low) WarnRow('${p['name']}', describeQty(_i(p['pieces']), (p['casePieces'] as num?)?.toInt()), (p['cases'] == null || _i(p['cases']) >= 1) ? 'Low' : 'Under one case', sub: '${p['productCode']}', to: '/products/${p['productId']}', red: p['cases'] != null && _i(p['cases']) < 1)]));
    final topCard = SectionCard(title: 'Top products', subtitle: 'Best sellers by pieces ordered', child: RankBars(ranked: true, unit: ' pcs',
      rows: [for (final b in best) RankRow('${b['name']}', _d(b['pieces']), display: describeQty(_i(b['pieces']), (b['casePieces'] as num?)?.toInt()), sub: '${b['productCode']}', to: '/products/${b['productId']}')],
      empty: const DashEmpty(icon: Icons.emoji_events_outlined, title: 'No sales data yet', body: "The best sellers appear once customers' orders exist.")));
    final activityCard = !user.can('audit:read') ? null : SectionCard(title: 'Recent activity', subtitle: 'The latest actions by your team', child: activity == null || activity.isEmpty
      ? const DashEmpty(icon: Icons.schedule, title: 'No activity yet') : Timeline(activity));

    Widget banner(String text, String to) => InfoBanner(tone: Tone.wait, margin: const EdgeInsets.only(bottom: 16), child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
      InkWell(onTap: () => context.go(to), child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Review them now', style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w600, decoration: TextDecoration.underline))))]));

    final wide = MediaQuery.sizeOf(context).width > 1180;   // the web breakpoint: the main/side grid stacks at 1180 px and below
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (resetCount > 0) InfoBanner(tone: Tone.wait, margin: const EdgeInsets.only(bottom: 16), child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('$resetCount password reset ${resetCount == 1 ? 'request is' : 'requests are'} waiting.', style: const TextStyle(fontWeight: FontWeight.w700)),
        InkWell(onTap: () => context.go('/password-reset-requests'), child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Review them now', style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w600, decoration: TextDecoration.underline))))])),
      if (pendingTotal > 0 && user.can('product:approve')) banner('$pendingTotal ${pendingTotal == 1 ? 'item is' : 'items are'} waiting for approval.', '/approvals'),
      salesCard, const SizedBox(height: 16),
      productsGroup, const SizedBox(height: 16), peopleGroup, const SizedBox(height: 16), waitingGroup, const SizedBox(height: 16),
      if (wide) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 2, child: Column(children: [categoryCard, const SizedBox(height: 16), lowCard])), const SizedBox(width: 16),
        Expanded(child: Column(children: [topCard, if (activityCard != null) ...[const SizedBox(height: 16), activityCard]])),
      ]) else Column(children: [categoryCard, const SizedBox(height: 16), lowCard, const SizedBox(height: 16), topCard, if (activityCard != null) ...[const SizedBox(height: 16), activityCard]]),
    ]);
  }
}
