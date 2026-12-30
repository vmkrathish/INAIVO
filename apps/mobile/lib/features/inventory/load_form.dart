import 'load_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../invoices/product_carousel.dart';
import '../reports/report_qty.dart';
import 'load_quantity.dart';
import 'qty_lines.dart';

/// Godown stock that can still be put on a vehicle: not promised to an order and not already asked for by a waiting load.
final loadStockProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final list = rows((await ref.watch(apiProvider).map('/inventory/stock', query: {'limit': 500}))['items']);
  return [for (final r in list) () {
    final free = n(r['availablePieces'] ?? r['totalPieces']) - n(r['pendingOutPieces']);
    return <String, dynamic>{'productId': '${r['productId']}', 'productCode': r['productCode'], 'name': r['productName'], 'brand': r['brand'], 'brandId': r['brand'], 'categoryId': r['categoryId'], 'category': r['category'],
      'imageFileId': r['imageFileId'], 'piecesPerCase': n(r['piecesPerCase']), 'sellablePieces': free < 0 ? 0 : free};
  }()]..sort((a, b) => n(b['sellablePieces']).compareTo(n(a['sellablePieces'])));
});

/// Pieces per product in this vehicle's requests of one direction that still wait for approval.
Future<Map<String, int>> waitingOn(Api api, String vehicleId, String direction) async {
  final waiting = <String, int>{};
  final pending = rows((await api.map('/inventory/loads', query: {'status': 'PENDING', 'vehicleId': vehicleId, 'limit': 200}))['items']);
  for (final load in pending.where((l) => l['direction'] == direction)) {
    for (final i in rows((await api.map('/inventory/loads/${load['id']}'))['items'])) {
      waiting['${i['productId']}'] = (waiting['${i['productId']}'] ?? 0) + n(i['totalPieces']);
    }
  }
  return waiting;
}

/// What is left on a vehicle and not already asked to come back.
Future<List<Json>> vehicleLeftover(Api api, String vehicleId) async {
  final held = rows((await api.map('/inventory/vehicles/$vehicleId/stock'))['items']);
  final waiting = await waitingOn(api, vehicleId, 'UNLOAD');
  return [for (final r in held) if (n(r['totalPieces']) - (waiting['${r['productId']}'] ?? 0) > 0) {...r, 'leftPieces': n(r['totalPieces']) - (waiting['${r['productId']}'] ?? 0)}];
}

/// Load a vehicle by picking products, or send what is left on it back to the godown. Either way stock moves only when approved.
class LoadFormScreen extends ConsumerStatefulWidget {
  /// Set when opened from a request: the vehicle is already chosen.
  final String? vehicleId, direction;
  const LoadFormScreen({super.key, this.vehicleId, this.direction});
  @override ConsumerState<LoadFormScreen> createState() => _LoadFormState();
}

class _LoadFormState extends ConsumerState<LoadFormScreen> {
  final _load = <QtyLine>[], _unload = <QtyLine>[]; final _notes = TextEditingController();
  String? _vehicle; String _direction = 'LOAD'; bool _busy = false, _reading = false; Object? _failed; int _gen = 0;
  final _left = <String, int?>{};
  List<Json>? _board; Map<String, int> _coming = const {}; // loading: what the vehicle holds now, and loads not yet approved
  late Future<List<Json>> _vehicles = ref.read(apiProvider).list('/inventory/vehicles');

