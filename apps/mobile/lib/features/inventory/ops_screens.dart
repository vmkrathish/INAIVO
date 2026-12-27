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
import 'vehicle_load.dart';
import '../common/qty_fields.dart';
import 'qty_lines.dart';
import 'stock_screens.dart';
import 'vehicle_history.dart';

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
            itemBuilder: (c, r) => RecordCard(title: '${s(r['loadNumber'], 'Load')} · ${r['direction'] == 'UNLOAD' ? 'Unload' : 'Load'}', subtitle: '${s(r['vehicleName'])} (${s(r['registrationNumber'])}) · ${s(r['salesmanName'])}', trailing: chip(r['status'] as String?),
              lines: ['${dateText(r['loadDate'])} · ${plural(n(r['itemCount']), 'product')} · ${plural(n(r['totalPieces']), 'piece')} · by ${s(r['createdByName'])}'], onTap: () => context.go('/inventory/loads/${r['id']}'))),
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

class LoadDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const LoadDetailScreen({super.key, required this.id});
  @override ConsumerState<LoadDetailScreen> createState() => _LoadDetailState();
}
class _LoadDetailState extends ConsumerState<LoadDetailScreen> with PullRefresh {
  late Future<Json> _f = _load(); Json? _last;
  Future<Json> _load() async => _last = await ref.read(apiProvider).map('/inventory/loads/${widget.id}');
  @override Future<void> onPullRefresh() async { final d = await _load(); if (mounted) setState(() { _f = Future.value(d); }); }
  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(future: _f, initialData: _last, builder: (c, snap) {
    if (snap.hasError) return PageScaffold(title: 'Load', child: ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _load(); })));
    if (!snap.hasData) return const PageScaffold(title: 'Load', child: LoadingPanel());
    final d = snap.data!, unload = d['direction'] == 'UNLOAD';
    return PageScaffold(title: '${s(d['loadNumber'], 'Load')} · ${unload ? 'Unload' : 'Load'}', subtitle: '${s(d['vehicleName'])} · ${dateText(d['loadDate'])}', actions: [TextButton.icon(onPressed: () => context.go('/inventory/vehicles'), icon: const Icon(Icons.arrow_back), label: const Text('Vehicles'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FactList([('Status', chip(d['status'] as String?)), ('Vehicle', txt('${s(d['vehicleName'])} · ${s(d['registrationNumber'])}')), ('Salesman', txt(d['salesmanName'])), ('Godown', txt(locationLabel(d['godown']))), ('Created by', txt(d['createdByName'])),
            if (d['approvedByName'] != null) ('Decided by', txt('${d['approvedByName']} · ${dateText(d['approvedAt'], time: true)}')), if (d['rejectionReason'] != null) ('Reason', txt(d['rejectionReason'])), if (d['notes'] != null) ('Notes', txt(d['notes']))]),
          if (d['status'] == 'PENDING' && canDo(ref, 'inventory:approve')) Padding(padding: const EdgeInsets.only(top: 12), child: decisionButtons(context, ref, '/inventory/loads/${widget.id}/decision', noun: 'load', effect: 'Approving moves this stock from the godown onto the vehicle now. It cannot be undone.', onDone: () => setState(() { _f = _load(); }))),
        ])),
        const SizedBox(height: 16),
        SectionCard(title: 'Products', child: SimpleTable(headers: const ['Product', 'Quantity', 'Pieces'], numeric: const {1, 2}, data: [for (final i in rows(d['items'])) [s(i['productName']), casesText(n(i['totalPieces']), i['piecesPerCase'] == null ? null : n(i['piecesPerCase'])), whole(i['totalPieces'])]])),
      ]));
  });
}

