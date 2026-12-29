import '../../data/live_providers.dart';
import 'package:flutter/material.dart';
import '../common/location_name.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/hover.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'line_sale.dart';
import 'vehicle_load.dart';
import 'load_rounds.dart';
import 'load_screens.dart';
import '../common/qty_fields.dart';
import 'qty_lines.dart';
import 'stock_screens.dart';
import 'vehicle_history.dart';
import 'my_stock_views.dart';

// ---------------------------------------------------------------- Vehicles & loading
class VehiclesScreen extends ConsumerStatefulWidget {
  const VehiclesScreen({super.key});
  @override ConsumerState<VehiclesScreen> createState() => _VehiclesState();
}
class _VehiclesState extends ConsumerState<VehiclesScreen> {
  String _tab = 'vehicles'; String? _status; int _gen = 0;
  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'vehicle:manage'), write = canDo(ref, 'inventory:write');
    return PageScaffold(title: 'Vehicles & Loading', subtitle: 'Each vehicle is a mobile godown. Stock moves between the godown and a vehicle only through an approved loading or unloading.',
      actions: [
        if (manage) OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => _addVehicle(context), icon: const Icon(Icons.add), label: const Text('Add vehicle')),
        if (write) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/inventory/loads/new'), icon: const Icon(Icons.swap_vert), label: const Text('Load / unload'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChoiceRow(options: const [('vehicles', 'Vehicles'), ('loads', 'Loading requests')], value: _tab, onChanged: (v) => setState(() => _tab = v ?? 'vehicles')), const SizedBox(height: 12),
        if (_tab == 'vehicles') _VehicleList(key: ValueKey(_gen), manage: manage, onChanged: () => setState(() => _gen++))
        else ...[
          ChoiceRow(options: const [(null, 'All'), ('PENDING', 'Pending'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 12),
          PagedList(path: '/inventory/loads', query: {'status': _status}..removeWhere((_, v) => v == null), emptyTitle: 'No loads yet',
            combine: combineLoadRows, itemBuilder: (c, r) => r['rounds'] == null ? LoadRequestCard(r) : LoadTripCard(r)),
        ],
      ]));
  }

  Future<void> _addVehicle(BuildContext context) async {
    final reg = TextEditingController(), name = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: const Text('Add vehicle'), scrollable: true, content: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: reg, textCapitalization: TextCapitalization.characters, maxLength: 30, decoration: deco('Registration number')), TextField(controller: name, maxLength: 80, decoration: deco('Vehicle name'))]),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Add'))]));
    final r = reg.text.trim(), nm = name.text.trim(); reg.dispose(); name.dispose();
    if (ok != true || !context.mounted) return;
    await runAction(context, () => ref.read(apiProvider).post('/inventory/vehicles', {'registrationNumber': r, 'vehicleName': nm}), success: 'Vehicle added.', done: () => setState(() => _gen++));
  }
}

