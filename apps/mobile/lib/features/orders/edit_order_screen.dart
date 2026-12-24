import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../invoices/product_carousel.dart';
import 'orders_screens.dart' show orderProvider;

class _Kept {
  final String itemId, productId, name, unit; final int perUnit, was; final String? packagingOptionId, price;
  final TextEditingController qty;
  _Kept(Map i) : itemId = '${i['id']}', productId = '${i['productId']}', name = s(i['productName']), unit = s(i['unitName']), was = n(i['orderedQuantity']),
      perUnit = n(i['orderedQuantity']) == 0 ? 1 : n(i['quantityPieces']) ~/ n(i['orderedQuantity']), packagingOptionId = i['packagingOptionId'] as String?, price = i['unitPrice']?.toString(),
      qty = TextEditingController(text: '${n(i['orderedQuantity'])}');
}

class _Unit { final String id, label; final int pieces; const _Unit(this.id, this.label, this.pieces); }

class _Added {
  final String productId, name; final int perCase; final List<_Unit> units; final int? sellable;
  String unitId; final qty = TextEditingController(text: '1');
  _Added(this.productId, this.name, this.perCase, this.units, this.sellable) : unitId = units.first.id;
}

String _pieces(int v) => '$v ${v == 1 ? 'piece' : 'pieces'}';

/// Changes an order that is still waiting for approval, on its ORIGINAL lines: each keeps its unit, pack size and agreed price (nothing is converted or re-priced).
/// Only a newly added product is priced today. The server lists every change and nothing is saved until it is confirmed.
class EditOrderScreen extends ConsumerStatefulWidget {
  final String id;
  const EditOrderScreen({super.key, required this.id});
  @override ConsumerState<EditOrderScreen> createState() => _EditOrderState();
}

class _EditOrderState extends ConsumerState<EditOrderScreen> {
  final List<_Kept> _kept = []; final List<_Added> _added = [];
  final _notes = TextEditingController(), _staffNote = TextEditingController();
  Json? _order; Object? _error; bool _busy = false;

  @override void initState() { super.initState(); _load(); }
  @override void dispose() { for (final k in _kept) { k.qty.dispose(); } for (final a in _added) { a.qty.dispose(); } _notes.dispose(); _staffNote.dispose(); super.dispose(); }

  Future<void> _load() async {
    setState(() { _error = null; _order = null; });
    try {
      final o = await ref.read(apiProvider).map('/orders/${widget.id}');
      if (!mounted) return;
      setState(() {
        _order = o; _kept..clear()..addAll([for (final i in rows(o['items'])) _Kept(i)]);
        _notes.text = s(o['notes'], ''); _staffNote.text = s(o['staffNote'], '');
      });
    } catch (e) { if (mounted) setState(() => _error = e); }
  }

  List<Json> get _catalogue => ref.watch(orderCatalogueProvider).valueOrNull ?? const [];
  Json? _product(String productId) { for (final h in _catalogue) { if ('${h['productId']}' == productId) return h; } return null; }

  /// Units of a product that are not on the order yet (a product and unit appear once).
  List<_Unit> _freeUnits(Json h) {
    final per = n(h['piecesPerCase']) < 1 ? 1 : n(h['piecesPerCase']);
    return [if (h['caseUnitId'] != null) _Unit('${h['caseUnitId']}', 'Case', per), if (h['pieceUnitId'] != null) _Unit('${h['pieceUnitId']}', 'Piece', 1)]
        .where((u) => !_kept.any((k) => k.productId == '${h['productId']}' && k.packagingOptionId == u.id)).toList();
  }

  bool _isSelected(String productId) => _added.any((a) => a.productId == productId) || _kept.any((k) => k.productId == productId);