class LoadFormScreen extends ConsumerStatefulWidget {
  const LoadFormScreen({super.key});
  @override ConsumerState<LoadFormScreen> createState() => _LoadFormState();
}
class _LoadFormState extends ConsumerState<LoadFormScreen> {
  final _lines = <QtyLine>[]; final _notes = TextEditingController(); String? _vehicle; String _direction = 'LOAD'; bool _busy = false; late final Future<List<Json>> _vehicles = ref.read(apiProvider).list('/inventory/vehicles');
  @override void dispose() { _notes.dispose(); for (final l in _lines) { l.dispose(); } super.dispose(); }
  // What can actually be taken: godown stock for a load, the vehicle's stock for an unload. Keyed by product; missing = still being fetched.
  final _avail = <String, int?>{}; int _gen = 0; List<Json> _vlist = const [];
  bool get _ok => _vehicle != null && !linesInvalid(_lines, available: _avail);
  void _reset() { _gen++; _avail.clear(); _ensureStock(); }
  Future<void> _ensureStock() async {
    final gen = _gen, direction = _direction, vehicle = _vehicle;
    for (final l in _lines) {
      if (_avail.containsKey(l.productId)) continue;
      if (direction == 'UNLOAD' && vehicle == null) continue;
      try {
        final d = await ref.read(apiProvider).map('/inventory/stock/${l.productId}');
        if (!mounted || gen != _gen) return;
        int? have;
        if (direction == 'LOAD') {
          final g = rows(d['godown']); have = g.isEmpty ? 0 : n(g.first['availablePieces']) - n(g.first['pendingOutPieces']);
        } else {
          final loc = _vlist.firstWhere((v) => '${v['id']}' == vehicle, orElse: () => const {})['locationId'];
          final v = rows(d['vehicles']).where((r) => '${r['locationId']}' == '$loc'); have = v.isEmpty ? 0 : n(v.first['totalPieces']) - n(v.first['pendingOutPieces']);
        }
        setState(() => _avail[l.productId] = have! < 0 ? 0 : have);
      } catch (_) { if (mounted && gen == _gen) setState(() => _avail[l.productId] = 0); }   // unknown stock blocks the submit, never allows it
    }
  }
  @override
  Widget build(BuildContext context) => PageScaffold(refreshable: false, title: 'Load / unload a vehicle', subtitle: 'Submitted for approval. Stock moves when it is approved.', actions: [TextButton.icon(onPressed: () => context.go('/inventory/vehicles'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionCard(title: 'Details', child: Column(children: [
        FutureBuilder<List<Json>>(future: _vehicles, builder: (c, snap) { _vlist = snap.data ?? const []; return DropdownButtonFormField<String>(initialValue: _vehicle, isExpanded: true, decoration: deco('Vehicle', help: snap.hasError ? 'Vehicles could not be loaded' : null),
          items: [for (final v in (snap.data ?? const <Json>[]).where((v) => v['active'] == true)) DropdownMenuItem(value: '${v['id']}', child: Text('${s(v['vehicleName'])} · ${s(v['registrationNumber'])}', overflow: TextOverflow.ellipsis))], onChanged: (v) { setState(() => _vehicle = v); _reset(); }); }),
        const SizedBox(height: 10), ChoiceRow(options: const [('LOAD', 'Load onto vehicle'), ('UNLOAD', 'Unload to godown')], value: _direction, onChanged: (v) { setState(() => _direction = v ?? 'LOAD'); _reset(); }),
        const SizedBox(height: 10), TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Notes')),
      ])),
      const SizedBox(height: 16), SectionCard(title: 'Products', child: QtyLinesEditor(lines: _lines, available: _avail, where: _direction == 'LOAD' ? 'in the godown' : 'on this vehicle', availableLabel: _direction == 'LOAD' ? 'Available in godown' : 'On this vehicle', onChanged: () { setState(() {}); _ensureStock(); })), const SizedBox(height: 16),
      Align(alignment: Alignment.centerLeft, child: FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(200, 48)), icon: const Icon(Icons.send_outlined), label: Text(_busy ? 'Submitting…' : 'Submit for approval'), onPressed: _ok && !_busy ? () async {
        setState(() => _busy = true);
        try {
          final d = await ref.read(apiProvider).post('/inventory/loads', {'vehicleId': _vehicle, 'direction': _direction, if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), 'items': [for (final l in _lines) l.toJson()]}) as Json;
          if (context.mounted) { notify(context, 'Submitted for approval.'); context.go('/inventory/loads/${d['id']}'); }
        } catch (e) { if (context.mounted) { notify(context, failureText(e), error: true); setState(() => _busy = false); } }
      } : null)),
    ]));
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
            trailing: Text('${d > 0 ? '+' : ''}${whole(d)}', style: TextStyle(fontWeight: FontWeight.w700, color: d < 0 ? InaivoColors.brick : InaivoColors.forest)), lines: ['${dateText(r['createdAt'], time: true)} · ${s(r['createdByName'])}${r['notes'] != null ? ' · ${r['notes']}' : ''}']);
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
            lines: ['${plural(n(r['quantityPieces']), 'piece')} (${plural(n(r['cases']), 'case')} + ${n(r['loosePieces'])} loose)', s(r['reason']), 'Requested ${dateText(r['requestedAt'])} by ${s(r['requestedByName'])}${r['reviewNote'] != null ? ' · Review: ${r['reviewNote']}' : ''}'],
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