class _VehicleList extends ConsumerStatefulWidget {
  final bool manage; final VoidCallback onChanged;
  const _VehicleList({super.key, required this.manage, required this.onChanged});
  @override ConsumerState<_VehicleList> createState() => _VehicleListState();
}
class _VehicleListState extends ConsumerState<_VehicleList> with PullRefresh {
  late Future<List<Json>> _f = _fetch(); List<Json>? _last;
  Future<List<Json>> _fetch() async => _last = await ref.read(apiProvider).list('/inventory/vehicles');
  @override Future<void> onPullRefresh() async { final d = await _fetch(); if (mounted) setState(() { _f = Future.value(d); }); }
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(future: _f, initialData: _last, builder: (c, snap) {
    if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _fetch(); }));
    if (!snap.hasData) return const LoadingPanel();
    if (snap.data!.isEmpty) return const EmptyState(title: 'No vehicles yet', icon: Icons.local_shipping_outlined);
    return Column(children: [for (final v in snap.data!) Padding(padding: const EdgeInsets.only(bottom: 10), child: _VehicleCard(v: v, manage: widget.manage, onAssign: () => _manage(v), onStock: () => _stock(v)))]);
  });

  /// What is on this vehicle right now (GET /inventory/vehicles/{id}/stock), as the web "Stock" button shows it.
  Future<void> _stock(Json v) => showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true, builder: (c) => _VehicleStockSheet(vehicle: v));

  Future<void> _manage(Json v) async {
    final men = await ref.read(apiProvider).map('/users', query: {'role': 'SALESMAN', 'status': 'ACTIVE', 'limit': 100}).catchError((_) => <String, dynamic>{'items': <dynamic>[]});
    if (!mounted) return;
    if (v['salesmen'] != null) {   // a server with several salesmen per vehicle
      final current = {for (final x in salesmenOf(v)) '${x['id']}'};
      final chosen = await pickSalesmen(context, vehicleName: s(v['vehicleName']), salesmen: rows(men['items']), current: current);
      if (chosen == null || !mounted || (chosen.length == current.length && chosen.containsAll(current))) return;
      await runAction(context, () => ref.read(apiProvider).put('/inventory/vehicles/${v['id']}/salesmen', {'salesmanIds': chosen.toList()}),
        success: 'Assignment saved.', done: () { setState(() { _f = ref.read(apiProvider).list('/inventory/vehicles'); }); widget.onChanged(); });
      return;
    }
    final pick = await showModalBottomSheet<String>(context: context, showDragHandle: true, builder: (c) => SafeArea(child: ListView(shrinkWrap: true, children: [
      ListTile(title: Text('Assign salesman to ${s(v['vehicleName'])}', style: const TextStyle(fontWeight: FontWeight.w700))),
      for (final u in rows(men['items'])) ListTile(leading: const Icon(Icons.person_outline), title: Text(s(u['fullName'])), onTap: () => Navigator.pop(c, '${u['id']}')),
      if (v['salesmanId'] != null) ListTile(leading: const Icon(Icons.person_off_outlined, color: InaivoColors.brick), title: const Text('Remove current salesman'), onTap: () => Navigator.pop(c, '-')),
    ])));
    if (pick == null || !mounted) return;
    await runAction(context, () => pick == '-' ? ref.read(apiProvider).delete('/inventory/vehicles/${v['id']}/salesman') : ref.read(apiProvider).put('/inventory/vehicles/${v['id']}/salesman', {'salesmanId': pick}),
      success: pick == '-' ? 'Salesman removed.' : 'Salesman assigned.', done: () { setState(() { _f = ref.read(apiProvider).list('/inventory/vehicles'); }); widget.onChanged(); });
  }
}

// ---------------------------------------------------------------- Movements
const movementLabels = {'INWARD_APPROVED': 'Stock inward', 'VEHICLE_LOAD_OUT': 'Loaded onto vehicle (out of godown)', 'VEHICLE_LOAD_IN': 'Loaded onto vehicle', 'VEHICLE_UNLOAD_OUT': 'Unloaded from vehicle',
  'VEHICLE_UNLOAD_IN': 'Unloaded into godown', 'DAMAGE_WRITE_OFF': 'Damaged', 'SHORTAGE_WRITE_OFF': 'Shortage', 'CORRECTION_ADD': 'Correction (added)', 'CORRECTION_REMOVE': 'Correction (removed)'};

class MovementsScreen extends ConsumerStatefulWidget {
  const MovementsScreen({super.key});
  @override ConsumerState<MovementsScreen> createState() => _MovementsState();
}
class _MovementsState extends ConsumerState<MovementsScreen> {
  String? _type, _from, _to;
  @override
  Widget build(BuildContext context) => PageScaffold(title: 'Stock Movements', subtitle: 'The permanent record of every change to stock. Entries are never edited or deleted: a mistake is fixed by a new, approved adjustment.',
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String?>(initialValue: _type, isExpanded: true, decoration: deco('Movement type'), items: [const DropdownMenuItem<String?>(value: null, child: Text('All types')), for (final e in movementLabels.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _type = v)),
      const SizedBox(height: 10),
      DateRangeRow(from: _from, to: _to, onFrom: (d) => setState(() => _from = d), onTo: (d) => setState(() => _to = d), onClear: () => setState(() { _from = null; _to = null; })),
      const SizedBox(height: 14),
      PagedList(path: '/inventory/movements', pageSize: 50, query: {'type': _type, 'from': _from, 'to': _to}..removeWhere((_, v) => v == null), emptyTitle: 'No movements for these filters',
        itemBuilder: (c, r) {
          final d = n(r['quantityDeltaPieces']);
          return RecordCard(title: s(r['productName']), subtitle: '${movementLabels[r['movementType']] ?? titleCase(r['movementType'] as String?)} · ${locationLabel(r['location'])}',
            trailing: Text('${d > 0 ? '+' : '-'}${describeQty(d.abs().toInt(), (r['casePieces'] as num?)?.toInt())}', style: TextStyle(fontWeight: FontWeight.w700, color: d < 0 ? InaivoColors.brick : InaivoColors.forest)), lines: ['${dateText(r['createdAt'], time: true)} · ${s(r['createdByName'])}${r['notes'] != null ? ' · ${r['notes']}' : ''}']);
        }),
    ]));
}

