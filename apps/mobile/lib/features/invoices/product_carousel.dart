// ignore_for_file: curly_braces_in_flow_control_structures
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../catalogue/product_filters.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../orders/quantity_card.dart' show SelectButton;
import 'invoice_screens.dart' show rs;

/// Every billable product (GET /invoices/lookup/products?all=true): loaded when the screen opens, searched on the device.
final invoiceCatalogueProvider = FutureProvider.autoDispose<List<Json>>((ref) => ref.watch(apiProvider).list('/invoices/lookup/products', query: {'all': true}));

/// The catalogue an ORDER is built from (GET /orders/catalogue): approved products with their ordering units, approved price and the godown stock not yet promised.
final orderCatalogueProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final api = ref.watch(apiProvider);
  final list = await withCategories(api, await wholeOrderCatalogue(api));
  return [for (final p in list.map(orderHit)) if (p != null) p];
});

/// A server that does not yet send category and brand on the order catalogue: read them from the product list instead, so both filters still work.
Future<List<Json>> withCategories(Api api, List<Json> list) async {
  if (list.isEmpty || list.first.containsKey('categoryId')) return list;
  try {
    final by = <String, Json>{};
    for (var offset = 0; ; offset += _page) {
      final page = await api.list('/products', query: {'status': 'APPROVED', 'limit': _page, if (offset > 0) 'offset': offset}), before = by.length;
      for (final p in page) { by['${p['id']}'] = p; }
      if (page.length < _page || by.length == before) break;
    }
    return [for (final p in list) {...p, for (final k in const ['categoryId', 'category', 'brandId']) if (by['${p['productId']}']?[k] != null) k: by['${p['productId']}']![k]}];
  } catch (_) {
    return list;   // the filters are a convenience: ordering still works without them
  }
}

const _page = 500;
/// Every approved product, read page by page: nothing is left out of the row or the search however large the catalogue grows.
/// Stops on a short page, or on a page that brings nothing new (a server that does not know `offset`).
Future<List<Json>> wholeOrderCatalogue(Api api) async {
  final seen = <String, Json>{};
  for (var offset = 0; ; offset += _page) {
    final page = await api.list('/orders/catalogue', query: {'inStockOnly': false, 'limit': _page, if (offset > 0) 'offset': offset}), before = seen.length;
    for (final p in page) { seen['${p['productId']}'] = p; }
    if (page.length < _page || seen.length == before) return seen.values.toList();
  }
}

/// One catalogue row in the shape a card reads; null when it cannot be ordered by the case.
Json? orderHit(Json p) {
  Json? caseU, pieceU;
  for (final u in rows(p['units'])) { if (u['unitCode'] == 'PIECE') { pieceU = u; } else if (u['unitCode'] == 'CASE') { caseU = u; } }
  final per = n(p['casePieces']);
  if (caseU == null || per < 1) return null;
  return {'productId': '${p['productId']}', 'productCode': p['productCode'], 'name': p['name'], 'brand': p['brand'], 'brandId': p['brandId'] ?? p['brand'], 'categoryId': p['categoryId'], 'category': p['category'], 'raw': p, 'imageFileId': p['imageFileId'], 'piecesPerCase': per,
    'ratePerCase': caseU['unitPrice'], 'sellablePieces': p['orderablePieces'], 'caseUnitId': '${caseU['id']}', 'pieceUnitId': pieceU == null ? null : '${pieceU['id']}', 'needsPrice': caseU['unitPrice'] == null || p['priced'] == false};
}

/// Returns why a product could not be added, or null when it was.
typedef SelectProduct = String? Function(Json hit);

/// A tick adds the product, shows "Added" for a moment and clears itself, so the same product can be ticked again to add more. It cannot be ticked twice while it shows "Added".
/// [onPick] returns why nothing was added, or null when it was: a refusal is never shown as success.
class PickBox extends StatefulWidget {
  final String name, label;
  final String? Function()? onPick;
  const PickBox({super.key, required this.name, required this.label, required this.onPick});
  @override State<PickBox> createState() => _PickBoxState();
}

class _PickBoxState extends State<PickBox> {
  bool _added = false; Timer? _timer;
  @override void dispose() { _timer?.cancel(); super.dispose(); }

  void _tick() {
    if (_added || widget.onPick == null || widget.onPick!() != null) return;
    setState(() => _added = true);
    _timer = Timer(const Duration(milliseconds: 900), () { if (mounted) setState(() => _added = false); });
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPick != null && !_added;
    return Material(color: _added ? InaivoColors.sunk : Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: const BorderSide(color: InaivoColors.line)),
      child: MergeSemantics(child: Semantics(label: 'Add ${widget.name}', child: InkWell(borderRadius: BorderRadius.circular(8), onTap: enabled ? _tick : null,
        child: SizedBox(height: 44, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Checkbox(value: _added, activeColor: InaivoColors.forest, onChanged: enabled ? (_) => _tick() : null),
          Flexible(child: Text(_added ? 'Added' : widget.label, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: widget.onPick == null ? InaivoColors.inkMuted : InaivoColors.forest))),
        ]))))));
  }
}

/// All products in one sideways-scrolling row. Ticking a card adds it to the list below, or raises the quantity of the line it already has.
/// "Retail price" is the approved retailer price per case (what a line charges), not the piece MRP or a purchase price.
class ProductCarousel extends ConsumerStatefulWidget {
  final AutoDisposeFutureProvider<List<Json>> source;
  final SelectProduct onSelect;
  final bool Function(String productId) isSelected;
  /// Edit order: Select adds once and the card reads Selected (no repeat adding). The invoice editor keeps its tick-to-add box.
  final bool selectOnce;
  const ProductCarousel({super.key, required this.source, required this.onSelect, required this.isSelected, this.selectOnce = false, this.showPrice = true, this.showStock = true});
  /// Off where money plays no part (loading a vehicle).
  final bool showPrice;
  /// Off where a product can be picked even with nothing in the godown (stock corrections, vehicle shortages).
  final bool showStock;
  @override ConsumerState<ProductCarousel> createState() => _ProductCarouselState();
}

