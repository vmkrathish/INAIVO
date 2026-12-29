import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'catalogue_api.dart' show StoredImage;
import 'product_filters.dart';

final _masterProvider = FutureProvider.autoDispose<List<Json>>((ref) => ref.watch(apiProvider).list('/products'));

String _price(Json p) => p['retailerCasePrice'] == null ? 'Price not approved' : money(p['retailerCasePrice']);
String _pieces(Json p) => p['piecesPerCase'] == null ? 'Pieces not set' : '${p['piecesPerCase']} pieces / case';
bool _has(Object? v) => v != null && '$v'.trim().isNotEmpty;

/// Salesman: the product list, read only. Pieces per case and the APPROVED retailer price per case. No MRP, no tax, no purchase cost: the server does not send them.
class ProductMasterScreen extends ConsumerStatefulWidget {
  const ProductMasterScreen({super.key});
  @override ConsumerState<ProductMasterScreen> createState() => _ProductMasterState();
}
class _ProductMasterState extends ConsumerState<ProductMasterScreen> {
  final _search = TextEditingController();
  ProductFilters _filters = ProductFilters.none;
  @override void dispose() { _search.dispose(); super.dispose(); }

  List<Json> _matching(List<Json> all) {
    final q = _search.text.trim().toLowerCase();
    return filterProducts(all, _filters).where((p) => q.isEmpty || '${p['name']} ${p['productCode']} ${p['category']} ${p['brand']} ${p['barcode'] ?? ''}'.toLowerCase().contains(q)).toList();
  }

  Widget _header(int? total) => Container(padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2F6B25), Color(0xFF174012)]), borderRadius: BorderRadius.circular(22)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Products', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
      Text(total == null ? 'Loading…' : '$total products. Tap one to see its details.', style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12.5)),
      const SizedBox(height: 12),
      TextField(key: const Key('product-search'), controller: _search, onChanged: (_) => setState(() {}), textInputAction: TextInputAction.search,
        decoration: InputDecoration(hintText: 'Search product, brand or code', filled: true, fillColor: Colors.white, contentPadding: const EdgeInsets.symmetric(vertical: 14),
          prefixIcon: const Icon(Icons.search, color: InaivoColors.forest),
          suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: 'Clear search', icon: const Icon(Icons.close), onPressed: () => setState(_search.clear)),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: const BorderSide(color: Color(0xFFB5E06A), width: 2)))),
    ]));

  Widget _chips(String what, List<(String, String)> options, String current, ValueChanged<String> set) => SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal, children: [
    for (final (id, label) in [('', 'All $what'), ...options]) Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(
      key: ValueKey('$what-${id.isEmpty ? 'all' : label}'), label: Text(label), selected: current == id, showCheckmark: false, shape: const StadiumBorder(),
      selectedColor: InaivoColors.forest, backgroundColor: Colors.white, side: BorderSide(color: current == id ? InaivoColors.forest : InaivoColors.line),
      labelStyle: TextStyle(color: current == id ? Colors.white : InaivoColors.ink, fontWeight: FontWeight.w600, fontSize: 13), onSelected: (_) => set(id))),
  ]));

  Widget _card(Json p) => Padding(padding: const EdgeInsets.only(bottom: 10), child: Container(
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 12, offset: Offset(0, 4))]),
    child: Material(type: MaterialType.transparency, child: InkWell(key: ValueKey('product-${p['id']}'), borderRadius: BorderRadius.circular(18), onTap: () => _details(p),
      child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
        StoredImage(fileId: p['imageFileId'] as String?, name: s(p['name']), size: 76, fit: BoxFit.contain),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(p['name']), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text([p['brand'], p['category']].where(_has).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(8)),
              child: Text(_pieces(p), style: const TextStyle(color: InaivoColors.forest, fontSize: 12, fontWeight: FontWeight.w700))),
            Text(_price(p), style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w900, fontSize: p['retailerCasePrice'] == null ? 12.5 : 17)),
          ]),
        ])),
        const Icon(Icons.chevron_right, color: InaivoColors.inkMuted),
      ]))))));

  void _details(Json p) {
    FocusManager.instance.primaryFocus?.unfocus();
    Widget stat(String label, String value) => Expanded(child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)), const SizedBox(height: 4),
        Text(value, style: const TextStyle(color: InaivoColors.forest, fontSize: 19, fontWeight: FontWeight.w900)),
      ])));
    showModalBottomSheet<void>(context: context, useRootNavigator: true, isScrollControlled: true, showDragHandle: true, backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 640), builder: (_) => SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Center(child: StoredImage(fileId: p['imageFileId'] as String?, name: s(p['name']), size: 180, fit: BoxFit.contain)),
          const SizedBox(height: 12),
          Text(s(p['name']), textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            stat('Price per case', _price(p)), const SizedBox(width: 10), stat('Pieces per case', '${p['piecesPerCase'] ?? '—'}')])),
          const SizedBox(height: 8),
          for (final (label, key) in const [('Brand', 'brand'), ('Category', 'category'), ('Manufacturer', 'manufacturer'), ('Product code', 'productCode'), ('Barcode', 'barcode'), ('Description', 'description')])
            if (_has(p[key])) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 118, child: Text(label, style: const TextStyle(color: InaivoColors.inkMuted))),
              Expanded(child: Text('${p[key]}', style: const TextStyle(fontWeight: FontWeight.w700))),
            ])),
        ]))));
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(_masterProvider);
    return RefreshIndicator(onRefresh: () => ref.refresh(_masterProvider.future), child: SingleChildScrollView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
      child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _header(data.valueOrNull?.length),
        const SizedBox(height: 12),
        AsyncView<List<Json>>(value: data, onRetry: () => ref.invalidate(_masterProvider), builder: (all) {
          final list = _matching(all), cats = filterOptions(all, category: true, f: _filters), brands = filterOptions(all, category: false, f: _filters);
          final narrowed = _filters.active || _search.text.trim().isNotEmpty;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (cats.isNotEmpty) _chips('categories', cats, _filters.categoryId, (v) => setState(() => _filters = _filters.copy(categoryId: v))),
            if (brands.isNotEmpty) ...[const SizedBox(height: 6), _chips('brands', brands, _filters.brandId, (v) => setState(() => _filters = _filters.copy(brandId: v)))],
            const SizedBox(height: 8),
            Row(children: [
              Text('${list.length} ${list.length == 1 ? 'product' : 'products'}', style: const TextStyle(fontWeight: FontWeight.w700)),
              const Spacer(),
              if (narrowed) TextButton(onPressed: () => setState(() { _filters = ProductFilters.none; _search.clear(); }), child: const Text('Clear filters')),
            ]),
            const SizedBox(height: 6),
            if (list.isEmpty) EmptyState(title: all.isEmpty ? 'No products yet' : 'No products match', body: all.isEmpty ? 'Approved products appear here.' : 'Try a different search or filter.', icon: Icons.inventory_2_outlined)
            else for (final p in list) _card(p),
          ]);
        }),
      ])))));
  }
}