// ---------------------------------------------------------------- Reports
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});
  @override ConsumerState<ReportsScreen> createState() => _ReportsState();
}
class _ReportsState extends ConsumerState<ReportsScreen> {
  String _tab = 'products'; String? _from, _to;
  @override
  Widget build(BuildContext context) {
    final approve = canDo(ref, 'inventory:approve'), bad = _from != null && _to != null && _from!.compareTo(_to!) > 0;
    final q = {'from': _from, 'to': _to}..removeWhere((_, v) => v == null);
    return PageScaffold(title: 'Stock Reports', subtitle: "Where the stock is, what came in, and what each salesman's vehicle holds. Movement columns cover the dates you choose; stock columns are the position right now.",
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (approve) const _Integrity(),
        ChoiceRow(options: const [('products', 'By product'), ('salesmen', 'By salesman / vehicle')], value: _tab, onChanged: (v) => setState(() => _tab = v ?? 'products')), const SizedBox(height: 10),
        DateRangeRow(from: _from, to: _to, onFrom: (d) => setState(() => _from = d), onTo: (d) => setState(() => _to = d), onClear: () => setState(() { _from = null; _to = null; })),
        if (bad) const Padding(padding: EdgeInsets.only(top: 8), child: Text('The start date must be on or before the end date.', style: TextStyle(color: InaivoColors.brick))),
        const SizedBox(height: 14),
        if (!bad) _ReportTable(key: ValueKey('$_tab$_from$_to'), tab: _tab, query: q),
      ]));
  }
}

class _ReportTable extends ConsumerStatefulWidget {
  final String tab; final Json query;
  const _ReportTable({super.key, required this.tab, required this.query});
  @override ConsumerState<_ReportTable> createState() => _ReportTableState();
}
class _ReportTableState extends ConsumerState<_ReportTable> with PullRefresh {
  late Future<List<Json>> _f = _go(); List<Json>? _last;
  Future<List<Json>> _go() async => _last = await ref.read(apiProvider).list('/inventory/reports/${widget.tab}', query: widget.query);
  @override Future<void> onPullRefresh() async { final d = await _go(); if (mounted) setState(() { _f = Future.value(d); }); }
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(future: _f, initialData: _last, builder: (c, snap) {
    if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _go(); }));
    if (!snap.hasData) return const LoadingPanel();
    if (snap.data!.isEmpty) return const EmptyState(title: 'No data for this period');
    final d = snap.data!;
    return SectionCard(child: widget.tab == 'products'
      ? SimpleTable(headers: const ['Product', 'Godown', 'Vehicles', 'Total', 'Inward', 'Damaged', 'Shortage'], numeric: const {1, 2, 3, 4, 5, 6}, data: [for (final r in d) [s(r['productName']), whole(r['godownPieces']), whole(r['vehiclePieces']), whole(r['totalPieces']), whole(r['inwardPieces']), whole(r['damagedPieces']), whole(r['shortagePieces'])]])
      : SimpleTable(headers: const ['Vehicle', 'Held', 'Loaded', 'Unloaded', 'Sold', 'Returned', 'Damaged'], numeric: const {1, 2, 3, 4, 5, 6}, data: [for (final r in d) ['${s(r['vehicleName'])} · ${s(r['salesmanName'], 'Unassigned')}', whole(r['heldPieces']), whole(r['loadedPieces']), whole(r['unloadedPieces']), whole(r['soldPieces']), whole(r['returnedPieces']), whole(r['damagedPieces'])]]));
  });
}

final _reconciliationProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/inventory/reconciliation'));
final _myVehicleProvider = StateProvider.autoDispose<String?>((ref) => null);
final _myStockProvider = FutureProvider.autoDispose<Json>((ref) {
  final id = ref.watch(_myVehicleProvider);
  return ref.watch(apiProvider).map('/inventory/my-stock', query: id == null ? null : {'vehicleId': id});
});