// ---------------------------------------------------------------- Damage & adjustments
const _kinds = {'DAMAGE': 'Damage', 'SHORTAGE': 'Shortage', 'CORRECTION_ADD': 'Correction (add)', 'CORRECTION_REMOVE': 'Correction (remove)'};
class AdjustmentsScreen extends ConsumerStatefulWidget {
  const AdjustmentsScreen({super.key});
  @override ConsumerState<AdjustmentsScreen> createState() => _AdjustmentsState();
}
class _AdjustmentsState extends ConsumerState<AdjustmentsScreen> {
  String? _status; int _gen = 0;
  @override
  Widget build(BuildContext context) {
    final write = canDo(ref, 'inventory:write'), approve = canDo(ref, 'inventory:approve');
    return PageScaffold(refreshable: false, title: 'Damage, Shortage & Adjustments', subtitle: 'Stock is never edited directly. A damage, shortage or correction is requested here and changes stock only after an administrator approves it.',
      actions: [if (write) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () async { final ok = await showDialog<bool>(context: context, builder: (_) => const _AdjustmentDialog()); if (ok == true) setState(() => _gen++); }, icon: const Icon(Icons.add), label: const Text('New adjustment'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChoiceRow(options: const [(null, 'All'), ('PENDING', 'Pending'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_gen$_status'), path: '/inventory/adjustments', query: {'status': _status}..removeWhere((_, v) => v == null), emptyTitle: 'No adjustments yet',
          itemBuilder: (c, r) => RecordCard(title: '${s(r['adjustmentNumber'])} · ${_kinds[r['kind']] ?? r['kind']}', subtitle: '${s(r['productName'])} · ${locationLabel(r['location'])}', trailing: chip(r['status'] as String?),
            lines: [mixedText(r['cases'], r['loosePieces'], r['quantityPieces']), s(r['reason']), 'Requested ${dateText(r['requestedAt'])} by ${s(r['requestedByName'])}${r['reviewNote'] != null ? ' · Review: ${r['reviewNote']}' : ''}'],
            chips: [if (r['status'] == 'PENDING' && approve) ...[
              ActionChip(avatar: const Icon(Icons.check_circle_outline, size: 18, color: InaivoColors.forest), label: const Text('Approve'), onPressed: () async { if (await decide(context, ref, '/inventory/adjustments/${r['id']}/decision', noun: 'adjustment', approve: true, effect: 'Approving applies this adjustment to the stock ledger now. It cannot be undone.')) setState(() => _gen++); }),
              ActionChip(avatar: const Icon(Icons.cancel_outlined, size: 18, color: InaivoColors.brick), label: const Text('Reject'), onPressed: () async { if (await decide(context, ref, '/inventory/adjustments/${r['id']}/decision', noun: 'adjustment', approve: false, effect: '')) setState(() => _gen++); })]])),
      ]));
  }
}

class _AdjustmentDialog extends ConsumerStatefulWidget {
  const _AdjustmentDialog();
  @override ConsumerState<_AdjustmentDialog> createState() => _AdjustmentDialogState();
}
class _AdjustmentDialogState extends ConsumerState<_AdjustmentDialog> {
  String? _location, _kind = 'DAMAGE'; Json? _product; final _cases = TextEditingController(), _loose = TextEditingController(), _reason = TextEditingController(); bool _busy = false;
  late final Future<List<Json>> _locs = ref.read(apiProvider).list('/inventory/locations');
  @override void dispose() { _cases.dispose(); _loose.dispose(); _reason.dispose(); super.dispose(); }
  int get _c => int.tryParse(_cases.text.trim()) ?? 0;
  int get _l => int.tryParse(_loose.text.trim()) ?? 0;
  int? get _per { final v = _product?['piecesPerCase']; return v == null || n(v) < 1 ? null : n(v); }
  // Taking stock out (damage, shortage, correction: remove) cannot exceed what is physically at that location; adding stock has no limit.
  Json? _held; bool _heldFailed = false;
  Future<void> _loadHeld() async {
    final id = _product?['id']; _held = null; _heldFailed = false;
    if (id == null) return;
    try { final d = await ref.read(apiProvider).map('/inventory/stock/$id'); if (mounted && _product?['id'] == id) setState(() => _held = d); } catch (_) { if (mounted) setState(() => _heldFailed = true); }
  }
  int? get _availAt {
    if (_kind == 'CORRECTION_ADD' || _product == null || _location == null) return null;
    if (_heldFailed) return 0;
    final d = _held; if (d == null) return null;
    for (final r in [...rows(d['godown']), ...rows(d['vehicles'])]) { if ('${r['locationId']}' == _location) return n(r['availablePieces'] ?? r['totalPieces']); }
    return 0;
  }
  bool get _ok => _location != null && _product != null && _c + _l > 0 && _reason.text.trim().length >= 3;
  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('New adjustment'), scrollable: true, content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
    FutureBuilder<List<Json>>(future: _locs, builder: (c, snap) => DropdownButtonFormField<String>(initialValue: _location, isExpanded: true, decoration: deco('Location', help: snap.hasError ? 'Locations could not be loaded' : null),
      items: [for (final l in (snap.data ?? const <Json>[]).where((l) => l['active'] == true)) DropdownMenuItem(value: '${l['id']}', child: Text(s(l['name']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _location = v))),
    const SizedBox(height: 10), DropdownButtonFormField<String>(initialValue: _kind, isExpanded: true, decoration: deco('Type'), items: [for (final e in _kinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))], onChanged: (v) => setState(() => _kind = v)),
    const SizedBox(height: 10), OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 48), alignment: Alignment.centerLeft), icon: const Icon(Icons.inventory_2_outlined), label: Text(_product == null ? 'Choose product' : s(_product!['name']), overflow: TextOverflow.ellipsis),
      onPressed: () async { final p = await pickProduct(context); if (p != null) { setState(() => _product = p); _loadHeld(); } }),
    const SizedBox(height: 10), QtyFields(cases: _cases, loose: _loose, perCase: _per, available: _availAt, where: 'at this location', disabled: _product == null, hideSummary: true, onChanged: () => setState(() {})),
    const SizedBox(height: 10), TextField(controller: _reason, maxLength: 500, maxLines: 2, onChanged: (_) => setState(() {}), decoration: deco('Reason', help: 'At least 3 characters')),
  ])), actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
    FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(110, 44)), onPressed: _ok && !_busy ? () async {
      setState(() => _busy = true);
      final ok = await runAction(context, () => ref.read(apiProvider).post('/inventory/adjustments', {'locationId': _location, 'productId': _product!['id'], 'kind': _kind, 'cases': _c, 'loose': _l, 'reason': _reason.text.trim()}), success: 'Submitted for approval.');
      if (!context.mounted) return;
      if (ok) { Navigator.pop(context, true); } else { setState(() => _busy = false); }
    } : null, child: Text(_busy ? 'Saving…' : 'Submit'))]);
}

