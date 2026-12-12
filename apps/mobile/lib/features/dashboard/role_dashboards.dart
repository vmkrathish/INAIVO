import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/hover.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../shell/notifications.dart';
import 'dashboard_screen.dart' show godownSplitLines;

String _greeting() { final h = DateTime.now().hour; return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening'; }

/// A big, tappable work tile: what needs doing, and how many.
class _Tile extends StatelessWidget {
  final String to, label; final IconData icon; final Object value; final String? hint; final bool hot;
  const _Tile({required this.to, required this.icon, required this.label, required this.value, this.hint, this.hot = false});
  @override
  Widget build(BuildContext context) => Semantics(button: true, label: '$label: $value', child: HoverLift(radius: 14, hoverBorder: hot ? null : InaivoColors.forest, child: Material(color: hot ? InaivoColors.amberTint : Colors.white, borderRadius: BorderRadius.circular(14), child: InkWell(borderRadius: BorderRadius.circular(14), onTap: () => context.go(to),
    child: Container(constraints: const BoxConstraints(minHeight: 84), padding: const EdgeInsets.all(14), decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: hot ? InaivoColors.amber : InaivoColors.line)),
      child: Row(children: [Icon(icon, color: hot ? InaivoColors.amber : InaivoColors.forest), const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [Text('$value', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: InaivoColors.ink)), Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)), if (hint != null) Text(hint!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12))]))]))))));
}

class _Shortcuts extends StatelessWidget {
  final List<(IconData, String, String)> items;
  const _Shortcuts(this.items);
  @override
  Widget build(BuildContext context) => SectionCard(title: 'Shortcuts', child: Wrap(spacing: 8, runSpacing: 8, children: [for (final (i, l, p) in items) ActionChip(avatar: Icon(i, size: 18), label: Text(l), onPressed: () => context.go(p))]));
}

final _countsProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/requests/counts'));
final _stockSummaryProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/inventory/stock', query: {'limit': 1}));
final _pendingInwardsProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/inventory/inwards', query: {'status': 'PENDING', 'limit': 1}));
final _billsProvider = FutureProvider.autoDispose.family<Json, bool>((ref, waiting) => ref.watch(apiProvider).map('/bill-requests', query: {if (waiting) 'status': 'SUBMITTED', 'limit': 5}));
final _custReqProvider = FutureProvider.autoDispose.family<Json, bool>((ref, waiting) => ref.watch(apiProvider).map('/customer-requests', query: {if (waiting) 'status': 'PENDING', 'limit': 5}));
final _myStockProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/inventory/my-stock'));
final _dayProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/sales/dashboard'));

Widget _hero(String kicker, String title, String line, List<Widget> actions) => Container(width: double.infinity, padding: const EdgeInsets.all(18), margin: const EdgeInsets.only(bottom: 16),
  decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(14)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(kicker.toUpperCase(), style: const TextStyle(color: InaivoColors.forest, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1)), const SizedBox(height: 4),
    Text(title, style: InaivoType.textTitle.copyWith(fontSize: 22, fontWeight: FontWeight.w700, color: InaivoColors.forest)), const SizedBox(height: 4), Text(line), const SizedBox(height: 12), Wrap(spacing: 8, runSpacing: 8, children: actions)]));

Widget _list(AsyncValue<Json> q, VoidCallback retry, String empty, ListTile Function(Json) row) => q.when(loading: () => const LoadingPanel(), error: (e, _) => ErrorPanel(e, onRetry: retry),
  data: (d) => rows(d['items']).isEmpty ? EmptyState(title: empty, icon: Icons.check_circle_outline) : Column(children: [for (final r in rows(d['items'])) row(r)]));

