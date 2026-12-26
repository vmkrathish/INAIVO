import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../common/qty_fields.dart';
import '../invoices/product_carousel.dart';
import 'edit_lines.dart';
import 'orders_screens.dart' show orderProvider;
import 'quantity_card.dart';

class _Kept {
  final String itemId, unit; final int perUnit, was; final String? price;
  final TextEditingController qty;   // used only by a line that is neither cases nor pieces (a half or quarter case)
  _Kept(Map i) : itemId = '${i['id']}', unit = s(i['unitName']), was = n(i['orderedQuantity']),
      perUnit = n(i['orderedQuantity']) == 0 ? 1 : n(i['quantityPieces']) ~/ n(i['orderedQuantity']), price = i['unitPrice']?.toString(),
      qty = TextEditingController(text: '${n(i['orderedQuantity'])}');
}

/// One product on the order: a Cases box and a Loose pieces box over its case line and its piece line.
class _Row {
  final String productId, name; final String? code;
  final _Kept? caseLine, pieceLine; final List<_Kept> others;
  final TextEditingController cases, loose;
  _Row(this.productId, this.name, this.code, {this.caseLine, this.pieceLine, this.others = const []})
      : cases = TextEditingController(text: caseLine == null ? '' : '${caseLine.was}'), loose = TextEditingController(text: pieceLine == null ? '' : '${pieceLine.was}');
  bool get original => caseLine != null || pieceLine != null || others.isNotEmpty;
  int get before => (caseLine == null ? 0 : caseLine!.was * caseLine!.perUnit) + (pieceLine?.was ?? 0) + others.fold<int>(0, (t, k) => t + k.was * k.perUnit);
  int get otherPieces => others.fold<int>(0, (t, k) => t + (int.tryParse(k.qty.text) ?? 0) * k.perUnit);
  void restore() { cases.text = caseLine == null ? '' : '${caseLine!.was}'; loose.text = pieceLine == null ? '' : '${pieceLine!.was}'; for (final k in others) { k.qty.text = '${k.was}'; } }
  void dispose() { cases.dispose(); loose.dispose(); for (final k in others) { k.qty.dispose(); } }
}

/// Changes an order that is still waiting for approval. Quantities are entered as cases and loose pieces, exactly as on Create Bill; a line that stays keeps its agreed price.
/// A product or unit that was not on the order is priced today. The server lists every change and nothing is saved until it is confirmed.
class EditOrderScreen extends ConsumerStatefulWidget {
  final String id;
  const EditOrderScreen({super.key, required this.id});
  @override ConsumerState<EditOrderScreen> createState() => _EditOrderState();
}

class _EditOrderState extends ConsumerState<EditOrderScreen> {
  final List<_Row> _onOrder = []; final List<_Row> _removed = [];
  final _notes = TextEditingController(), _staffNote = TextEditingController();
  Json? _order; Object? _error; bool _busy = false;

  @override void initState() { super.initState(); _load(); }
  @override void dispose() { for (final r in [..._onOrder, ..._removed]) { r.dispose(); } _notes.dispose(); _staffNote.dispose(); super.dispose(); }

  static List<_Row> _rowsOf(Json o) {
    final byProduct = <String, List<Map>>{};
    for (final i in rows(o['items'])) { byProduct.putIfAbsent('${i['productId']}', () => []).add(i); }
    return [for (final e in byProduct.entries) () {
      _Kept? c, p; final others = <_Kept>[];
      for (final i in e.value) {
        final k = _Kept(i);
        if (p == null && isPieceLine(k.unit, k.perUnit)) { p = k; } else if (c == null && isCaseLine(k.unit, k.perUnit)) { c = k; } else { others.add(k); }
      }
      return _Row(e.key, s(e.value.first['productName']), e.value.first['productCode'] as String?, caseLine: c, pieceLine: p, others: others);
    }()];
  }

  Future<void> _load() async {
    setState(() { _error = null; _order = null; });
    try {
      final o = await ref.read(apiProvider).map('/orders/${widget.id}');
      if (!mounted) return;
      setState(() {
        _order = o; for (final r in [..._onOrder, ..._removed]) { r.dispose(); }
        _onOrder..clear()..addAll(_rowsOf(o)); _removed.clear();
        _notes.text = s(o['notes'], ''); _staffNote.text = s(o['staffNote'], '');
      });
    } catch (e) { if (mounted) setState(() => _error = e); }
  }

  List<Json> get _catalogue => ref.watch(orderCatalogueProvider).valueOrNull ?? const [];
  Json? _product(String productId) { for (final h in _catalogue) { if ('${h['productId']}' == productId) return h; } return null; }

  int? _per(_Row r, Json? h) => r.caseLine?.perUnit ?? (h == null || n(h['piecesPerCase']) < 1 ? null : n(h['piecesPerCase']));
  int _total(_Row r, Json? h) => (totalFor(r.cases.text, r.loose.text, _per(r, h)) ?? 0) + r.otherPieces;

  bool _isSelected(String productId) => _onOrder.any((r) => r.productId == productId);

  /// Select adds a product once. One that was on the order and was removed comes back as it was, at its agreed price.
  String? _select(Json h) {
    final id = '${h['productId']}', name = s(h['name']);
    if (_isSelected(id)) return null;
    final back = _removed.where((r) => r.productId == id).firstOrNull;
    setState(() {
      if (back != null) { _removed.remove(back); back.restore(); _onOrder.add(back); }
      else { _onOrder.add(_Row(id, name, h['productCode'] as String?)); }
    });
    return null;
  }