final _myVehicleProvider = StateProvider.autoDispose<String?>((ref) => null);
final _myStockProvider = FutureProvider.autoDispose<Json>((ref) {
  final id = ref.watch(_myVehicleProvider);
  return ref.watch(apiProvider).map('/inventory/my-stock', query: id == null ? null : {'vehicleId': id});
});

// ---------------------------------------------------------------- My stock (salesman)
class MyStockScreen extends ConsumerStatefulWidget {
  const MyStockScreen({super.key});
  @override
  ConsumerState<MyStockScreen> createState() => _MyStockScreenState();
}

/// Salesman: his own vehicle only, in the web page's three tabs: Stock, Movement history (every change, newest first, paged by the server) and My sales (direct route sales).
/// Everything comes from /inventory/my-stock, /inventory/my-stock/movements and /sales; there are no prices anywhere.
class _MyStockScreenState extends ConsumerState<MyStockScreen> {
  String _tab = 'stock';
  final _stockKey = GlobalKey(), _billsKey = GlobalKey();

  void _jump(GlobalKey k) {
    final c = k.currentContext;
    if (c != null) Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 300), alignment: .02);
  }

  Widget _summary(Key key, String label, String value, IconData icon, VoidCallback onTap) => Expanded(child: Material(key: key, color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(14),
      child: InkWell(borderRadius: BorderRadius.circular(14), onTap: onTap, child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(icon, size: 16, color: InaivoColors.forest), const SizedBox(width: 6), Expanded(child: Text(label, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)))]),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      ])))));

  Widget _stockRow(Json r) {
    final per = (r['piecesPerCase'] as num?)?.toInt(), reserved = n(r['reservedPieces']), available = n(r['availablePieces']);
    return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s(r['productName']), style: const TextStyle(fontWeight: FontWeight.w700)),
        if (reserved > 0) Text('Reserved ${describeQty(reserved, per)}', style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
      ])),
      const SizedBox(width: 10),
      Flexible(child: Text(describeQty(available, per), textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: available > 0 ? InaivoColors.forest : InaivoColors.brick))),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(_myStockProvider);
    final head = value.valueOrNull, chosen = (head?['vehicle'] as Map?)?.cast<String, dynamic>();
    final lineSales = canDo(ref, 'sale:line');
    return PageScaffold(title: 'My stock', subtitle: 'What is on your vehicle',
      pinned: chosen == null ? null : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (rows(head!['vehicles']).length > 1) Padding(padding: const EdgeInsets.only(bottom: 10), child: ChoiceRow(options: [for (final x in rows(head['vehicles'])) ('${x['id']}', '${s(x['vehicleName'])} · ${s(x['registrationNumber'])}')],
          value: '${chosen['id']}', onChanged: (id) => ref.read(_myVehicleProvider.notifier).state = id))
        else Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('${s(chosen['vehicleName'])} · ${s(chosen['registrationNumber'])}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
        SegmentedTabs<String>(key: const ValueKey('my-stock-tabs'), options: const [('stock', 'Stock'), ('moves', 'Movement history'), ('bills', 'My sales')], value: _tab, onChanged: (t) => setState(() => _tab = t)),
      ]),
      child: AsyncView<Json>(value: value, onRetry: () => ref.invalidate(_myStockProvider), builder: (d) {
        final v = (d['vehicle'] as Map?)?.cast<String, dynamic>(), items = rows(d['items']), flow = rows(d['flow']);
        if (v == null) return const EmptyState(title: 'No vehicle assigned', body: 'Ask the office to assign a vehicle to you. Your stock will appear here once stock is loaded onto it.', icon: Icons.local_shipping_outlined);
        final load = ref.watch(vehicleLoadProvider('${v['id']}')).valueOrNull;
        // an older server sends movements without the case size: take it from the vehicle's own stock list
        final perCase = <String, int>{for (final r in [...flow, ...items]) if (r['piecesPerCase'] is num) '${r['productName']}': (r['piecesPerCase'] as num).toInt()};
        final toDeliver = load == null ? null : load.bills.length - load.billsDone;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_tab == 'stock') ...[
            Row(children: [
              _summary(const Key('sum-available'), 'Available to sell', _flowTotal(items, (r) => n(r['availablePieces'])), Icons.sell_outlined, () => _jump(_stockKey)),
              const SizedBox(width: 10),
              _summary(const Key('sum-bills'), 'Bills to deliver', toDeliver == null ? '…' : '$toDeliver', Icons.receipt_long_outlined, () => _jump(_billsKey)),
            ]),
            // always in the same place; when it cannot be used, it says why
            const SizedBox(height: 12),
            FilledButton.icon(key: const Key('new-line-bill'), style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              onPressed: lineSales && items.any((r) => n(r['availablePieces']) > 0) ? () => context.go('/line-sale?vehicle=${v['id']}') : null,
              icon: const Icon(Icons.add_shopping_cart), label: const Text('New line bill')),
            if (!lineSales || !items.any((r) => n(r['availablePieces']) > 0)) Padding(padding: const EdgeInsets.only(top: 6), child: Text(
              !lineSales ? 'Not switched on yet. It works after the server update.' : 'No extra stock on this vehicle to sell.',
              textAlign: TextAlign.center, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
            const SizedBox(height: 14),
            SectionCard(key: _stockKey, title: 'Available stock', subtitle: 'Extra stock on your vehicle', child: items.isEmpty ? const Text('No extra stock on the vehicle now.', style: TextStyle(color: InaivoColors.inkMuted))
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = 0; i < items.length; i++) ...[if (i > 0) const Divider(height: 1), _stockRow(items[i])]])),
            const SizedBox(height: 16),
            KeyedSubtree(key: _billsKey, child: VehicleLoadView(vehicleId: '${v['id']}')),
            if (flow.isNotEmpty) ...[const SizedBox(height: 16), Card(margin: EdgeInsets.zero, child: ExpansionTile(key: const Key('stock-flow'), title: const Text('Stock flow', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Loaded, sold and returned, product wise'), childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
              SimpleTable(headers: const ['Product', 'Loaded', 'Unloaded', 'Sold', 'Returned', 'Damaged', 'Now'], numeric: const {1, 2, 3, 4, 5, 6},
                data: [for (final r in flow) [s(r['productName']), for (final f in ['loaded', 'unloaded', 'sold', 'returned', 'damaged', 'currentPieces']) describeQty(n(r[f]), (r['piecesPerCase'] as num?)?.toInt())]])]))],
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => context.push('/vehicles/${v['id']}/history'), icon: const Icon(Icons.history, size: 18), label: const Text('Vehicle history'))),
          ],
        if (_tab == 'moves') const DeliveredList(movements: true),
        if (_tab == 'moves') const SizedBox(height: 14),
        if (_tab == 'moves') SectionCard(title: 'Movement history', subtitle: 'Every change to the stock on your vehicle, newest first', child: PagedList(
          key: ValueKey('my-moves-${v['id']}'), path: '/inventory/my-stock/movements', query: {'vehicleId': '${v['id']}'}, emptyTitle: 'No movements yet',
          combine: markDays,
          itemBuilder: (c, r) {
            final delta = n(r['quantityDeltaPieces']), when = dateText(r['createdAt'], time: true);
            return MovementTile(day: r['_day'] as String?, product: s(r['productName']), label: movementLabels[r['movementType']] ?? titleCase(r['movementType'] as String?),
              time: when.contains(', ') ? when.split(', ').last : when, coming: delta > 0,
              quantity: '${delta > 0 ? '+' : '-'}${describeQty(delta.abs().toInt(), (r['casePieces'] as num?)?.toInt() ?? perCase['${r['productName']}'])}');
          })),
          if (_tab == 'bills' && lineSales) LineSalesDay(vehicleId: '${v['id']}'),
          if (_tab == 'bills' && lineSales) const SizedBox(height: 14),
          if (_tab == 'bills') const DeliveredList(movements: false),
          if (_tab == 'bills' && !lineSales) const SizedBox(height: 14),
          if (_tab == 'bills' && !lineSales) SectionCard(title: 'My sales', subtitle: 'Direct route sales you recorded, newest first', child: PagedList(
          key: const ValueKey('my-bills'), path: '/sales', emptyTitle: 'No sales yet', emptyBody: 'Sales you record from your vehicle appear here.',
          itemBuilder: (c, r) => RecordCard(title: s(r['invoiceNumber'] ?? r['orderNumber']), subtitle: s(r['shopName']),
            lines: ['${mixedText(r['cases'], r['loosePieces'], r['pieces'])} · ${dateText(r['orderDate'])}'], onTap: () => c.go('/orders/${r['id']}')))),
        ]);
      }));
  }
}