/// Office staff: a work queue of what is waiting for the office today, and the shortcuts to do it. Same data as the web office dashboard.
class OfficeDashboard extends ConsumerWidget {
  const OfficeDashboard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider)!, counts = ref.watch(_countsProvider), c = counts.valueOrNull ?? const <String, dynamic>{}, stock = ref.watch(_stockSummaryProvider).valueOrNull, inwards = ref.watch(_pendingInwardsProvider).valueOrNull;
    final sum = (stock?['summary'] as Map?)?.cast<String, dynamic>(), todo = n(c['billRequestsAwaiting']) + n(c['billRequestsToPost']) + n(c['customerRequestsPending']);
    String v(Object? x) => x == null ? '–' : '$x';
    return PageScaffold(title: '${_greeting()}, ${user.fullName.split(' ').first}', subtitle: counts.isLoading ? 'Checking what is waiting…' : todo == 0 ? 'Nothing is waiting for you right now.' : '$todo ${todo == 1 ? 'item is' : 'items are'} waiting for the office.',
      actions: [   // the web office hero actions
        FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/inventory/inwards'), icon: const Icon(Icons.move_to_inbox_outlined), label: const Text('Record stock inward')),
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/inventory/vehicles'), icon: const Icon(Icons.local_shipping_outlined), label: const Text('Load a vehicle')),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const NotificationsCard(),   // the web office dashboard shows the person's notifications first
      if (counts.hasError) ErrorPanel(counts.error!, onRetry: () => ref.invalidate(_countsProvider)),
      ResponsiveGrid(maxColumns: 3, tabletColumns: 2, children: [
        _Tile(to: '/bill-requests', icon: Icons.receipt_long_outlined, label: 'Bill requests to review', value: v(c['billRequestsAwaiting']), hot: n(c['billRequestsAwaiting']) > 0),
        _Tile(to: '/bill-requests', icon: Icons.check_circle_outline, label: 'Approved, ready to bill', value: v(c['billRequestsToPost']), hot: n(c['billRequestsToPost']) > 0),
        _Tile(to: '/customer-requests', icon: Icons.person_add_alt_outlined, label: 'Customer requests', value: v(c['customerRequestsPending']), hot: n(c['customerRequestsPending']) > 0),
        _Tile(to: '/inventory/inwards', icon: Icons.move_to_inbox_outlined, label: 'Stock inwards pending', value: v(inwards?['total'])),
        _Tile(to: '/inventory/stock', icon: Icons.warehouse_outlined, label: 'Godown stock (pieces)', value: sum == null ? '–' : whole(sum['totalPieces']), hint: sum == null ? null : '${n(sum['low'])} low · ${n(sum['outOfStock'])} finished\n${godownSplitLines({'godownCases': sum['totalCases'], 'godownLoosePieces': sum['totalLoosePieces']}).join('\n')}'),
        const _Tile(to: '/orders', icon: Icons.shopping_cart_outlined, label: 'Orders', value: 'Open'),
      ]),
      const SizedBox(height: 16),
      ResponsiveGrid(maxColumns: 2, tabletColumns: 2, children: [
        SectionCard(title: 'Bill requests waiting', trailing: TextButton(onPressed: () => context.go('/bill-requests'), child: const Text('See all')),
          child: _list(ref.watch(_billsProvider(true)), () => ref.invalidate(_billsProvider), 'All caught up', (b) => ListTile(contentPadding: EdgeInsets.zero, title: Text('${s(b['requestNumber'])} · ${s(b['shopName'], 'Shop')}'), subtitle: Text('${s(b['salesmanName'])} · ${whole(b['pieces'])} pieces · ${dateText(b['submittedAt'], time: true)}'), onTap: () => context.go('/bill-requests/${b['id']}')))),
        SectionCard(title: 'Customer requests waiting', trailing: TextButton(onPressed: () => context.go('/customer-requests'), child: const Text('See all')),
          child: _list(ref.watch(_custReqProvider(true)), () => ref.invalidate(_custReqProvider), 'All caught up', (r) => ListTile(contentPadding: EdgeInsets.zero, title: Text('${s(r['requestNumber'])} · ${r['requestType'] == 'NEW_CUSTOMER' ? 'New: ${s(r['shopName'], '')}' : 'Location: ${s(r['customerShopName'], '')}'}'), subtitle: Text('${s(r['requestedByName'])} · ${dateText(r['requestedAt'], time: true)}'), onTap: () => context.go('/customer-requests')))),
      ]),
      const SizedBox(height: 16),
      const _Shortcuts([(Icons.swap_horiz, 'Stock movements', '/inventory/movements'), (Icons.report_problem_outlined, 'Damage & adjustments', '/inventory/adjustments'), (Icons.trending_up, 'Stock reports', '/inventory/reports'), (Icons.storefront_outlined, 'Customers', '/customers'), (Icons.undo, 'Returns', '/returns'), (Icons.inventory_2_outlined, 'Products', '/products'), (Icons.description_outlined, 'Invoices', '/invoices')]),
    ]));
  }
}

