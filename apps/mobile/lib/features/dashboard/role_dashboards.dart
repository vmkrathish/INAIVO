import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../data/startup_timing.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../shell/app_shell.dart' show requestCountsProvider;
import 'dash_kit.dart';
import 'dashboard_screen.dart' show godownHint;

final _stockSummaryProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/inventory/stock', query: {'limit': 1}));
final _pendingInwardsProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/inventory/inwards', query: {'status': 'PENDING', 'limit': 1}));
final _salesProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/sales', query: {'limit': 5}));
final _custReqProvider = FutureProvider.autoDispose.family<Json, bool>((ref, waiting) => ref.watch(apiProvider).map('/customer-requests', query: {if (waiting) 'status': 'PENDING', 'limit': 5}));
final _myStockProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/inventory/my-stock'));
final _dayProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/sales/dashboard'));
final _owedProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/customers', query: {'limit': 1}));

Widget _list(AsyncValue<Json> q, VoidCallback retry, String empty, ListTile Function(Json) row) => q.when(loading: () => const LoadingPanel(), error: (e, _) => ErrorPanel(e, onRetry: retry),
  data: (d) => rows(d['items']).isEmpty ? DashEmpty(icon: Icons.check_circle_outline, title: empty) : Column(children: [for (final r in rows(d['items'])) row(r)]));

/// Groups stack full width, one under another, on every screen (the same as the web); a group's cards go 2 / 3 / 4 to a row as the width allows.
Widget _groups(BuildContext context, List<MetricGroup> groups) => Column(children: [for (var i = 0; i < groups.length; i++) ...[if (i > 0) const SizedBox(height: 16), groups[i]]]);

/// Office staff: a work queue, not a smaller administrator page. What is waiting for the office, what the godown holds and the next job.
/// No approvals, audit log or user management: the office does not hold those permissions.
class OfficeDashboard extends ConsumerWidget {
  const OfficeDashboard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider)!, counts = ref.watch(requestCountsProvider), c = counts.valueOrNull ?? const <String, dynamic>{}, stock = ref.watch(_stockSummaryProvider).valueOrNull, inwards = ref.watch(_pendingInwardsProvider).valueOrNull;
    if (counts.hasValue && stock != null) startupMark('T8 dashboard figures loaded');
    final owed = user.can('user:read:customer') ? (ref.watch(_owedProvider).valueOrNull?['summary'] as Map?)?.cast<String, dynamic>() : null;
    final sum = (stock?['summary'] as Map?)?.cast<String, dynamic>(), todo = n(c['customerRequestsPending']);
    String v(Object? x) => x == null ? '–' : '$x';
    final dues = owed == null ? 0 : n(owed['customersWithDues']);
    final waitCust = n(c['customerRequestsPending']), waitInw = n(inwards?['total']);
    return PageScaffold(title: '${greeting()}, ${user.fullName.split(' ').first}',
      header: DashHero(kicker: 'Office desk', title: '${greeting()}, ${user.fullName.split(' ').first}',
        sub: counts.isLoading ? 'Checking what is waiting…' : todo == 0 ? 'Nothing is waiting for you right now.' : '$todo ${todo == 1 ? 'item is' : 'items are'} waiting for the office.',
        actions: [
          DashAction('Record stock inward', '/inventory/inwards', Icons.move_to_inbox_outlined, primary: !user.can('invoice:manage') && !user.can('order:create')),
          if (user.can('order:create')) const DashAction('Create Bill', '/create-bill', Icons.add_shopping_cart_outlined, primary: true),
        ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (counts.hasError) ErrorPanel(counts.error!, onRetry: () => ref.invalidate(requestCountsProvider)),
      _groups(context, [
        MetricGroup(title: 'Waiting for the office', icon: Icons.schedule, tone: DashTone.amber, wideColumns: 2,
          footer: counts.hasValue && waitCust + waitInw > 0 ? SplitBar(label: 'Waiting work by kind', parts: [('Customer requests', waitCust.toDouble(), DashTone.purple), ('Stock inwards', waitInw.toDouble(), DashTone.teal)]) : null,
          children: [
            KpiCard('Customer requests', v(c['customerRequestsPending']), Icons.person_add_alt_outlined, tone: DashTone.amber, hot: n(c['customerRequestsPending']) > 0, to: '/customer-requests', hint: 'New shops and locations'),
            KpiCard('Stock inwards pending', v(inwards?['total']), Icons.move_to_inbox_outlined, tone: DashTone.amber, hot: n(inwards?['total']) > 0, to: '/inventory/inwards', hint: 'Waiting to be received'),
          ]),
        MetricGroup(title: 'Inventory', icon: Icons.warehouse_outlined, tone: DashTone.blue, wideColumns: 3, children: [
          KpiCard('Godown stock', sum == null ? '–' : '${whole((sum['totalCases'] as num?) ?? 0)} Cases', Icons.warehouse_outlined, tone: DashTone.blue, to: '/inventory/stock',
            hint: sum == null ? null : godownHint({'godownCases': sum['totalCases'], 'godownLoosePieces': sum['totalLoosePieces'], 'godownPieces': sum['totalPieces']})),
          KpiCard('Low stock', sum == null ? '–' : '${n(sum['low'])}', Icons.warning_amber_outlined, tone: n(sum?['low']) > 0 ? DashTone.amber : DashTone.slate, hot: n(sum?['low']) > 0, to: '/inventory/stock', hint: 'Products running low'),
          KpiCard('Finished', sum == null ? '–' : '${n(sum['outOfStock'])}', Icons.remove_circle_outline, tone: DashTone.red, to: '/inventory/stock', hint: 'Products out of stock'),
        ]),
        if (owed != null) MetricGroup(title: 'Customers and billing', icon: Icons.storefront_outlined, tone: DashTone.purple, wideColumns: 3, children: [
          KpiCard('Outstanding balances', money(owed['totalOutstanding']), Icons.currency_rupee, tone: (double.tryParse('${owed['totalOutstanding']}') ?? 0) > 0 ? DashTone.red : DashTone.slate, to: '/customers', hint: 'Owed by customers on issued invoices'),
          KpiCard('Customers with dues', '$dues', Icons.groups_outlined, tone: DashTone.purple, to: '/customers', hint: 'Shops that owe money'),
          KpiCard('Active customers', '${n(owed['activeCustomers'])}', Icons.storefront_outlined, tone: DashTone.purple, to: '/customers', hint: 'Active shops'),
        ]),
      ]),
      if (sum != null && n(sum['products']) > 0) ...[const SizedBox(height: 16), SectionCard(title: 'Stock health', subtitle: 'How many of the products you stock are low or finished', child: RankBars(tone: DashTone.blue, max: n(sum['products']).toDouble(), rows: [
        RankRow('Low stock', n(sum['low']).toDouble(), display: '${whole(sum['low'])} of ${whole(sum['products'])} products', tone: DashTone.amber),
        RankRow('Finished', n(sum['outOfStock']).toDouble(), display: '${whole(sum['outOfStock'])} of ${whole(sum['products'])} products', tone: DashTone.red),
      ]))],
      const SizedBox(height: 16),
      ResponsiveGrid(maxColumns: 1, tabletColumns: 1, children: [
        SectionCard(title: 'Customer requests waiting', trailing: TextButton(onPressed: () => context.go('/customer-requests'), child: const Text('See all')),
          child: _list(ref.watch(_custReqProvider(true)), () => ref.invalidate(_custReqProvider), 'All caught up', (r) => ListTile(contentPadding: EdgeInsets.zero, title: Text('${s(r['requestNumber'])} · ${r['requestType'] == 'NEW_CUSTOMER' ? 'New: ${s(r['shopName'], '')}' : 'Location: ${s(r['customerShopName'], '')}'}'), subtitle: Text('${s(r['requestedByName'])} · ${dateText(r['requestedAt'], time: true)}'), onTap: () => context.go('/customer-requests')))),
      ]),
    ]));
  }
}