/// One vehicle: a truck tile, the name, the registration plate, an Active / Inactive chip, the salesman (or a warning when there is none) and what is on board,
/// with the same two actions as the web table: Stock, and Assign / Change salesman (only for people who can manage vehicles).
class _VehicleCard extends StatelessWidget {
  final Json v; final bool manage; final VoidCallback onAssign, onStock;
  const _VehicleCard({required this.v, required this.manage, required this.onAssign, required this.onStock});
  @override
  Widget build(BuildContext context) {
    final active = v['active'] == true, man = v['salesmanName'] as String?;
    return HoverLift(radius: 14, shadow: kHoverShadowCard, child: Container(
      key: ValueKey('vehicle-${v['id']}'), padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: active ? Colors.white : const Color(0xFFFAF9F5), borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
      foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border(left: BorderSide(color: active ? InaivoColors.forest : InaivoColors.lineStrong, width: 4))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 42, height: 42, decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.local_shipping_outlined, size: 21, color: InaivoColors.forest)), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(v['vehicleName']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, height: 1.25)), const SizedBox(height: 4),
            Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), border: Border.all(color: InaivoColors.lineStrong)),
              child: Text(s(v['registrationNumber']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, letterSpacing: .6))),
          ])),
          const SizedBox(width: 8), StatusChip(active ? 'Active' : 'Inactive', tone: active ? Tone.good : Tone.neutral),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (salesmenOf(v).isNotEmpty) for (final x in salesmenOf(v)) Chip(key: ValueKey('man-${v['id']}-${x['id']}'), visualDensity: VisualDensity.compact, avatar: const Icon(Icons.person_outline, size: 16), label: Text(s(x['name'])))
          else if (man != null) Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.person_outline, size: 16, color: InaivoColors.inkMuted), const SizedBox(width: 4), Flexible(child: Text(man, style: const TextStyle(fontWeight: FontWeight.w600)))])
          else const StatusChip('Not assigned', tone: Tone.wait),
          Text('${n(v['productCount'])} ${n(v['productCount']) == 1 ? 'product' : 'products'} · ${mixedText(v['cases'], v['loosePieces'], v['totalPieces'])} on board', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: onStock, child: const Text('Stock'))),
          if (manage) ...[const SizedBox(width: 8), Expanded(flex: 2, child: OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: onAssign, icon: const Icon(Icons.person_outline, size: 18), label: Text(v['salesmen'] != null ? 'Assign salesmen' : v['salesmanId'] != null ? 'Change salesman' : 'Assign salesman')))],
        ]),
        if (v['salesmen'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: () => context.push('/vehicles/${v['id']}/history'), icon: const Icon(Icons.history, size: 18), label: const Text('History'))),
      ]),
    ));
  }
}