class _Integrity extends ConsumerWidget {
  const _Integrity();
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(_reconciliationProvider).when(
    loading: () => const SizedBox.shrink(),
    error: (e, _) => Padding(padding: const EdgeInsets.only(bottom: 14), child: ErrorPanel(e, onRetry: () => ref.invalidate(_reconciliationProvider))),
    data: (r) {
    final ok = r['ok'] == true, bad = rows(r['mismatches']);
    return InfoBanner(tone: ok ? Tone.good : Tone.bad, margin: const EdgeInsets.only(bottom: 14), text: ok ? 'Ledger check passed: ${n(r['checked'])} balances match the ledger.' : '${bad.length} balances do not match the ledger. Contact support before approving more stock changes.');
  });
}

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
  @override
  Widget build(BuildContext context) => PageScaffold(title: 'My stock', subtitle: 'What is on your vehicle',
    child: AsyncView<Json>(value: ref.watch(_myStockProvider), onRetry: () => ref.invalidate(_myStockProvider), builder: (d) {
      final v = (d['vehicle'] as Map?)?.cast<String, dynamic>(), sum = (d['summary'] as Map?)?.cast<String, dynamic>() ?? {}, items = rows(d['items']), flow = rows(d['flow']);
      if (v == null) return const EmptyState(title: 'No vehicle assigned', body: 'Ask the office to assign a vehicle to you. Your stock will appear here once stock is loaded onto it.', icon: Icons.local_shipping_outlined);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (rows(d['vehicles']).length > 1) Padding(padding: const EdgeInsets.only(bottom: 12), child: ChoiceRow(options: [for (final x in rows(d['vehicles'])) ('${x['id']}', '${s(x['vehicleName'])} · ${s(x['registrationNumber'])}')],
          value: '${v['id']}', onChanged: (id) => ref.read(_myVehicleProvider.notifier).state = id)),
        if (d['vehicles'] != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Align(alignment: Alignment.centerLeft, child: actionButton('Vehicle history', () => context.push('/vehicles/${v['id']}/history'), icon: Icons.history))),
        SectionCard(child: FactList([('Vehicle', txt('${s(v['vehicleName'])} · ${s(v['registrationNumber'])}')), if (items.isNotEmpty) ('Extra loaded stock', txt('${whole(sum['totalPieces'])} pieces'))])),
        const SizedBox(height: 14),
        Align(alignment: Alignment.centerLeft, child: SegmentedTabs<String>(key: const ValueKey('my-stock-tabs'), options: const [('stock', 'Stock'), ('moves', 'Movement history'), ('bills', 'My sales')], value: _tab, onChanged: (t) => setState(() => _tab = t))),
        const SizedBox(height: 14),
        if (_tab == 'stock') ...[
          VehicleLoadView(vehicleId: '${v['id']}'),
          if (items.isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Extra stock loaded for direct sales', child: SimpleTable(headers: const ['Product', 'Quantity', 'Reserved', 'Available'], numeric: const {1, 2, 3},
            data: [for (final r in items) [s(r['productName']), casesText(n(r['totalPieces']), r['piecesPerCase'] == null ? null : n(r['piecesPerCase'])), whole(r['reservedPieces']), whole(r['availablePieces'])]]))],
          if (flow.isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Flow', child: SimpleTable(headers: const ['Product', 'Loaded', 'Unloaded', 'Sold', 'Returned', 'Damaged', 'Now'], numeric: const {1, 2, 3, 4, 5, 6},
            data: [for (final r in flow) [s(r['productName']), whole(r['loaded']), whole(r['unloaded']), whole(r['sold']), whole(r['returned']), whole(r['damaged']), whole(r['currentPieces'])]]))],
        ],
        if (_tab == 'moves') const DeliveredList(movements: true),
        if (_tab == 'moves') const SizedBox(height: 14),
        if (_tab == 'moves') SectionCard(title: 'Movement history', subtitle: 'Every change to the stock on your vehicle, newest first', child: PagedList(
          key: ValueKey('my-moves-${v['id']}'), path: '/inventory/my-stock/movements', query: {'vehicleId': '${v['id']}'}, emptyTitle: 'No movements yet',
          itemBuilder: (c, r) => RecordCard(title: movementLabels[r['movementType']] ?? titleCase(r['movementType'] as String?), subtitle: s(r['productName']),
            trailing: Text('${n(r['quantityDeltaPieces']) > 0 ? '+' : ''}${n(r['quantityDeltaPieces'])}', style: const TextStyle(fontWeight: FontWeight.w700)), lines: [dateText(r['createdAt'], time: true)]))),
        if (_tab == 'bills') const DeliveredList(movements: false),
        if (_tab == 'bills') const SizedBox(height: 14),
        if (_tab == 'bills') SectionCard(title: 'My sales', subtitle: 'Direct route sales you recorded, newest first', child: PagedList(
          key: const ValueKey('my-bills'), path: '/sales', emptyTitle: 'No sales yet', emptyBody: 'Sales you record from your vehicle appear here.',
          itemBuilder: (c, r) => RecordCard(title: s(r['invoiceNumber'] ?? r['orderNumber']), subtitle: s(r['shopName']),
            lines: ['${whole(r['pieces'])} pieces · ${dateText(r['orderDate'])}'], onTap: () => c.go('/orders/${r['id']}')))),
      ]);
    }));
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
          Text('${n(v['productCount'])} ${n(v['productCount']) == 1 ? 'product' : 'products'} · ${whole(v['totalPieces'])} pieces on board', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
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
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(casesText(n(r['totalPieces']), r['piecesPerCase'] == null ? null : n(r['piecesPerCase'])), style: const TextStyle(fontWeight: FontWeight.w600)), Text('${whole(r['totalPieces'])} pieces', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))]),
      ])),
    ]),
  )));
}