  /// Ticking a card: one more on the line this product already has (added now, or already on the order); otherwise a new line.
  String? _select(Json h) {
    final id = '${h['productId']}', name = s(h['name']);
    final sellable = h['sellablePieces'] == null ? null : n(h['sellablePieces']);
    // One more CASE of the product, on its case line when it has one, never past the godown stock.
    final per = n(h['piecesPerCase']) < 1 ? 1 : n(h['piecesPerCase']), caseId = '${h['caseUnitId']}';
    final onOrder = _kept.where((x) => x.productId == id).fold<int>(0, (t, x) => t + (int.tryParse(x.qty.text) ?? 0) * x.perUnit)
        + _added.where((x) => x.productId == id).fold<int>(0, (t, x) => t + (int.tryParse(x.qty.text) ?? 0) * x.units.firstWhere((u) => u.id == x.unitId).pieces);
    if (sellable != null && sellable <= 0) return '$name: nothing is available in the godown.';
    if (sellable != null && onOrder == 0 && sellable < per) {   // under a case left and none on the order: take what exists, by the piece
      final units = _freeUnits(h), pieceId = '${h['pieceUnitId']}';
      if (!units.any((u) => u.id == pieceId)) return '$name: less than a full case is available.';
      setState(() => _added.add(_Added(id, name, per, units, sellable)..unitId = pieceId..qty.text = '$sellable'));
      return null;
    }
    if (sellable != null && sellable - onOrder < per) return sellable <= onOrder ? '$name: all the available stock is already on the order.' : '$name: only ${sellable - onOrder} more pieces available, less than a case. Enter loose pieces to add them.';
    void more(TextEditingController c) => setState(() => c.text = '${(int.tryParse(c.text) ?? 0) + 1}');
    for (final a in _added) { if (a.productId == id && a.unitId == caseId) { more(a.qty); return null; } }
    for (final k in _kept) { if (k.productId == id && k.packagingOptionId == caseId) { more(k.qty); return null; } }
    final units = _freeUnits(h);
    if (!units.any((u) => u.id == caseId)) return '$name cannot be ordered by the case at the moment.';
    setState(() => _added.add(_Added(id, name, per, units, sellable)..unitId = caseId));
    return null;
  }

  List<String> get _problems {
    final out = <String>[];
    if (_kept.isEmpty && _added.isEmpty) out.add('An order needs at least one product.');
    for (final k in _kept) { if ((int.tryParse(k.qty.text) ?? 0) <= 0) out.add('${k.name}: enter a quantity, or remove the line.'); }
    for (final a in _added) { if ((int.tryParse(a.qty.text) ?? 0) <= 0) out.add('${a.name}: enter a quantity, or remove the line.'); }
    for (final id in {..._kept.map((k) => k.productId), ..._added.map((a) => a.productId)}) {
      final h = _product(id);
      if (h == null || h['sellablePieces'] == null) continue;
      final sellable = n(h['sellablePieces']), k = _kept.where((x) => x.productId == id), a = _added.where((x) => x.productId == id);
      final now = k.fold<int>(0, (t, x) => t + (int.tryParse(x.qty.text) ?? 0) * x.perUnit) + a.fold<int>(0, (t, x) => t + (int.tryParse(x.qty.text) ?? 0) * x.units.firstWhere((u) => u.id == x.unitId).pieces);
      final before = k.fold<int>(0, (t, x) => t + x.was * x.perUnit);
      // only an INCREASE is stopped here; approval checks the whole order against the stock again
      if (now > sellable && (a.isNotEmpty || now > before)) out.add('${s(h['name'])}: only ${_pieces(sellable)} available in the godown.');
    }
    return out;
  }

