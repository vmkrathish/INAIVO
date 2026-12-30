import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

/// The salesmen of a vehicle as [{id, name}]. Empty when nobody is assigned.
List<Json> salesmenOf(Json v) => rows(v['salesmen']);

/// Multi-select of active salesmen. Returns the chosen ids, or null when cancelled.
Future<Set<String>?> pickSalesmen(BuildContext context, {required String vehicleName, required List<Json> salesmen, required Set<String> current}) {
  final chosen = {...current};
  return showModalBottomSheet<Set<String>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (c) => StatefulBuilder(builder: (c, setSheet) => SafeArea(
    child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * .75), child: Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(title: Text('Salesmen for $vehicleName', style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${chosen.length} selected. A salesman can work on more than one vehicle.')),
      Flexible(child: ListView(shrinkWrap: true, children: [
        for (final u in salesmen) CheckboxListTile(key: ValueKey('pick-${u['id']}'), value: chosen.contains('${u['id']}'), title: Text(s(u['fullName'])),
          onChanged: (on) => setSheet(() => on == true ? chosen.add('${u['id']}') : chosen.remove('${u['id']}'))),
      ])),
      Padding(padding: const EdgeInsets.all(12), child: ActionRow([
        actionButton('Save assignment', () => Navigator.pop(c, chosen), primary: true),
        actionButton('Cancel', () => Navigator.pop(c), icon: Icons.close),
      ])),
    ])))));
}

String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _dayTitle(Object? iso) { final p = '$iso'.split('-'); return p.length == 3 ? '${p[2]}-${p[1]}-${p[0]}' : '$iso'; }
String _count(Object? v) => v == null ? 'Not available' : '${whole(v)} pcs';
String _qtyOf(Json i) => casesText(n(i['pieces']), i['perCase'] == null ? null : n(i['perCase']));

/// Day-by-day history of one vehicle (GET /inventory/vehicles/{id}/history). Quantities only: no prices or amounts.
class VehicleHistoryScreen extends ConsumerStatefulWidget {
  final String id;
  const VehicleHistoryScreen({super.key, required this.id});
  @override ConsumerState<VehicleHistoryScreen> createState() => _VehicleHistoryState();
}

class _VehicleHistoryState extends ConsumerState<VehicleHistoryScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await _fetch();
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  DateTime? _day;
  late Future<Json> _f = _fetch();
  Future<Json> _fetch() => ref.read(apiProvider).map('/inventory/vehicles/${widget.id}/history', query: _day == null ? null : {'from': _iso(_day!), 'to': _iso(_day!)});
  void _reload() => setState(() { _f = _fetch(); });

  Future<void> _pick() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _day ?? now, firstDate: DateTime(2020), lastDate: now);
    if (d != null && mounted) { _day = d; _reload(); }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(future: _f, builder: (c, snap) {
    final data = snap.data, v = (data?['vehicle'] as Map?)?.cast<String, dynamic>();
    return PageScaffold(title: 'Vehicle history', subtitle: v == null ? 'Loading, sales and returns, day by day' : '${s(v['vehicleName'])} · ${s(v['registrationNumber'])}',
      actions: [
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: _pick, icon: const Icon(Icons.event, size: 18), label: Text(_day == null ? 'Choose date' : _dayTitle(_iso(_day!)))),
        if (_day != null) TextButton(onPressed: () { _day = null; _reload(); }, child: const Text('Last 31 days')),
      ],
      child: snap.hasError ? ErrorPanel(snap.error!, onRetry: _reload)
          : snap.connectionState != ConnectionState.done || data == null ? const LoadingPanel()
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(salesmenOf(data).isEmpty ? 'No salesman assigned now' : 'Assigned now: ${salesmenOf(data).map((x) => s(x['name'])).join(', ')}',
                  style: const TextStyle(fontWeight: FontWeight.w600))),
              if (rows(data['days']).isEmpty) const EmptyState(title: 'No activity', body: 'Nothing was loaded, sold or returned on this vehicle in these days.', icon: Icons.history),
              for (final d in rows(data['days'])) Padding(padding: const EdgeInsets.only(bottom: 14), child: _DayCard(day: d)),
            ]));
  });
}