  void _remove(_Row r) => setState(() { _onOrder.remove(r); if (r.original) { _removed.add(r); } else { WidgetsBinding.instance.addPostFrameCallback((_) => r.dispose()); } });

  String? _problem(_Row r) {
    final h = _product(r.productId), per = _per(r, h), total = _total(r, h);
    if (totalFor(r.cases.text, r.loose.text, per) == null) return 'Enter whole numbers only.';
    if (total <= 0) return 'Enter a quantity, or remove the product.';
    if (r.others.any((k) => (int.tryParse(k.qty.text) ?? 0) <= 0)) return 'Every line needs a quantity.';
    final sellable = h?['sellablePieces'] == null ? null : n(h!['sellablePieces']);
    // only an INCREASE is stopped here; approval checks the whole order against the stock again
    if (sellable != null && total > r.before) return stockError(r.cases.text, r.loose.text, per, sellable - r.otherPieces);
    return null;
  }

  List<Map<String, dynamic>> _items(_Row r) {
    final h = _product(r.productId);
    return [
      for (final k in r.others) {'itemId': k.itemId, 'quantity': int.tryParse(k.qty.text) ?? 0},
      ...boxItems(productId: r.productId, cases: int.tryParse(r.cases.text) ?? 0, loose: int.tryParse(r.loose.text) ?? 0, caseItemId: r.caseLine?.itemId, pieceItemId: r.pieceLine?.itemId,
        caseUnitId: h?['caseUnitId'] as String?, pieceUnitId: h?['pieceUnitId'] as String?),
    ];
  }

  Json _body() => {
    'items': [for (final r in _onOrder) ..._items(r)],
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
      if (ApiFailure.from(e).code == 'INSUFFICIENT_STOCK') ref.invalidate(orderCatalogueProvider);   // show the stock as it is now
      if (mounted) notify(context, failureText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// What the agency charges for this row. Cases or loose pieces added to a product already on the order use its agreed price.
  String _priceNote(_Row r) {
    if (!r.original) return "New on this order · today's price";
    final agreed = [for (final k in [r.caseLine, r.pieceLine, ...r.others]) if (k != null) '${k.unit}${k.perUnit > 1 ? ' of ${piecesText(k.perUnit)}' : ''}: ${k.price == null ? 'price to be confirmed' : '${money(k.price)} a piece (agreed)'}'];
    final known = [r.caseLine, r.pieceLine, ...r.others].any((k) => k != null && k.price != null);
    String added(String what) => known ? '$what are added at the agreed price.' : "$what are priced at today's price.";
    return [
      ...agreed,
      if (r.caseLine == null && (int.tryParse(r.cases.text) ?? 0) > 0) added('Cases'),
      if (r.pieceLine == null && (int.tryParse(r.loose.text) ?? 0) > 0) added('Loose pieces'),
    ].join('\n');
  }

  Widget _card(_Row r) {
    final h = _product(r.productId), per = _per(r, h);
    return QuantityCard(key: ValueKey('edit-${r.productId}'), id: r.productId, name: r.name, code: r.code ?? h?['productCode'] as String?, imageFileId: h?['imageFileId'] as String?,
      perCase: per, available: h?['sellablePieces'] == null ? null : n(h!['sellablePieces']), note: _priceNote(r), total: _total(r, h), error: _problem(r),
      removeKey: Key('remove-${r.productId}'), removeTip: 'Remove ${r.name}', onRemove: () => _remove(r),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        QtyFields(cases: r.cases, loose: r.loose, perCase: per, strict: true, autoApply: false, hideSummary: true,
          casesDisabled: r.caseLine == null && h?['caseUnitId'] == null, looseDisabled: r.pieceLine == null && h?['pieceUnitId'] == null, onChanged: () => setState(() {})),
        for (final k in r.others) Padding(padding: const EdgeInsets.only(top: 8), child: TextField(key: Key('qty-${k.itemId}'), controller: k.qty, keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], decoration: deco('Quantity (${k.unit})'), onChanged: (_) => setState(() {}))),
      ]));
  }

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
    final ready = _onOrder.isNotEmpty && _onOrder.every((r) => _problem(r) == null);
    return PageScaffold(refreshable: false, title: title, subtitle: '${s(o['shopName'])} · waiting for approval. Each product keeps the price agreed on this order.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(title: 'Add a product', child: ProductCarousel(source: orderCatalogueProvider, onSelect: _select, isSelected: _isSelected, selectOnce: true)),
        const SizedBox(height: 12),
        SectionCard(title: 'Products on this Order', child: _onOrder.isEmpty
          ? const Text('An order needs at least one product.', style: TextStyle(color: InaivoColors.brick))
          : Column(key: const Key('edit-lines'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final r in _onOrder) _card(r)])),
        const SizedBox(height: 12),
        SectionCard(title: 'Details', child: Column(children: [
          TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Note or reference')),
          TextField(controller: _staffNote, maxLength: 500, maxLines: 2, decoration: deco('Internal note (office only)', help: 'Optional. The customer never sees this.')),
        ])),
        const SizedBox(height: 12),
        Align(alignment: Alignment.centerLeft, child: FilledButton(key: const Key('review-changes'), style: FilledButton.styleFrom(minimumSize: const Size(200, 48)),
            onPressed: ready && !_busy ? _review : null, child: Text(_busy ? 'Working…' : 'Review changes'))),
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
      'ADDED' => "${what}added ${c['quantityAfter']} at ${c['priceBasis'] == 'AGREED' ? 'the agreed price' : "today's price (newly priced)"}, ${money(c['lineTotalAfter'] ?? '0')}",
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
