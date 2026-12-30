import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../common/common.dart';
import '../invoices/pdf_actions.dart';
import '../deliveries/delivery_screens.dart';
import '../payments/payment_screens.dart';

String _rs(Object? v) => money(v);
String _qty(Object? cases, Object? loose, [Object? pieces]) {
  final c = n(cases), l = n(loose);
  final parts = [if (c > 0) '$c ${c == 1 ? 'case' : 'cases'}', if (l > 0) '$l ${l == 1 ? 'piece' : 'pieces'}'].join(' + ');
  final base = parts.isEmpty ? '0' : parts;
  return pieces != null && c > 0 ? '$base (${n(pieces)} pcs)' : base;
}
const _payLabel = {'PAID': 'Paid', 'PARTIALLY_PAID': 'Partially paid', 'UNPAID': 'Unpaid'};
Tone _payTone(String? s) => switch (s) { 'PAID' => Tone.good, 'PARTIALLY_PAID' => Tone.wait, _ => Tone.bad };
Widget _payChip(String? s) => StatusChip(_payLabel[s] ?? titleCase(s), tone: _payTone(s));
String _dispatchStatus(String? s) => const {'OUT_FOR_DELIVERY': 'Out for delivery', 'COMPLETED': 'Delivered', 'CANCELLED': 'Cancelled'}[s] ?? titleCase(s);
Tone _dispatchTone(String? s) => switch (s) { 'COMPLETED' => Tone.good, 'CANCELLED' => Tone.bad, _ => Tone.info };