class _VehicleStockSheet extends ConsumerWidget {
  final Json vehicle;
  const _VehicleStockSheet({required this.vehicle});
  @override
  Widget build(BuildContext context, WidgetRef ref) => SafeArea(child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8), child: FutureBuilder<Json>(
    future: ref.read(apiProvider).map('/inventory/vehicles/${vehicle['id']}/stock'),
    builder: (c, snap) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
      Text('Stock on ${s(vehicle['vehicleName'])}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      Text(s(vehicle['registrationNumber']), style: const TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 10),
      if (snap.hasError) ErrorPanel(snap.error!) else if (!snap.hasData) const LoadingPanel()
      else if (rows(snap.data!['items']).isEmpty) const EmptyState(title: 'Nothing on board', body: 'Load stock onto this vehicle to see it here.', icon: Icons.local_shipping_outlined)
      else for (final r in rows(snap.data!['items'])) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(r['productName']), style: const TextStyle(fontWeight: FontWeight.w600)), Text(s(r['productCode'], ''), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))])),
        const SizedBox(width: 8),
        Flexible(child: Text(describeQty(n(r['totalPieces']), (r['piecesPerCase'] as num?)?.toInt()), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600))),
      ])),
    ]),
  )));
}

/// Cases first over several products, each split by its own case size.
String _flowTotal(List<Json> items, num Function(Json) pieces) {
  final q = mixedSplit([for (final r in items) (pieces(r).toInt(), (r['piecesPerCase'] as num?)?.toInt())]);
  return mixedText(q.cases, q.loose, q.total);
}
