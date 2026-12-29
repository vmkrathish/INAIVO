import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'catalogue_api.dart';
import 'price_dialogs.dart';

/// Piece MRP, case MRP and retailer price per case for every product, with the price history and the propose-a-price action.
/// The list width from which prices sit in aligned columns under a header (the web table); below it each product is a card.
const double kPriceTableMinWidth = 760;

class _PriceHead extends StatelessWidget {
  const _PriceHead();
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (c, k) {
    if (k.maxWidth < kPriceTableMinWidth) return const SizedBox.shrink();
    Widget h(String t, int flex) => Expanded(flex: flex, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: InaivoColors.inkMuted))));
    return Container(color: InaivoColors.sunk, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: Row(children: [h('Product', 5), h('Pieces / case', 2), h('Piece MRP', 2), h('Case MRP', 2), h('Retailer price / case', 2), h('Price status', 3), const SizedBox(width: 232)]));
  });
}

class PricingScreen extends ConsumerStatefulWidget {
  const PricingScreen({super.key});
  @override ConsumerState<PricingScreen> createState() => _PricingScreenState();
}

class _PricingScreenState extends ConsumerState<PricingScreen> {
  String _search = '', _brand = '', _category = '';

  Widget _chips(String label, List<String> options, String value, ValueChanged<String> pick) => Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 8), child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
    SizedBox(width: 66, child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: InaivoColors.inkMuted))),
    for (final o in ['', ...options]) ChoiceChip(key: Key('price-$label-$o'), label: Text(o.isEmpty ? 'All' : o, style: TextStyle(fontSize: 12.5, color: value == o ? Colors.white : InaivoColors.ink)), selected: value == o, showCheckmark: false,
      selectedColor: InaivoColors.forest, backgroundColor: Colors.white, visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap, onSelected: (_) => setState(() => pick(o))),
  ]));
  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    if (!me.can('product:write')) return const PageScaffold(title: 'Pricing', child: EmptyState(title: 'Not available', body: 'Only administrators and office staff can manage prices.', icon: Icons.lock_outline));
    final q = ref.watch(productsProvider(('ALL', '', '')));
    return PageScaffold(
      title: 'Pricing', subtitle: "Piece MRP, case MRP and the retailer's price per case. Every price change is kept as a dated version and goes through approval.",
      child: SectionCard(padding: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.all(14), child: SizedBox(width: 320, child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search products', isDense: true), onChanged: (v) => setState(() => _search = v.trim().toLowerCase())))),
        if (q.valueOrNull != null) ...[
          for (final (label, field, value, pick) in [('Brand', 'brand', _brand, (String v) => _brand = v), ('Category', 'category', _category, (String v) => _category = v)])
            if (q.value!.any((p) => '${p[field] ?? ''}'.isNotEmpty)) _chips(label, ({for (final p in q.value!) '${p[field] ?? ''}'}..remove('')).toList()..sort(), value, pick),
        ],
        const Divider(height: 1),
        AsyncView<List<Map<String, dynamic>>>(value: q, onRetry: () => ref.invalidate(productsProvider), builder: (all) {
          final rows = all.where((p) => (_search.isEmpty || '${p['name']} ${p['productCode']}'.toLowerCase().contains(_search)) && (_brand.isEmpty || p['brand'] == _brand) && (_category.isEmpty || p['category'] == _category)).toList();
          if (rows.isEmpty) return const EmptyState(title: 'No products to price', body: 'Add a product, or change the search and filters.', icon: Icons.currency_rupee);
          return Column(children: [const _PriceHead(), for (final p in rows) _PriceRow(p: p, last: p == rows.last)]);
        }),
      ])),
    );
  }
}

class _PriceRow extends ConsumerWidget {
  final Map<String, dynamic> p; final bool last;
  const _PriceRow({required this.p, required this.last});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget kv(String k, String v, {bool strong = false, bool label = true}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (label) Text(k, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5)), Text(v, style: TextStyle(fontWeight: strong ? FontWeight.w700 : FontWeight.w500, fontSize: 14))]);
    List<Widget> priceCells(bool label) => [kv('Pieces / case', '${p['piecesPerCase'] ?? '—'}', label: label), kv('Piece MRP', p['pieceMrp'] == null ? '—' : money(p['pieceMrp']), label: label),
      kv('Case MRP', p['caseMrp'] == null ? '—' : money(p['caseMrp']), label: label),
      p['retailerCasePrice'] == null ? const StatusChip(pendingRetailerPrice, tone: Tone.wait) : kv('Retailer price / case', money(p['retailerCasePrice']), strong: true, label: label)];
    final state = p['pendingPrice'] != null ? const StatusChip('Change pending', tone: Tone.wait) : p['retailerCasePrice'] != null ? Text('In effect ${dateText(p['priceEffectiveFrom'])}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)) : const StatusChip('No approved price');
    final actions = Wrap(spacing: 8, runSpacing: 8, children: [
      OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)), onPressed: () => showPriceHistory(context, p), child: const Text('History')),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 40)), onPressed: p['pendingPrice'] != null ? null : () => showPriceDialog(context, ref, p), child: const Text('Propose price')),
    ]);
    final title = InkWell(onTap: () => context.go('/products/${p['id']}'), child: Row(children: [
      StoredImage(fileId: p['imageFileId'] as String?, name: '${p['name']}'), const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15), overflow: TextOverflow.ellipsis),
        Row(children: [Flexible(child: Text('${p['productCode']}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5), overflow: TextOverflow.ellipsis)), const SizedBox(width: 8), StatusChip.status('${p['status']}')])]))]));
    return Container(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: InaivoColors.line))),
      child: LayoutBuilder(builder: (context, c) {
        if (c.maxWidth >= kPriceTableMinWidth) {
          return Row(children: [Expanded(flex: 5, child: title), for (final w in priceCells(false)) Expanded(flex: 2, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: w)), Expanded(flex: 3, child: state), SizedBox(width: 232, child: actions)]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, const SizedBox(height: 10), Wrap(spacing: 22, runSpacing: 8, children: priceCells(true)), const SizedBox(height: 8), state, const SizedBox(height: 10), actions]);
      }));
  }
}