/// The consolidated route-sales report: A. product summary (merged by SKU) and B. the individual shop breakdown.
class DispatchReportView extends StatelessWidget {
  final Json report;
  const DispatchReportView({super.key, required this.report});
  @override
  Widget build(BuildContext context) {
    final t = (report['totals'] as Json?) ?? {};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionCard(title: 'Totals', child: Wrap(spacing: 24, runSpacing: 8, key: const Key('report-totals'), children: [
        _kv('Invoices', '${n(t['invoiceCount'])} · ${n(t['shopCount'])} shops'), _kv('Invoice total', _rs(t['invoiceTotal'])), _kv('Paid', _rs(t['paid'])), _kv('Balance due', _rs(t['due'])),
        _kv('Paid / part / unpaid', '${n(t['paidCount'])} / ${n(t['partiallyPaidCount'])} / ${n(t['unpaidCount'])}'),
        _kv('Pieces', '${whole(t['orderedPieces'])} + ${whole(t['complementaryPieces'])} complimentary = ${whole(t['totalPieces'])}'),
      ])),
      if (t['toCollect'] != null) ...[
        const SizedBox(height: 12),
        SectionCard(title: 'Amount to collect', child: Wrap(spacing: 24, runSpacing: 8, key: const Key('report-collection'), children: [
          _kv('This dispatch bills (unpaid)', _rs(t['due'])), _kv('Previous outstanding', _rs(t['previousDue'])), _kv('Total to collect', _rs(t['toCollect'])),
        ])),
      ],
      const SizedBox(height: 12),
      SectionCard(title: 'A. Consolidated product summary', subtitle: 'Merged by product, using each product’s own pieces per case', child: Column(children: [
        ..._grouped(),
      ])),
      const SizedBox(height: 12),
      SectionCard(title: 'B. Individual shop breakdown', child: Column(children: [for (final sh in rows(report['shops'])) Padding(padding: const EdgeInsets.only(bottom: 12), child: _shop(sh))])),
    ]);
  }

  /// The product summary grouped by brand: a heading, the brand's products, then a subtotal (the server sends the brand totals).
  List<Widget> _grouped() {
    final products = rows(report['products']), brands = rows(report['brands']);
    final out = <Widget>[];
    for (var i = 0; i < products.length; i++) {
      final p = products[i], brand = p['brand'] as String?;
      if (i == 0 || (products[i - 1]['brand'] as String?) != brand) {
        out.add(Padding(key: ValueKey('brand-head-${brand ?? ''}'), padding: const EdgeInsets.only(bottom: 6, top: 4), child: Text(s(brand, 'No brand'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))));
      }
      out.add(Padding(padding: const EdgeInsets.only(bottom: 10), child: _product(p)));
      if (i == products.length - 1 || (products[i + 1]['brand'] as String?) != brand) {
        final b = brands.where((x) => (x['brand'] as String?) == brand).toList();
        if (b.isNotEmpty) {
          final x = b.first;
          out.add(Padding(key: ValueKey('brand-subtotal-${brand ?? ''}'), padding: const EdgeInsets.only(bottom: 14), child: Text(
              '${s(brand, 'No brand')} subtotal · ${n(x['productCount'])} ${n(x['productCount']) == 1 ? 'product' : 'products'} · ${_qty(x['cases'], x['loose'])} · ${whole(x['totalPieces'])} pcs',
              style: const TextStyle(fontWeight: FontWeight.w700, color: InaivoColors.forest))));
        }
      }
    }
    return out;
  }

  static Widget _kv(String k, String v) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
    Text(k, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)), Text(v, style: const TextStyle(fontWeight: FontWeight.w700))]);

  Widget _product(Json p) {
    final o = (p['ordered'] as Json?) ?? {}, c = (p['complementary'] as Json?) ?? {}, t = (p['total'] as Json?) ?? {};
    return Container(key: ValueKey('product-row-${p['productId']}'), padding: const EdgeInsets.all(12), decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(10)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        StoredImage(fileId: p['imageFileId'] as String?, name: s(p['name']), size: 48), const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(p['name']), style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('${s(p['brand'], 'No brand')} · ${n(p['piecesPerCase'])} pcs per case', style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
          const SizedBox(height: 6),
          Text('Cases ${n(o['cases'])} · Loose ${n(o['loose'])} · Total ${whole(o['pieces'])} pcs'),
          if (n(c['pieces']) > 0) Text('Complimentary: ${_qty(c['cases'], c['loose'], c['pieces'])}', style: const TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w600)),
          Text('Including complimentary: ${_qty(t['cases'], t['loose'])} · ${whole(t['pieces'])} pcs', style: const TextStyle(fontWeight: FontWeight.w600)),
        ])),
      ]));
  }

  Widget _shop(Json sh) {
    final pay = '${sh['paymentStatus']}';
    return Container(key: ValueKey('shop-block-${sh['invoiceId']}'), padding: const EdgeInsets.all(12), decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Text('${n(sh['sequence'])}. ${s(sh['shopName'])}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))), _payChip(pay)]),
        Text('${s(sh['invoiceNumber'])} · ${dateText(sh['invoiceDate'])}${sh['routeName'] == null ? '' : ' · ${sh['routeName']}'}', style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
        const SizedBox(height: 6),
        for (final i in rows(sh['items'])) Text('• ${s(i['name'])} – ${_qty(i['cases'], i['loose'])}'),
        for (final i in rows(sh['complementaryItems'])) Text('Complimentary: ${s(i['name'])} – ${_qty(i['cases'], i['loose'])} (not payable)', style: const TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text('Invoice ${_rs(sh['total'])} · Paid ${_rs(sh['paid'])} · Balance due ${_rs(sh['due'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
        if (sh['previousDue'] != null) ...[
          const SizedBox(height: 4),
          Text('Previous outstanding ${_rs(sh['previousDue'])} · To collect from shop ${_rs(sh['shopToCollect'])}', key: ValueKey('collect-${sh['invoiceId']}'), style: const TextStyle(fontWeight: FontWeight.w700, color: InaivoColors.forest)),
          for (final o in rows(sh['previousBills'])) Text('Older bill ${s(o['invoiceNumber'])} – ${_rs(o['due'])}', style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
        ],
      ]));
  }
}

// ---------------------------------------------------------------- Merge Bills & Prepare Route Dispatch
class DispatchScreen extends ConsumerStatefulWidget {
  const DispatchScreen({super.key});
  @override ConsumerState<DispatchScreen> createState() => _DispatchState();
}
class _DispatchState extends ConsumerState<DispatchScreen> {
  final _key = newKey();   // one idempotency key per screen: a retry can never prepare a second dispatch
  List<Json> _routes = const []; bool _routesLoading = true; Object? _routesError;
  final Set<String> _routeIds = {}; bool _all = false; DateTime? _from, _to; String _search = ''; int _searchGen = 0;
  Map<String, dynamic>? _applied; Json? _eligible; bool _loading = false; Object? _error;
  final Set<String> _picked = {}; Json? _report; bool _merging = false, _submitting = false;
  List<Json> _vehicles = const []; String? _vehicleId; final _notes = TextEditingController();

  bool get _manage => canDo(ref, 'dispatch:manage');
  @override void initState() { super.initState(); _loadRoutes(); }
  String get _routeLabel => _all ? 'All routes' : _routeIds.isEmpty ? 'None chosen' : _routes.where((r) => _routeIds.contains('${r['id']}')).map((r) => s(r['name'])).join(', ');

  /// The compact route menu: one sheet with All routes and the active routes, instead of a block of buttons on the page.
  Future<void> _chooseRoutes() async {
    await showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (c) => StatefulBuilder(builder: (c, set) => SafeArea(child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * .7), child: ListView(shrinkWrap: true, key: const Key('route-menu'), children: [
      const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 4), child: Text('Routes', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
      CheckboxListTile(key: const Key('route-all'), value: _all, title: const Text('All routes'), onChanged: (v) { setState(() { _all = v == true; if (_all) _routeIds.clear(); }); set(() {}); }),
      for (final r in _routes) CheckboxListTile(key: Key('route-${r['id']}'), value: _all || _routeIds.contains('${r['id']}'), enabled: !_all, title: Text('${s(r['name'])}${s(r['code'], '').isEmpty ? '' : ' (${s(r['code'])})'}'),
        onChanged: (v) { setState(() => v == true ? _routeIds.add('${r['id']}') : _routeIds.remove('${r['id']}')); set(() {}); }),
      Padding(padding: const EdgeInsets.all(16), child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)), onPressed: () => Navigator.pop(c), child: const Text('Done'))),
    ])))));
  }
  @override void dispose() { _notes.dispose(); super.dispose(); }

  Future<void> _loadRoutes() async {
    try { final r = await ref.read(apiProvider).list('/routes'); if (mounted) setState(() { _routes = r.where((x) => x['active'] != false).toList(); _routesLoading = false; _routesError = null; }); }
    catch (e) { if (mounted) setState(() { _routesError = e; _routesLoading = false; }); }
  }
  bool get _hasFilter => _all || _routeIds.isNotEmpty || _from != null || _to != null || _search.isNotEmpty;
  String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _apply() async {
    final q = <String, dynamic>{if (_all) 'allRoutes': 'true' else if (_routeIds.isNotEmpty) 'routeIds': _routeIds.toList(), if (_from != null) 'dateFrom': _iso(_from!), if (_to != null) 'dateTo': _iso(_to!), if (_search.isNotEmpty) 'search': _search};
    setState(() { _applied = q; _loading = true; _error = null; _report = null; _picked.clear(); });
    try { final r = await ref.read(apiProvider).map('/dispatches/eligible-invoices', query: q); if (mounted) setState(() { _eligible = r; _loading = false; }); }
    catch (e) { if (mounted) setState(() { _error = e; _loading = false; }); }
  }
  void _reset() => setState(() { _routeIds.clear(); _all = false; _from = null; _to = null; _search = ''; _searchGen++; _applied = null; _eligible = null; _picked.clear(); _report = null; });

  Future<void> _merge() async {
    setState(() => _merging = true);
    try {
      final r = await ref.read(apiProvider).post('/dispatches/preview', {'invoiceIds': _picked.toList()}) as Json;
      List<Json> v = _vehicles;
      if (_manage && v.isEmpty) { try { v = await ref.read(apiProvider).list('/dispatches/vehicles'); } catch (_) {} }
      if (mounted) setState(() { _report = r; _vehicles = v; });
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _merging = false); }
  }

  Json? get _vehicle { for (final v in _vehicles) { if ('${v['id']}' == _vehicleId) return v; } return null; }
  List<String> _routeIdsForRequest() => _all ? <String>[] : _routeIds.toList();

  Future<void> _confirm() async {
    final v = _vehicle!, t = (_report!['totals'] as Json?) ?? {};
    final routes = _routeIdsForRequest();
    var manId = v['salesmanId'], manName = v['salesmanName'];
    final men = rows(v['salesmen']);
    if (men.length > 1) {   // several salesmen share this vehicle: one of them takes this dispatch
      final man = await showDialog<Json>(context: context, builder: (c) => SimpleDialog(title: const Text('Who takes this dispatch?'), children: [
        for (final m in men) SimpleDialogOption(onPressed: () => Navigator.pop(c, m), child: Text(s(m['name'])))]));
      if (man == null || !mounted) return;
      manId = man['id']; manName = man['name'];
    }
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: const Text('Confirm & Prepare Dispatch'), scrollable: true, content: Column(key: const Key('confirm-summary'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${plural(n(t['invoiceCount']), 'invoice')} · ${plural(n(t['shopCount']), 'shop')}'),
      Text('Routes: ${routes.isEmpty ? (_all ? 'All routes' : 'Taken from the invoices') : _routes.where((r) => routes.contains('${r['id']}')).map((r) => s(r['name'])).join(', ')}'),
      Text('Vehicle: ${s(v['registrationNumber'])} · ${s(v['vehicleName'])}'), Text('Salesman: ${s(manName, 'Not assigned')}'),
      const SizedBox(height: 8), const Text('Products', style: TextStyle(fontWeight: FontWeight.w700)),
      for (final p in rows(_report!['products'])) Text('${s(p['name'])} ${_qty((p['total'] as Json)['cases'], (p['total'] as Json)['loose'])}'),
      const SizedBox(height: 8), const Text('The original invoices are not changed and no stock moves. Each shop gets only its own message when a messaging provider is configured.', style: TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
    ]), actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Confirm dispatch'))]));
    if (ok != true || !mounted) return;
    setState(() => _submitting = true);
    try {
      final d = await ref.read(apiProvider).postWith('/dispatches', {'invoiceIds': _picked.toList(), 'vehicleId': v['id'], if (manId != null) 'salesmanId': manId,
        if (routes.isNotEmpty) 'routeIds': routes, 'dispatchDate': _iso(DateTime.now()), if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim()}, headers: {'Idempotency-Key': _key}) as Json;
      if (mounted) { notify(context, 'Dispatch ${s(d['dispatchNumber'])} prepared'); context.go('/dispatches/${d['id']}'); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _submitting = false); }
  }

  Future<void> _pickDate(bool from) async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: (from ? _from : _to) ?? now, firstDate: DateTime(2020), lastDate: DateTime(now.year + 1));
    if (d != null && mounted) setState(() => from ? _from = d : _to = d);
  }

  @override
  Widget build(BuildContext context) {
    final items = rows(_eligible?['items']);
    return PageScaffold(title: 'Merge Bills & Prepare Route Dispatch', subtitle: 'Pick issued invoices by route and date, merge them into one route-sales sheet, then confirm the dispatch. Original invoices are never changed; no stock moves.',
      actions: [OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/dispatches'), icon: const Icon(Icons.history), label: const Text('Dispatch history'))],
      refreshable: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(title: '1. Filter invoices', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(key: const Key('route-line'), children: [
            const Text('Route  ', style: TextStyle(fontWeight: FontWeight.w600)),
            Expanded(child: Text(_routesLoading ? 'Loading routes…' : _routeLabel, key: const Key('route-label'), style: const TextStyle(fontWeight: FontWeight.w700))),
            TextButton.icon(key: const Key('route-menu-button'), onPressed: _routesLoading || _routesError != null ? null : _chooseRoutes, icon: const Icon(Icons.alt_route, size: 18), label: const Text('Routes')),
          ]),
          if (_routesError != null) ErrorPanel(_routesError!, onRetry: _loadRoutes),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(140, 44)), onPressed: () => _pickDate(true), icon: const Icon(Icons.event, size: 18), label: Text(_from == null ? 'From date' : 'From ${_iso(_from!)}')),
            OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(140, 44)), onPressed: () => _pickDate(false), icon: const Icon(Icons.event, size: 18), label: Text(_to == null ? 'To date' : 'To ${_iso(_to!)}')),
          ]),
          const SizedBox(height: 12),
          SearchField(key: ValueKey(_searchGen), hint: 'Shop name, invoice number or customer', onChanged: (v) => setState(() => _search = v)),
          const SizedBox(height: 12),
          ActionRow([actionButton('Show invoices', _hasFilter && !_loading ? _apply : null, icon: Icons.search, primary: true, busy: _loading), actionButton('Reset', _reset, icon: Icons.restart_alt)]),
        ])),
        const SizedBox(height: 12),
        if (_applied == null) const EmptyState(title: 'Choose a filter first', body: 'Pick a route from the menu, set dates, or search. Invoices are listed only after you press Show invoices.', icon: Icons.filter_alt_outlined)
        else if (_loading) const LoadingPanel()
        else if (_error != null) ErrorPanel(_error!, onRetry: _apply)
        else SectionCard(title: '2. Select invoices', subtitle: '${items.length} of ${n(_eligible?['total'])} not-yet-delivered invoices', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ActionRow([actionButton('Select All', items.isEmpty ? null : () => setState(() { _picked..clear()..addAll(items.map((i) => '${i['invoiceId']}')); _report = null; }), icon: Icons.select_all),
            actionButton('Clear Selection', _picked.isEmpty ? null : () => setState(() { _picked.clear(); _report = null; }), icon: Icons.deselect)]),
          const SizedBox(height: 8),
          if (items.isEmpty) const EmptyState(title: 'No eligible invoices', body: 'Nothing matches these filters, or every match is already on a dispatch.')
          else for (final i in items) _row(i),
          const SizedBox(height: 8),
          FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)), onPressed: _picked.isEmpty || _merging ? null : _merge, icon: const Icon(Icons.merge_type), label: Text(_merging ? 'Merging…' : 'Merge Bills (${_picked.length})')),
        ])),
        if (_report != null) ...[const SizedBox(height: 12), DispatchReportView(report: _report!), const SizedBox(height: 12), _confirmCard()],
      ]));
  }

  Widget _row(Json i) {
    final id = '${i['invoiceId']}', on = _picked.contains(id);
    return Container(key: ValueKey('eligible-row-$id'), margin: const EdgeInsets.only(bottom: 8), decoration: BoxDecoration(border: Border.all(color: on ? InaivoColors.forest : InaivoColors.line), borderRadius: BorderRadius.circular(10)),
      child: CheckboxListTile(value: on, controlAffinity: ListTileControlAffinity.leading, onChanged: (v) => setState(() { v == true ? _picked.add(id) : _picked.remove(id); _report = null; }),
        title: Row(children: [Expanded(child: Text(s(i['shopName']), style: const TextStyle(fontWeight: FontWeight.w700))), _payChip('${i['paymentStatus']}')]),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${s(i['invoiceNumber'])} · ${dateText(i['invoiceDate'])} · ${s(i['routeName'], 'No route')}'),
          for (final p in rows(i['products'])) Text(p['complementary'] == true ? 'Complimentary: ${s(p['name'])} – ${_qty(p['cases'], p['loose'])}' : '${s(p['name'])} – ${_qty(p['cases'], p['loose'])}', style: const TextStyle(fontSize: 12)),
          Text('Total ${_rs(i['total'])} · Paid ${_rs(i['paid'])} · Due ${_rs(i['due'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
        ])));
  }

  Widget _confirmCard() {
    if (!_manage) return const SectionCard(title: '3. Dispatch', child: Text('You can review the merged report, but you cannot prepare a dispatch. Ask office staff or the admin to confirm it.'));
    final v = _vehicle;
    return SectionCard(title: '3. Vehicle and confirmation', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(initialValue: _vehicleId, isExpanded: true, decoration: deco('Vehicle'), items: [for (final x in _vehicles) DropdownMenuItem(value: '${x['id']}', child: Text('${s(x['registrationNumber'])} · ${s(x['vehicleName'])}', overflow: TextOverflow.ellipsis))], onChanged: (x) => setState(() => _vehicleId = x)),
      const SizedBox(height: 8),
      Text('Salesman: ${v == null ? '—' : s(v['salesmanName'], 'Not assigned')}', key: const Key('salesman'), style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 8), TextField(controller: _notes, maxLength: 500, decoration: deco('Note (optional)')),
      FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)), onPressed: v == null || _submitting ? null : _confirm, icon: const Icon(Icons.local_shipping_outlined), label: Text(_submitting ? 'Preparing…' : 'Confirm & Prepare Dispatch')),
    ]));
  }
}