/// Salesman: my day. My vehicle, my open requests and the next thing to do. No prices and nothing about other salesmen.
class SalesmanDashboard extends ConsumerWidget {
  const SalesmanDashboard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider)!, stock = ref.watch(_myStockProvider), counts = ref.watch(_countsProvider).valueOrNull ?? const <String, dynamic>{}, day = ref.watch(_dayProvider).valueOrNull;
    final d = stock.valueOrNull, flow = rows(d?['flow']), vehicle = (d?['vehicle'] as Map?)?.cast<String, dynamic>();
    final free = flow.fold<int>(0, (t, f) => t + n(f['availablePieces'])), sold = flow.fold<int>(0, (t, f) => t + n(f['sold']));
    String v(Object? x) => x == null ? '–' : '$x';
    return PageScaffold(title: '${_greeting()}, ${user.fullName.split(' ').first}', subtitle: vehicle != null ? '${whole(free)} pieces are free on your vehicle.' : stock.isLoading ? 'Loading your day…' : 'No vehicle is assigned to you yet. Ask the office.',
      actions: [   // the web "My day" hero actions: shown with or without a vehicle
        FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/bill-requests/new'), icon: const Icon(Icons.add), label: const Text('New bill request')),
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/customer-requests'), icon: const Icon(Icons.storefront_outlined), label: const Text('Customer requests')),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (stock.hasError) ErrorPanel(stock.error!, onRetry: () => ref.invalidate(_myStockProvider)),
      if (vehicle != null) _hero('${s(vehicle['vehicleName'])} · ${s(vehicle['registrationNumber'])}', 'My day', '${whole(free)} free · ${whole(sold)} sold so far', []),
      ResponsiveGrid(maxColumns: 3, tabletColumns: 2, children: [
        _Tile(to: '/my-stock', icon: Icons.local_shipping_outlined, label: 'Free on my vehicle (pieces)', value: stock.isLoading ? '–' : whole(free)),
        _Tile(to: '/my-stock', icon: Icons.shopping_cart_outlined, label: 'Sold so far (pieces)', value: stock.isLoading ? '–' : whole(sold)),
        _Tile(to: '/bill-requests', icon: Icons.description_outlined, label: 'Drafts to finish', value: v(counts['billRequestsDraft']), hot: n(counts['billRequestsDraft']) > 0),
        _Tile(to: '/bill-requests', icon: Icons.schedule, label: 'Waiting for the office', value: v(counts['billRequestsOpen'])),
        _Tile(to: '/customer-requests', icon: Icons.person_add_alt_outlined, label: 'Customer requests pending', value: v(counts['customerRequestsPending'])),
        _Tile(to: '/closing', icon: Icons.event_available_outlined, label: 'Daily closing', value: day == null ? '–' : day['closing'] != null ? 'Done' : 'Not done', hint: (day?['closing'] as Map?)?['closingNumber'] as String?, hot: day != null && day['closing'] == null),
      ]),
      const SizedBox(height: 16),
      ResponsiveGrid(maxColumns: 2, tabletColumns: 2, children: [
        SectionCard(title: 'My bill requests', trailing: TextButton(onPressed: () => context.go('/bill-requests'), child: const Text('See all')),
          child: _list(ref.watch(_billsProvider(false)), () => ref.invalidate(_billsProvider), 'No bill requests yet', (b) => ListTile(contentPadding: EdgeInsets.zero, title: Text('${s(b['requestNumber'])} · ${s(b['shopName'], 'Shop')}'), subtitle: Text('${titleCase(b['status'] as String?)} · ${whole(b['pieces'])} pieces · ${dateText(b['updatedAt'])}'), onTap: () => context.go('/bill-requests/${b['id']}')))),
        SectionCard(title: 'My customer requests', trailing: TextButton(onPressed: () => context.go('/customer-requests'), child: const Text('See all')),
          child: _list(ref.watch(_custReqProvider(false)), () => ref.invalidate(_custReqProvider), 'No customer requests', (r) => ListTile(contentPadding: EdgeInsets.zero, title: Text('${s(r['requestNumber'])} · ${s(r['requestType'] == 'NEW_CUSTOMER' ? r['shopName'] : r['customerShopName'])}'), subtitle: Text('${titleCase(r['status'] as String?)} · ${dateText(r['requestedAt'])}'), onTap: () => context.go('/customer-requests')))),
      ]),
      const SizedBox(height: 16),
      const _Shortcuts([(Icons.warehouse_outlined, 'My stock & movements', '/my-stock'), (Icons.storefront_outlined, 'My customers', '/customers'), (Icons.shopping_cart_outlined, 'My orders', '/orders'), (Icons.undo, 'My returns', '/returns'), (Icons.event_available_outlined, 'Daily closing', '/closing'), (Icons.inventory_2_outlined, 'Products', '/products')]),
    ]));
  }
}