class _ProductCarouselState extends ConsumerState<ProductCarousel> {
  String _q = ''; String? _refused; ProductFilters _filters = ProductFilters.none;
  final _scroll = ScrollController();
  @override void dispose() { _scroll.dispose(); super.dispose(); }

  String? _pick(Json h) {
    final why = widget.onSelect(h);
    setState(() => _refused = why);
    return why;
  }

  void _move(int dir) {
    if (!_scroll.hasClients) return;
    final to = (_scroll.offset + dir * _scroll.position.viewportDimension * .8).clamp(0.0, _scroll.position.maxScrollExtent);
    _scroll.animateTo(to, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  bool _matches(Json h) => _q.isEmpty || [h['name'], h['productCode'], h['brand']].any((v) => '${v ?? ''}'.toLowerCase().contains(_q));

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(widget.source), all = async.valueOrNull;
    final shown = filterProducts(all ?? const <Json>[], _filters).where(_matches).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SearchField(hint: 'Search products by name, code or brand', onChanged: (t) {
        setState(() => _q = t.trim().toLowerCase());
        if (_scroll.hasClients) _scroll.jumpTo(0);
      }),
      const SizedBox(height: 8),
      QuickFilters(products: all ?? const <Json>[], value: _filters, onChanged: (f) {
        setState(() => _filters = f);
        if (_scroll.hasClients) _scroll.jumpTo(0);
      }),
      if (all == null && async.hasError) ErrorPanel(async.error!, onRetry: () => ref.invalidate(widget.source))
      else if (all == null) const Padding(key: Key('products-loading'), padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
      else if (all.isEmpty) const Padding(key: Key('products-none'), padding: EdgeInsets.symmetric(vertical: 14), child: Text('No approved products are ready to bill. A product needs approval and a case size.', style: TextStyle(color: InaivoColors.inkMuted)))
      else ...[
        Row(children: [
          Expanded(child: Text(_q.isEmpty && !_filters.active ? '${shown.length} ${shown.length == 1 ? 'product' : 'products'} · swipe sideways' : '${shown.length} of ${all.length} products', key: const Key('product-count'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
          IconButton(tooltip: 'Scroll products left', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
          IconButton(tooltip: 'Scroll products right', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right)),
        ]),
        if (_refused != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Semantics(liveRegion: true, child: Text(_refused!, key: const Key('select-message'),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: InaivoColors.brick)))),
        if (shown.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Text('No product matches.', style: TextStyle(color: InaivoColors.inkMuted)))
        else LayoutBuilder(builder: (context, box) {
          final width = math.min(236.0, box.maxWidth * .74);
          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
            child: SingleChildScrollView(key: const Key('product-row'), controller: _scroll, scrollDirection: Axis.horizontal, padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final h in shown) Padding(padding: const EdgeInsets.only(right: 12), child: SizedBox(width: width, child: _card(context, h)))])));
        }),
      ],
    ]);
  }

  Widget _card(BuildContext context, Json h) {
    final id = '${h['productId']}', per = n(h['piecesPerCase']), pieces = h['sellablePieces'] == null ? null : n(h['sellablePieces']), none = widget.showStock && pieces == 0;
    final picked = widget.isSelected(id), unpriced = h['needsPrice'] == true;
    final available = pieces == null ? 'Not reported' : none ? 'None in the godown' : describeQty(pieces, per);
    final scale = MediaQuery.textScalerOf(context);
    Widget fact(String label, String value, {double size = 13.5, Color? color, int lines = 1}) => Padding(padding: const EdgeInsets.only(top: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)),
      ConstrainedBox(constraints: BoxConstraints(minHeight: scale.scale(size) * 1.35 * lines), child: Text(value, maxLines: lines, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: size, height: 1.3, fontWeight: FontWeight.w700, color: color ?? InaivoColors.ink))),
    ]));
    return Container(key: ValueKey('product-card-$id'), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: picked ? InaivoColors.forest : InaivoColors.line, width: picked ? 2 : 1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          StoredImage(fileId: h['imageFileId'] as String?, name: s(h['name']), size: 44), const SizedBox(width: 10),
          Expanded(child: ConstrainedBox(constraints: BoxConstraints(minHeight: scale.scale(14) * 2.7), child: Text(s(h['name']), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, height: 1.3)))),
        ]),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: fact('Brand', s(h['brand'], 'No brand'))), const SizedBox(width: 8), Expanded(child: fact('Per case', per < 1 ? 'No case size' : piecesText(per))),
        ]),
        if (widget.showStock) fact('Available', available, color: none ? InaivoColors.brick : null, lines: 2),
        if (widget.showPrice) fact('Retail price', h['ratePerCase'] != null ? '${rs(h['ratePerCase'])} / case' : 'Not set', size: 16, color: InaivoColors.forest),
        const SizedBox(height: 10),
        if (widget.selectOnce) SelectButton(key: ValueKey('select-$id'), selected: picked, onSelect: () => _pick(h), unavailable: none ? 'Out of stock' : unpriced ? 'No price yet' : null)
        else PickBox(key: ValueKey('select-$id'), name: s(h['name']), label: none ? 'Out of stock' : unpriced ? 'No price yet' : picked ? 'Add more' : 'Add', onPick: none || unpriced ? null : () => _pick(h)),
      ]));
  }
}