// ---------------------------------------------------------------- History
class DispatchesScreen extends ConsumerStatefulWidget {
  const DispatchesScreen({super.key});
  @override ConsumerState<DispatchesScreen> createState() => _DispatchesState();
}
class _DispatchesState extends ConsumerState<DispatchesScreen> {
  String? _status; String _search = '';
  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'dispatch:manage');
    return PageScaffold(title: 'Route dispatches', subtitle: 'Consolidated route-sales sheets and the invoices they carry.',
      actions: [if (manage) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/dispatches/new'), icon: const Icon(Icons.merge_type), label: const Text('Merge Bills'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(hint: 'Dispatch number, vehicle, salesman or route', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 12),
        ChoiceRow(options: const [(null, 'All'), ('OUT_FOR_DELIVERY', 'Out for delivery'), ('COMPLETED', 'Delivered'), ('CANCELLED', 'Cancelled')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 12),
        PagedList(path: '/dispatches', query: {'status': _status, 'search': _search.isEmpty ? null : _search}..removeWhere((_, v) => v == null), emptyTitle: 'No dispatches yet',
          itemBuilder: (c, r) => RecordCard(title: s(r['dispatchNumber']), subtitle: '${dateText(r['dispatchDate'])} · ${s(r['routeNames'], 'No route')}', trailing: StatusChip(_dispatchStatus('${r['status']}'), tone: _dispatchTone('${r['status']}')),
            lines: ['${s(r['vehicleName'])} (${s(r['registrationNumber'])}) · ${s(r['salesmanName'], 'No salesman')}', '${plural(n(r['invoiceCount']), 'invoice')} · ${_rs(r['invoiceTotal'])}'], onTap: () => context.go('/dispatches/${r['id']}'))),
      ]));
  }
}