class _DayCard extends ConsumerWidget {
  final Json day;
  const _DayCard({required this.day});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sum = (day['summary'] as Map?)?.cast<String, dynamic>() ?? {}, loads = rows(day['loads']), bills = rows(day['bills']), orders = rows(day['orders']);
    final canBill = canDo(ref, 'invoice:read'), canOrder = canDo(ref, 'order:read');
    return SectionCard(title: _dayTitle(day['date']), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FactList([
        ('Opening stock', txt(_count(sum['openingPieces']))), ('Loaded', txt(_count(sum['loadedPieces']))), ('Sold from vehicle', txt(_count(sum['soldPieces']))),
        ('Billed on dispatch', txt(_count(sum['dispatchBilledPieces']))), ('Complimentary', txt(_count(sum['complimentaryPieces']))),
        ('Unloaded', txt(_count(sum['unloadedPieces']))), ('Closing stock', txt(_count(sum['closingPieces']))),
      ]),
      if (sum['closingPieces'] == null) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Sold and closing stock are not available: some dispatch bills of this day are not recorded in the vehicle stock.',
          style: TextStyle(fontSize: 12, color: InaivoColors.inkMuted))),
      for (final l in loads) _Entry(
        title: '${l['direction'] == 'UNLOAD' ? 'Unloading' : 'Loading'} ${s(l['number'], '')}', subtitle: '${dateText(l['at'], time: true)} · ${titleCase(l['status'] as String?)}',
        facts: ['Created by ${s(l['createdBy'])}', if (l['approvedBy'] != null) 'Approved by ${s(l['approvedBy'])}'], items: rows(l['items'])),
      for (final b in bills) _Entry(
        title: s(b['shop']), subtitle: 'Bill ${s(b['invoiceNumber'])} · ${s(b['dispatchNumber'])} · ${titleCase(b['status'] as String?)}',
        facts: ['Salesman ${s(b['salesman'])}', if (b['orderNumber'] != null) 'Order ${s(b['orderNumber'])}'], items: rows(b['items']),
        actions: [
          if (canBill) ('View bill', () => context.push('/invoices/${b['invoiceId']}')),
          if (canOrder && b['orderId'] != null) ('Open order', () => context.push('/orders/${b['orderId']}')),
        ]),
      for (final o in orders) _Entry(
        title: s(o['shop']), subtitle: 'Order ${s(o['orderNumber'])} · ${dateText(o['at'], time: true)} · ${titleCase(o['status'] as String?)}',
        facts: ['Salesman ${s(o['salesman'])}', for (final i in rows(o['invoices'])) 'Bill ${s(i['invoiceNumber'])}'], items: rows(o['items']),
        actions: [
          if (canOrder) ('Open order', () => context.push('/orders/${o['orderId']}')),
          if (canBill) for (final i in rows(o['invoices'])) ('View bill ${s(i['invoiceNumber'])}', () => context.push('/invoices/${i['invoiceId']}')),
        ]),
    ]));
  }
}

class _Entry extends StatelessWidget {
  final String title, subtitle; final List<String> facts; final List<Json> items; final List<(String, VoidCallback)> actions;
  const _Entry({required this.title, required this.subtitle, required this.facts, required this.items, this.actions = const []});
  @override
  Widget build(BuildContext context) => ExpansionTile(tilePadding: EdgeInsets.zero, childrenPadding: const EdgeInsets.only(bottom: 8), expandedCrossAxisAlignment: CrossAxisAlignment.start,
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(subtitle, style: const TextStyle(fontSize: 13, color: InaivoColors.inkMuted)),
    children: [
      for (final f in facts) Text(f, style: const TextStyle(fontSize: 13, color: InaivoColors.inkMuted)),
      for (final i in items) Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
        Expanded(child: Text('${s(i['name'])}${i['complimentary'] == true ? ' (complimentary)' : ''}')),
        Text(_qtyOf(i), style: const TextStyle(fontWeight: FontWeight.w600)),
      ])),
      if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: ActionRow([for (final a in actions) actionButton(a.$1, a.$2, icon: Icons.open_in_new)])),
    ]);
}