  @override
  void initState() {
    super.initState();
    _vehicle = widget.vehicleId;
    if (widget.direction == 'UNLOAD') _direction = 'UNLOAD';
    if (_vehicle != null) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _fill(); });
  }

  bool get _unloading => _direction == 'UNLOAD';
  List<QtyLine> get _lines => _unloading ? _unload : _load;

  @override
  void dispose() { _notes.dispose(); for (final l in [..._load, ..._unload]) { l.dispose(); } super.dispose(); }

  /// Fills the unload list with everything left on the chosen vehicle.
  Future<void> _fill() async {
    final gen = ++_gen, vehicle = _vehicle;
    for (final l in _unload) { l.dispose(); }
    setState(() { _unload.clear(); _left.clear(); _board = null; _coming = const {}; _failed = null; _reading = _unloading && vehicle != null; });
    if (vehicle == null) return;
    if (!_unloading) return _readBoard(gen, vehicle);
    try {
      final held = await vehicleLeftover(ref.read(apiProvider), vehicle);
      if (!mounted || gen != _gen) return;
      setState(() {
        for (final r in held) {
          final id = '${r['productId']}', per = n(r['piecesPerCase']), pieces = n(r['leftPieces']);
          final line = QtyLine(productId: id, name: s(r['productName']), code: s(r['productCode'], ''), perCase: per);
          line.cases.text = per > 0 && pieces >= per ? '${pieces ~/ per}' : '';
          final loose = per > 0 ? pieces % per : pieces;
          line.loose.text = loose > 0 ? '$loose' : '';
          _unload.add(line); _left[id] = pieces;
        }
        _reading = false;
      });
    } catch (e) {
      if (mounted && gen == _gen) setState(() { _failed = e; _reading = false; });
    }
  }

  Future<void> _readBoard(int gen, String vehicle) async {
    try {
      final api = ref.read(apiProvider);
      final held = rows((await api.map('/inventory/vehicles/$vehicle/stock'))['items']);
      final coming = await waitingOn(api, vehicle, 'LOAD');
      if (mounted && gen == _gen) setState(() { _board = held; _coming = coming; });
    } catch (e) {
      if (mounted && gen == _gen) setState(() => _failed = e);
    }
  }

  bool _isOnBoard(String id) => _board?.any((r) => '${r['productId']}' == id && n(r['totalPieces']) > 0) ?? false;

  Map<String, int>? get _onBoard => _board == null ? null : {for (final r in _board!) '${r['productId']}': n(r['totalPieces'])};

  /// What the chosen vehicle already carries, each with a button to load more of it.
  Widget _boardCard(List<Json>? stock) {
    final board = _board;
    if (_failed != null) return ErrorPanel(_failed!, onRetry: _fill);
    if (board == null) return const LoadingPanel();
    final held = [for (final r in board) if (n(r['totalPieces']) > 0) r];
    if (held.isEmpty && _coming.isEmpty) return const Text('Nothing is on this vehicle now.', key: Key('board-empty'), style: TextStyle(color: InaivoColors.inkMuted));
    final godown = {for (final p in stock ?? const <Json>[]) '${p['productId']}': p};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_coming.isNotEmpty) const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('A load for this vehicle is already waiting for approval. Check it before adding the same stock again.',
          key: Key('board-waiting'), style: TextStyle(color: Color(0xFF8A5A00), fontSize: 12.5, fontWeight: FontWeight.w600))),
      for (final r in held) () {
        final id = '${r['productId']}', per = n(r['piecesPerCase']), hit = godown[id], free = hit == null ? 0 : n(hit['sellablePieces']), added = _load.any((l) => l.productId == id);
        // once added, the quantity is typed right here
        if (added) return LoadQtyEditor(key: ValueKey('inline-$id'), lines: _load, available: _available(stock), unloading: false, onBoard: _onBoard, show: (l) => l.productId == id, onChanged: () => setState(() {}));
        return Padding(key: ValueKey('board-$id'), padding: const EdgeInsets.only(bottom: 10), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(r['productName']), style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('On vehicle: ${reportQtyText(n(r['totalPieces']), per)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: InaivoColors.forest)),
            Text('In godown: ${stock == null ? '…' : reportQtyText(free, per)}', style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
          ])),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(key: ValueKey('extra-$id'), style: FilledButton.styleFrom(minimumSize: const Size(0, 42)), icon: const Icon(Icons.add, size: 18), label: Text(stock != null && free <= 0 ? 'No stock' : 'Add extra'),
              onPressed: free <= 0 ? null : () { final why = _add(hit!); if (why != null) notify(context, why, error: true); }),
        ]));
      }(),
    ]);
  }

  String? _add(Json h) {
    final id = '${h['productId']}', per = n(h['piecesPerCase']), free = n(h['sellablePieces']);
    if (_load.any((l) => l.productId == id)) return '${h['name']} is already in the list below.';
    if (free <= 0) return 'There is no ${h['name']} left in the godown.';
    final line = QtyLine(productId: id, name: s(h['name']), code: s(h['productCode'], ''), perCase: per);
    if (per > 0 && free >= per) { line.cases.text = '1'; } else { line.loose.text = '1'; }
    setState(() => _load.add(line));
    return null;
  }

  Map<String, int?> _available(List<Json>? stock) => _unloading ? _left : {for (final p in stock ?? const <Json>[]) '${p['productId']}': n(p['sellablePieces'])};

  String _summary() {
    var cases = 0, loose = 0;
    for (final l in _lines) { final t = l.total ?? 0; if (l.perCase > 0) { cases += t ~/ l.perCase; loose += t % l.perCase; } else { loose += t; } }
    return '${_lines.length} ${_lines.length == 1 ? 'product' : 'products'} · ${reportCasesText(cases, loose)}';
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      final d = await ref.read(apiProvider).post('/inventory/loads', {'vehicleId': _vehicle, 'direction': _direction, if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), 'items': [for (final l in _lines) l.toJson()]}) as Json;
      if (mounted) { notify(context, 'Submitted for approval.'); context.go('/inventory/loads/${d['id']}'); }
    } catch (e) {
      if (mounted) { notify(context, failureText(e), error: true); setState(() => _busy = false); }
    }
  }

  Widget _vehicleTile(Json v) {
    final id = '${v['id']}', on = _vehicle == id, salesman = v['salesmanName'];
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: Semantics(button: true, selected: on, child: InkWell(key: ValueKey('vehicle-$id'), borderRadius: BorderRadius.circular(12),
      onTap: () { if (on) return; _vehicle = id; _fill(); },
      child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: on ? InaivoColors.forestTint : Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: on ? InaivoColors.forest : InaivoColors.line, width: on ? 2 : 1)),
        child: Row(children: [
          Icon(Icons.local_shipping_outlined, color: on ? InaivoColors.forest : InaivoColors.inkMuted), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${s(v['vehicleName'])} · ${s(v['registrationNumber'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(salesman == null ? 'No salesman: assign one before loading' : '$salesman · ${n(v['productCount'])} ${n(v['productCount']) == 1 ? 'product' : 'products'} on board',
                style: TextStyle(fontSize: 12.5, color: salesman == null ? InaivoColors.brick : InaivoColors.inkMuted)),
          ])),
          if (on) const Icon(Icons.check_circle, color: InaivoColors.forest),
        ])))));
  }

  Widget _way(String value, String label, IconData icon) {
    final on = _direction == value, look = wayLook(value == 'UNLOAD');
    return Expanded(child: InkWell(key: ValueKey('direction-$value'), borderRadius: BorderRadius.circular(12), onTap: () { if (on) return; _direction = value; _fill(); },
      child: Container(padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8), decoration: BoxDecoration(color: on ? look.ink : look.tint, borderRadius: BorderRadius.circular(12), border: Border.all(color: look.ink, width: 1.4)),
        child: Column(children: [Icon(icon, color: on ? Colors.white : look.ink), const SizedBox(height: 4), Text(label, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: on ? Colors.white : InaivoColors.ink))]))));
  }

  @override
  Widget build(BuildContext context) {
    final stock = _unloading ? null : ref.watch(loadStockProvider).valueOrNull;
    final available = _available(stock);
    final ok = _vehicle != null && !linesInvalid(_lines, available: available);
    void changed() => setState(() {});
    return PageScaffold(refreshable: false, title: 'Load / unload a vehicle', subtitle: 'Submitted for approval. Stock moves when it is approved.',
      actions: [TextButton.icon(onPressed: () => context.go('/inventory/vehicles'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [_way('LOAD', 'Load onto vehicle', Icons.upload_outlined), const SizedBox(width: 10), _way('UNLOAD', 'Unload to godown', Icons.download_outlined)]),
        const SizedBox(height: 14),
        SectionCard(title: '1. Choose the vehicle', child: FutureBuilder<List<Json>>(future: _vehicles, builder: (c, snap) {
          if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _vehicles = ref.read(apiProvider).list('/inventory/vehicles'); }));
          if (!snap.hasData) return const LoadingPanel();
          final live = snap.data!.where((v) => v['active'] == true).toList();
          if (live.isEmpty) return const Text('There is no active vehicle yet.');
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final v in live) _vehicleTile(v)]);
        })),
        const SizedBox(height: 16),
        if (!_unloading) ...[
          if (_vehicle != null) ...[
            SectionCard(title: '2. Already on this vehicle', child: _boardCard(stock)),
            const SizedBox(height: 16),
          ],
          SectionCard(title: _vehicle == null ? '2. Pick the products' : '3. Pick other products', child: ProductCarousel(source: loadStockProvider, onSelect: _add, isSelected: (id) => _load.any((l) => l.productId == id), selectOnce: true, showPrice: false)),
          if (_load.any((l) => !_isOnBoard(l.productId))) ...[
            const SizedBox(height: 16),
            SectionCard(title: _vehicle == null ? '3. Set the quantity' : '4. Extra quantity to load', child: LoadQtyEditor(lines: _load, available: available, unloading: false, onBoard: _onBoard, show: (l) => !_isOnBoard(l.productId), onChanged: changed)),
          ],
        ] else
          SectionCard(title: '2. Stock left on the vehicle', child: _vehicle == null
              ? const Text('Choose a vehicle to see what is left on it.', style: TextStyle(color: InaivoColors.inkMuted))
              : _reading ? const LoadingPanel()
              : _failed != null ? ErrorPanel(_failed!, onRetry: _fill)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (_unload.isEmpty) const Text('Nothing is left on this vehicle to unload.', key: Key('unload-nothing'))
                  else const Text('Everything left on the vehicle is filled in. Change a quantity, or remove a product to keep it on the vehicle.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
                  Align(alignment: Alignment.centerLeft, child: TextButton.icon(key: const Key('unload-all'), onPressed: _fill, icon: const Icon(Icons.restart_alt), label: const Text('Fill all stock again'))),
                  LoadQtyEditor(lines: _unload, available: available, unloading: true, onChanged: changed),
                ])),
        const SizedBox(height: 16),
        TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Notes (optional)')),
        if (_lines.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Container(key: const Key('load-summary'), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(12)),
          child: Text(_summary(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: InaivoColors.forest)))),
        FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 48)), icon: const Icon(Icons.send_outlined), label: Text(_busy ? 'Submitting…' : 'Submit for approval'), onPressed: ok && !_busy ? _submit : null),
      ]));
  }
}