// ---------------------------------------------------------------- Detail
class DispatchDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const DispatchDetailScreen({super.key, required this.id});
  @override ConsumerState<DispatchDetailScreen> createState() => _DispatchDetailState();
}
class _DispatchDetailState extends ConsumerState<DispatchDetailScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await _fetch();
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  late Future<Json> _f = _fetch(); String? _busy;
  Future<Json> _fetch() => ref.read(apiProvider).map('/dispatches/${widget.id}');
  void _refresh() => setState(() { _f = _fetch(); });

  Future<void> _sheet(Json d, String mode) async {
    setState(() => _busy = mode);
    try {
      final actions = ref.read(pdfActionsProvider);
      final bytes = Uint8List.fromList(await ref.read(apiProvider).bytes('/dispatches/${widget.id}/sheet', query: {'download': mode == 'download' ? 'true' : null}));
      final name = 'Dispatch-${s(d['dispatchNumber'], 'sheet')}.pdf';
      if (!mounted) return;
      if (mode == 'download') { final where = await actions.save(bytes, name); if (mounted && where != null) notify(context, 'Saved $name'); }
      else if (mode == 'print') { await actions.print(bytes, name); }
      else { await actions.view(context, bytes, name); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = null); }
  }

  Future<void> _complete() async {
    setState(() => _busy = 'complete');
    await runAction(context, () => ref.read(apiProvider).post('/dispatches/${widget.id}/complete'), success: 'Dispatch completed.', done: _refresh);
    if (mounted) setState(() => _busy = null);
  }
  Future<void> _cancel() async {
    final reason = await reasonDialog(context, title: 'Cancel dispatch', label: 'Reason', min: 3, confirm: 'Cancel dispatch', danger: true, body: 'The invoices are released and can be dispatched again. Order goods taken out by this dispatch go back to godown stock, unless a shop has already received goods from that order.');
    if (reason == null || !mounted) return;
    setState(() => _busy = 'cancel');
    await runAction(context, () => ref.read(apiProvider).post('/dispatches/${widget.id}/cancel', {'reason': reason}), success: 'Dispatch cancelled.', done: _refresh);
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _deliver(String deliveryId) async {
    try {
      final delivery = await ref.read(apiProvider).map('/deliveries/$deliveryId');
      if (!mounted) return;
      final done = await showDialog<bool>(context: context, builder: (_) => RecordOutcomeDialog(delivery: delivery));
      if (done == true && mounted) _refresh();
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
  }
  Future<void> _money(String invoiceId) async {
    final done = await showDialog<bool>(context: context, builder: (_) => CollectionDialog(invoiceId: invoiceId));
    if (done == true && mounted) _refresh();
  }
  /// One row per bill: delivered or not, and how much was taken in cash and UPI.
  Widget _billRow(Json sh, Json? x) {
    final status = '${x?['status'] ?? ''}', delivered = status == 'DELIVERED';
    final cash = double.tryParse('${x?['cash']}') ?? 0, upi = double.tryParse('${x?['upi']}') ?? 0, total = double.tryParse('${x?['invoiceTotal']}') ?? 0;
    final waiting = double.tryParse('${x?['waiting']}') ?? 0;
    final paid = waiting > 0 ? 'Money entered, waiting for office check' : cash + upi <= 0 ? 'Unpaid' : cash + upi >= total ? 'Paid' : 'Part paid';
    final state = delivered ? 'Delivered' : status == 'PARTIALLY_DELIVERED' ? 'Partly delivered' : status == 'FAILED' ? 'Not delivered' : 'Not delivered yet';
    final money_ = [if (cash > 0) 'Cash ${money(x?['cash'])}', if (upi > 0) 'UPI ${money(x?['upi'])}'].join(' + ');
    final canDeliver = x?['deliveryId'] != null && !delivered && status != 'CANCELLED' && canDo(ref, 'delivery:record');
    final canTake = (delivered || status == 'PARTIALLY_DELIVERED') && waiting <= 0 && cash + upi < total && canDo(ref, 'payment:collect');   // entered once, never again
    return Column(key: ValueKey('bill-${sh['invoiceId']}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      ListTile(contentPadding: EdgeInsets.zero, leading: Icon(delivered ? Icons.check_box : Icons.check_box_outline_blank, color: delivered ? Colors.green : null),
        title: Text('${s(sh['invoiceNumber'])} · ${s(sh['shopName'])}'), subtitle: x == null ? null : Text('$state · $paid${money_.isEmpty ? '' : ' · $money_'}'),
        trailing: const Icon(Icons.chevron_right), onTap: () => context.go('/invoices/${sh['invoiceId']}')),
      if (canDeliver) actionButton('Deliver', () => _deliver('${x!['deliveryId']}'), icon: Icons.local_shipping_outlined, primary: true),
      if (canTake) actionButton('Add money', () => _money('${sh['invoiceId']}'), icon: Icons.payments_outlined),
      if (waiting > 0 && canDo(ref, 'payment:verify')) actionButton('Check in Payments', () => context.go('/payments'), icon: Icons.fact_check_outlined),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'dispatch:manage'), cancel = canDo(ref, 'dispatch:cancel');
    return FutureBuilder<Json>(future: _f, builder: (c, snap) {
      if (snap.hasError) return PageScaffold(title: 'Dispatch', child: ErrorPanel(snap.error!, onRetry: _refresh));
      if (!snap.hasData) return const PageScaffold(title: 'Dispatch', child: LoadingPanel());
      final d = snap.data!, active = d['status'] == 'OUT_FOR_DELIVERY';
      final notes = rows(d['notifications']);
      return PageScaffold(title: 'Dispatch ${s(d['dispatchNumber'])}', subtitle: '${dateText(d['dispatchDate'])} · ${s(d['vehicleName'])} (${s(d['registrationNumber'])}) · ${s(d['salesmanName'], 'No salesman')}',
        actions: [StatusChip(_dispatchStatus('${d['status']}'), tone: _dispatchTone('${d['status']}'))],
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ActionRow([
            actionButton('View sheet', () => _sheet(d, 'view'), icon: Icons.visibility_outlined, busy: _busy == 'view'), actionButton('Print sheet', () => _sheet(d, 'print'), icon: Icons.print_outlined, busy: _busy == 'print'),
            actionButton('Download PDF', () => _sheet(d, 'download'), icon: Icons.download_outlined, busy: _busy == 'download'),
            if (manage && active) actionButton('Complete dispatch', _complete, icon: Icons.check_circle_outline, primary: true, busy: _busy == 'complete'),
            if (cancel && active) actionButton('Cancel dispatch', _cancel, icon: Icons.cancel_outlined, danger: true, busy: _busy == 'cancel'),
          ]),
          const SizedBox(height: 12),
          Text('Routes: ${s(d['routeNames'], 'None')}${d['notes'] == null ? '' : ' · Note: ${d['notes']}'}${d['cancelReason'] == null ? '' : ' · Cancelled: ${d['cancelReason']}'}'),
          for (final w in (d['warnings'] as List? ?? const [])) Padding(padding: const EdgeInsets.only(top: 6), child: Text('$w', style: const TextStyle(color: InaivoColors.brick))),
          const SizedBox(height: 12),
          DispatchReportView(report: (d['report'] as Json?) ?? {}),
          const SizedBox(height: 12),
          SectionCard(title: 'Bills in this dispatch', subtitle: 'Deliver each bill and enter the money received', child: Column(children: [
            for (final sh in rows((d['report'] as Json?)?['shops'])) _billRow(sh, rows(d['deliveries']).where((x) => x['invoiceId'] == sh['invoiceId']).firstOrNull)])),
          if (manage) ...[const SizedBox(height: 12), SectionCard(title: 'Customer messages', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (notes.any((x) => x['status'] == 'NOT_CONFIGURED' || x['status'] == 'NO_PHONE'))
              const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('No SMS / WhatsApp provider is configured, so these messages have not been sent. Each is ready for its shop only.', style: TextStyle(color: InaivoColors.brick))),
            for (final x in notes) Padding(key: ValueKey('notification-${x['id']}'), padding: const EdgeInsets.only(bottom: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${s(x['shopName'])} · ${_notifyStatus('${x['status']}')}', style: const TextStyle(fontWeight: FontWeight.w700)), Text(s(x['message']), style: const TextStyle(fontSize: 13))])),
          ]))],
          const SizedBox(height: 12),
          SectionCard(title: 'History', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final e in rows(d['events'])) Text('${titleCase('${e['event']}')} · ${dateText(e['createdAt'], time: true)} · ${s(e['byName'], 'System')}${e['note'] == null ? '' : ' · ${e['note']}'}')])),
        ]));
    });
  }
  String _notifyStatus(String st) => const {'NOT_CONFIGURED': 'Not sent – no messaging provider configured', 'NO_PHONE': 'Not sent – shop has no phone number', 'PENDING': 'Queued', 'SENT': 'Sent', 'FAILED': 'Failed'}[st] ?? st;
}
