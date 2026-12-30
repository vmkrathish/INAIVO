import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../reports/report_qty.dart';
import 'line_sale.dart';
import 'load_screens.dart' show loadPagePath;
import 'vehicle_day_data.dart';
import 'vehicle_sheets.dart';

/// Daily closing: what a vehicle took out, what came back, and the value of the difference.
class VehicleDayScreen extends ConsumerStatefulWidget {
  final String? vehicleId; final DateTime? date;
  const VehicleDayScreen({super.key, this.vehicleId, this.date});
  @override ConsumerState<VehicleDayScreen> createState() => _VehicleDayState();
}

class _VehicleDayState extends ConsumerState<VehicleDayScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final list = await ref.read(apiProvider).list('/inventory/vehicles');
    final live = list.where((v) => v['active'] == true).toList();
    final day = live.isEmpty ? null : await _load(live.firstWhere((x) => '${x['id']}' == _vehicle, orElse: () => live.first));
    if (mounted) setState(() { _vehicles = SynchronousFuture(list); _f = day == null ? null : SynchronousFuture(day); });
  }

  late DateTime _day = widget.date ?? indiaToday();
  late String? _vehicle = widget.vehicleId;
  late Future<List<Json>> _vehicles = ref.read(apiProvider).list('/inventory/vehicles');
  Future<VehicleDay>? _f;

  Future<VehicleDay> _load(Json v) => loadVehicleDay(ref.read(apiProvider), v, _day, money: canDo(ref, 'payment:verify'));

  Future<void> _pick() async {
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2026), lastDate: indiaToday());
    if (d != null && mounted) setState(() { _day = d; _f = null; });
  }

  String _cases((int, int) x) => reportCasesText(x.$1, x.$2);

  Widget _figure(String label, String value, {Color? color}) => Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)),
        Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: color)),
      ]));

  Widget _money(String label, double value, {Color color = Colors.white}) => Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
        Expanded(child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 13))),
        Text(rupees(value), style: TextStyle(fontWeight: FontWeight.w800, color: color)),
      ]));

  Widget _count(String label, String value) => Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 11.5, color: Colors.white70)),
        Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white)),
      ]));

  Widget _note(String text) => Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFFFDF1CF), borderRadius: BorderRadius.circular(12)),
      child: Text(text, style: const TextStyle(color: Color(0xFF7A5300), fontSize: 13, fontWeight: FontWeight.w600)));

  Widget _product(DayRow r) => Container(key: ValueKey('day-${r.id}'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          Text(r.value(r.wentOut) == null ? 'No price' : rupees(r.value(r.wentOut)!), style: const TextStyle(fontWeight: FontWeight.w800, color: InaivoColors.forest)),
        ]),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [_figure('Taken', reportQtyText(r.taken, r.per)), _figure('Returned', reportQtyText(r.returned, r.per)), _figure('Went out', reportQtyText(r.wentOut, r.per), color: InaivoColors.forest)]),
        if (r.notRecorded > 0 || r.removed > 0) ...[
          const Divider(height: 18),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [_figure('Delivery recorded', reportQtyText(r.delivered, r.per)), _figure('Not recorded', reportQtyText(r.notRecorded, r.per), color: r.notRecorded > 0 ? InaivoColors.brick : null),
            if (r.removed > 0) _figure('Stock correction', reportQtyText(r.removed, r.per), color: InaivoColors.brick)]),
        ],
      ]));

  Widget _body(Json v, VehicleDay d) {
    if (d.rows.isEmpty) return const EmptyState(title: 'Nothing on this day', body: 'This vehicle carried no stock on this date.', icon: Icons.local_shipping_outlined);
    final returned = d.cases((r) => r.returned), notRecorded = d.value((r) => r.notRecorded);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.pendingUnloads > 0) _note('An unload is waiting for approval. Approve it first, then these figures will be correct.')
      else if (returned.$1 + returned.$2 == 0) _note('No unload is approved for this day, so everything taken is counted as gone out.'),
      Container(key: const Key('day-value'), padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: InaivoColors.forest, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Value to be accounted for', style: TextStyle(color: Colors.white70, fontSize: 13)),
          Text(rupees(d.value((r) => r.wentOut)), style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
          Text('${_cases(d.cases((r) => r.wentOut))} went out · retailer price', style: const TextStyle(color: Colors.white, fontSize: 13)),
          const Divider(height: 20, color: Colors.white24),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [_count('Taken', _cases(d.cases((r) => r.taken))), _count('Returned', _cases(returned))]),
          // shown only when something is missing: otherwise it is the same figure as the value above
          if (notRecorded > 0) ...[const SizedBox(height: 8), _money('Delivered or line sold', d.value((r) => r.delivered)), _money('Not recorded (check with salesman)', notRecorded, color: const Color(0xFFFFD58A))],
          if (d.collected != null) ...[const SizedBox(height: 8), _money('Money received from salesman that day', d.collected!),
            if ((d.collected! - d.value((r) => r.delivered)).abs() >= 1) const Text('Money can include old dues and leave out credit bills.', style: TextStyle(fontSize: 12, color: Colors.white60))],
        ])),
      if (d.unpriced) Padding(padding: const EdgeInsets.only(top: 10), child: _note('Some products have no price, so their value is not included.')),
      const SizedBox(height: 10),
      SheetButtons(fileName: 'Vehicle-${isoDay(_day)}.pdf', build: (agency) => buildVehicleDaySheet(d, v, _day, agency: agency)),
      const SizedBox(height: 14),
      const Text('Product wise', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const SizedBox(height: 8),
      LayoutBuilder(builder: (c, box) {
        final two = box.maxWidth >= 640, width = two ? (box.maxWidth - 10) / 2 : box.maxWidth;
        return Wrap(spacing: 10, children: [for (final r in d.rows) SizedBox(width: width, child: _product(r))]);
      }),
    ]);
  }

  @override
  Widget build(BuildContext context) => PageScaffold(title: 'Taken vs returned', subtitle: 'What went out on the vehicle and what came back',
        actions: [
          OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(130, 44)), onPressed: _pick, icon: const Icon(Icons.event, size: 18), label: Text(dateText(isoDay(_day)))),
          TextButton.icon(onPressed: () => context.go('/closing'), icon: const Icon(Icons.arrow_back), label: const Text('Daily closing')),
        ],
        child: FutureBuilder<List<Json>>(future: _vehicles, builder: (c, snap) {
          if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _vehicles = ref.read(apiProvider).list('/inventory/vehicles'); }));
          if (!snap.hasData) return const LoadingPanel();
          final live = snap.data!.where((v) => v['active'] == true).toList();
          if (live.isEmpty) return const Text('There is no active vehicle yet.');
          final v = live.firstWhere((x) => '${x['id']}' == _vehicle, orElse: () => live.first);
          _f ??= _load(v);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final x in live) ChoiceChip(label: Text('${s(x['vehicleName'])} · ${s(x['salesmanName'], 'no salesman')}'), selected: identical(x, v), onSelected: (_) => setState(() { _vehicle = '${x['id']}'; _f = null; })),
            ]),
            const SizedBox(height: 12),
            FutureBuilder<VehicleDay>(key: ValueKey('${v['id']}-${isoDay(_day)}'), future: _f, builder: (c, day) {
              if (day.hasError) return ErrorPanel(day.error!, onRetry: () => setState(() { _f = null; }));
              if (day.connectionState != ConnectionState.done || !day.hasData) return const LoadingPanel();
              return _body(v, day.data!);
            }),
            if (canDo(ref, 'closing:review')) LineSalesDay(key: ValueKey('ls-${v['id']}-${isoDay(_day)}'), vehicleId: '${v['id']}', date: isoDay(_day), hideWhenEmpty: true, compact: true, padding: const EdgeInsets.only(top: 12)),
            if (canDo(ref, 'inventory:write')) ...[
              const SizedBox(height: 12),
              FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 48)), icon: const Icon(Icons.download_outlined), label: const Text('Unload this vehicle'),
                  onPressed: () => context.go(loadPagePath(v['id'], 'UNLOAD'))),
            ],
          ]);
        }),
      );
}