  Json _body() => {
    'items': [for (final k in _kept) {'itemId': k.itemId, 'quantity': int.parse(k.qty.text)}, for (final a in _added) {'productId': a.productId, 'packagingOptionId': a.unitId, 'quantity': int.parse(a.qty.text)}],
    if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), if (_staffNote.text.trim().isNotEmpty) 'staffNote': _staffNote.text.trim(), 'expectedRev': _order?['billingRev'] ?? 0};

  Future<void> _review() async {
    if (_busy) return;
    setState(() => _busy = true);
    final api = ref.read(apiProvider), body = _body();
    try {
      final p = await api.post('/orders/${widget.id}/edit-preview', body) as Json;
      if (!mounted) return;
      final ok = await showDialog<bool>(context: context, builder: (_) => _ChangeDialog(p));
      if (ok != true) return;
      await api.put('/orders/${widget.id}', body);
      ref.invalidate(orderProvider(widget.id));
      if (mounted) { notify(context, 'Order ${s(_order?['orderNumber'], '')} updated'); context.go('/orders/${widget.id}'); }
    } catch (e) {
      if (mounted) notify(context, failureText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _qtyField(TextEditingController c, String label, {Key? key}) => TextField(key: key, controller: c, keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], decoration: deco(label), onChanged: (_) => setState(() {}));

  Widget _line({required String name, required String sub, required VoidCallback onRemove, required String removeTip, required Widget input}) => Padding(padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name, style: const TextStyle(fontWeight: FontWeight.w700)), Text(sub, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))])),
          IconButton(tooltip: removeTip, icon: const Icon(Icons.delete_outline), onPressed: onRemove),
        ]),
        const SizedBox(height: 6), input,
      ]));

  @override
  Widget build(BuildContext context) {
    final o = _order, title = 'Edit order ${s(o?['orderNumber'], '')}';
    if (_error != null) return PageScaffold(refreshable: false, title: title, child: ErrorPanel(_error!, onRetry: _load));
    if (o == null) return PageScaffold(refreshable: false, title: title, child: const LoadingPanel());
    if (o['editable'] != true || !canDo(ref, 'order:manage')) {
      return PageScaffold(refreshable: false, title: title, child: Column(children: [
        const EmptyState(icon: Icons.lock_outline, title: 'This order can no longer be edited', body: 'Only an order waiting for approval can be changed, by office staff.'),
        FilledButton(onPressed: () => context.go('/orders/${widget.id}'), child: const Text('View order')),
      ]));
    }
    final problems = _problems;
    return PageScaffold(refreshable: false, title: title, subtitle: '${s(o['shopName'])} · waiting for approval. Each product keeps the unit and price agreed on this order.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(title: 'Products on this order', child: Column(children: [
          for (final k in _kept) KeyedSubtree(key: ValueKey(k.itemId), child: _line(name: k.name,
              sub: '${k.unit}${k.perUnit > 1 ? ' of ${_pieces(k.perUnit)}' : ''} · ${k.price == null ? 'price to be confirmed' : '${money(k.price)} a piece (agreed)'}',
              removeTip: 'Remove ${k.name} ${k.unit}', onRemove: () => setState(() => _kept.remove(k)),
              input: _qtyField(k.qty, 'Quantity (${k.unit}) · was ${k.was}', key: Key('qty-${k.itemId}')))),
          for (final a in _added) KeyedSubtree(key: ValueKey('new-${a.productId}'), child: _line(name: a.name, sub: "New on this order · today's price · 1 case = ${_pieces(a.perCase)}",
              removeTip: 'Remove ${a.name}', onRemove: () => setState(() => _added.remove(a)),
              input: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ChoiceRow(options: [for (final u in a.units) (u.id, u.label)], value: a.unitId, onChanged: (v) => setState(() => a.unitId = v ?? a.unitId)),
                const SizedBox(height: 8), _qtyField(a.qty, 'Quantity', key: Key('new-qty-${a.productId}')),
              ]))),
        ])),
        const SizedBox(height: 12),
        SectionCard(title: 'Add a product', child: ProductCarousel(source: orderCatalogueProvider, onSelect: _select, isSelected: _isSelected)),
        const SizedBox(height: 12),
        SectionCard(title: 'Details', child: Column(children: [
          TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Note or reference')),
          TextField(controller: _staffNote, maxLength: 500, maxLines: 2, decoration: deco('Internal note (office only)', help: 'Optional. The customer never sees this.')),
        ])),
        const SizedBox(height: 12),
        for (final p in problems) Text(p, style: const TextStyle(color: InaivoColors.brick)),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerLeft, child: FilledButton(key: const Key('review-changes'), style: FilledButton.styleFrom(minimumSize: const Size(200, 48)),
            onPressed: problems.isEmpty && !_busy ? _review : null, child: Text(_busy ? 'Working…' : 'Review changes'))),
      ]));
  }
}

class _ChangeDialog extends StatelessWidget {
  final Json preview;
  const _ChangeDialog(this.preview);

  static String _text(Map c) {
    final what = '${s(c['productName'])} (${s(c['unitName'])}): ';
    return switch (c['kind']) {
      'REMOVED' => '${what}removed (was ${c['quantityBefore']}, ${money(c['lineTotalBefore'] ?? '0')})',
      'ADDED' => "${what}added ${c['quantityAfter']} at today's price, ${money(c['lineTotalAfter'] ?? '0')}",
      _ => '${what}quantity ${c['quantityBefore']} → ${c['quantityAfter']}, ${money(c['lineTotalBefore'] ?? '0')} → ${money(c['lineTotalAfter'] ?? '0')}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final changes = rows(preview['changes']);
    return AlertDialog(title: const Text('Confirm the changes'), scrollable: true, content: SizedBox(width: 440, child: Column(key: const Key('change-summary'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (changes.isEmpty) const Text('No product, quantity or price changes. Only the notes are saved.'),
      for (final c in changes) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_text(c))),
      Text('Order total before discount: ${money(preview['subtotalBefore'] ?? '0')} → ${money(preview['subtotalAfter'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
    ])), actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep editing')),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(160, 44)), onPressed: () => Navigator.pop(context, true), child: const Text('Confirm and save')),
    ]);
  }
}