/// Salesman: my day, in the field, on a phone. No prices, no money figures and nothing about other salesmen.
class SalesmanDashboard extends ConsumerWidget {
  const SalesmanDashboard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider)!, stock = ref.watch(_myStockProvider), counts = ref.watch(requestCountsProvider).valueOrNull ?? const <String, dynamic>{}, day = ref.watch(_dayProvider).valueOrNull;
    if (stock.hasValue && day != null) startupMark('T8 dashboard figures loaded');
    final d = stock.valueOrNull, flow = rows(d?['flow']), vehicle = (d?['vehicle'] as Map?)?.cast<String, dynamic>();
    final free = flow.fold<int>(0, (t, f) => t + n(f['availablePieces'])), sold = flow.fold<int>(0, (t, f) => t + n(f['sold']));
    final freeSplit = mixedSplit([for (final f in flow) (n(f['availablePieces']), (f['piecesPerCase'] as num?)?.toInt())]), soldSplit = mixedSplit([for (final f in flow) (n(f['sold']), (f['piecesPerCase'] as num?)?.toInt())]);
    final today = (day?['today'] as Map?)?.cast<String, dynamic>(), pendingLoads = n(day?['pendingLoads']);
    String v(Object? x) => x == null ? '–' : '$x';
    final closed = day?['closing'] != null;
    final onVehicle = (flow.where((f) => n(f['availablePieces']) > 0).toList()..sort((a, b) => n(b['availablePieces']).compareTo(n(a['availablePieces'])))).take(8).toList();
    return PageScaffold(title: '${greeting()}, ${user.fullName.split(' ').first}',
      header: DashHero(kicker: vehicle != null ? '${s(vehicle['vehicleName'])} · ${s(vehicle['registrationNumber'])}' : 'My day', title: '${greeting()}, ${user.fullName.split(' ').first}',
        sub: vehicle != null ? '${mixedText(freeSplit.cases, freeSplit.loose, free)} free on your vehicle.' : stock.isLoading ? 'Loading your day…' : 'No vehicle is assigned to you yet. Ask the office.',
        actions: const [DashAction('Create Bill', '/create-bill', Icons.add, primary: true), DashAction('Customer requests', '/customer-requests', Icons.storefront_outlined)]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (stock.hasError) ErrorPanel(stock.error!, onRetry: () => ref.invalidate(_myStockProvider)),
      _groups(context, [
        MetricGroup(title: 'Today', icon: Icons.calendar_today_outlined, tone: DashTone.green, wideColumns: 3, children: [
          KpiCard('Sales today', today == null ? '–' : whole(today['sales']), Icons.shopping_cart_outlined, tone: DashTone.green, to: '/orders', hint: 'Field sales you recorded'),
          KpiCard('Sold today', today == null ? '–' : mixedText(today['cases'], today['loosePieces'], today['pieces']), Icons.inventory_2_outlined, tone: DashTone.green, to: '/orders', hint: "Across today's sales"),
          KpiCard('Daily closing', day == null ? '–' : closed ? 'Done' : 'Not done', Icons.event_available_outlined, tone: closed ? DashTone.green : DashTone.amber, hot: day != null && !closed, to: '/closing', hint: (day?['closing'] as Map?)?['closingNumber'] as String? ?? 'Submit it at the end of the day'),
        ]),
        MetricGroup(title: 'My vehicle', icon: Icons.local_shipping_outlined, tone: DashTone.blue, wideColumns: 3, children: [
          KpiCard('Free on my vehicle', stock.isLoading ? '–' : mixedText(freeSplit.cases, freeSplit.loose, free), Icons.local_shipping_outlined, tone: DashTone.blue, to: '/my-stock', hint: 'Available to sell'),
          KpiCard('Sold so far', stock.isLoading ? '–' : mixedText(soldSplit.cases, soldSplit.loose, sold), Icons.shopping_cart_outlined, tone: DashTone.teal, to: '/my-stock', hint: 'From the stock you loaded'),
          if (pendingLoads > 0) KpiCard('Loads waiting', pendingLoads, Icons.move_to_inbox_outlined, tone: DashTone.amber, hot: true, to: '/my-stock', hint: 'Stock the office is sending'),
        ]),
        MetricGroup(title: 'Pending work', icon: Icons.schedule, tone: DashTone.amber, wideColumns: 3, children: [
          KpiCard('Customer requests pending', v(counts['customerRequestsPending']), Icons.person_add_alt_outlined, tone: DashTone.purple, to: '/customer-requests', hint: 'New shops and locations'),
        ]),
      ]),
      const SizedBox(height: 16),
      SectionCard(title: 'Stock on my vehicle', subtitle: 'Pieces still free to sell, by product', child: RankBars(tone: DashTone.blue, unit: ' pcs',
        rows: [for (final f in onVehicle) RankRow(s(f['productName']), n(f['availablePieces']).toDouble(), display: describeQty(n(f['availablePieces']), (f['piecesPerCase'] as num?)?.toInt()), sub: 'Loaded ${describeQty(n(f['loaded']), (f['piecesPerCase'] as num?)?.toInt())} · sold ${describeQty(n(f['sold']), (f['piecesPerCase'] as num?)?.toInt())}')],
        empty: DashEmpty(icon: Icons.local_shipping_outlined, title: vehicle != null ? 'Nothing free on your vehicle' : 'No vehicle assigned', body: vehicle != null ? 'Ask the office for a load.' : 'Ask the office to assign you a vehicle.'))),
      const SizedBox(height: 16),
      ResponsiveGrid(maxColumns: 2, tabletColumns: 2, children: [
        SectionCard(title: 'My recent sales', subtitle: 'Your latest direct route sales', trailing: TextButton(onPressed: () => context.go('/orders'), child: const Text('See all')),
          child: _list(ref.watch(_salesProvider), () => ref.invalidate(_salesProvider), 'No sales yet', (b) => ListTile(contentPadding: EdgeInsets.zero, title: Text('${s(b['orderNumber'])} · ${s(b['shopName'], 'Shop')}'), subtitle: Text('${mixedText(b['cases'], b['loosePieces'], b['pieces'])} · ${dateText(b['orderDate'])}'), onTap: () => context.go('/orders/${b['id']}')))),
        SectionCard(title: 'My customer requests', trailing: TextButton(onPressed: () => context.go('/customer-requests'), child: const Text('See all')),
          child: _list(ref.watch(_custReqProvider(false)), () => ref.invalidate(_custReqProvider), 'No customer requests', (r) => ListTile(contentPadding: EdgeInsets.zero, title: Text('${s(r['requestNumber'])} · ${s(r['requestType'] == 'NEW_CUSTOMER' ? r['shopName'] : r['customerShopName'])}'), subtitle: Text('${titleCase(r['status'] as String?)} · ${dateText(r['requestedAt'])}'), onTap: () => context.go('/customer-requests')))),
      ]),
    ]));
  }
}
