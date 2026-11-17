import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'catalogue_api.dart';
import 'price_dialogs.dart';

/// Piece MRP, case MRP and retailer price per case for every product, with the price history and the propose-a-price action.
class PricingScreen extends ConsumerStatefulWidget {
  const PricingScreen({super.key});
  @override ConsumerState<PricingScreen> createState() => _PricingScreenState();
}

class _PricingScreenState extends ConsumerState<PricingScreen> {
  String _search = '';
  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    if (!me.can('product:write')) return const PageScaffold(title: 'Pricing', child: EmptyState(title: 'Not available', body: 'Only administrators and office staff can manage prices.', icon: Icons.lock_outline));
    final q = ref.watch(productsProvider(('ALL', '', '')));
    return PageScaffold(
      title: 'Pricing', subtitle: "Piece MRP, case MRP and the retailer's price per case. Every price change is kept as a dated version and goes through approval.",
      child: SectionCard(padding: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.all(14), child: SizedBox(width: 320, child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search products', isDense: true), onChanged: (v) => setState(() => _search = v.trim().toLowerCase())))),
        const Divider(height: 1),
        AsyncView<List<Map<String, dynamic>>>(value: q, onRetry: () => ref.invalidate(productsProvider), builder: (all) {
          final rows = all.where((p) => _search.isEmpty || '${p['name']} ${p['productCode']}'.toLowerCase().contains(_search)).toList();
          if (rows.isEmpty) return const EmptyState(title: 'No products to price', body: 'Add a product first.', icon: Icons.currency_rupee);
          return Column(children: [for (final p in rows) _PriceRow(p: p, last: p == rows.last)]);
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
    Widget kv(String k, String v, {bool strong = false}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(k, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5)), Text(v, style: TextStyle(fontWeight: strong ? FontWeight.w700 : FontWeight.w500, fontSize: 14))]);
    final prices = [kv('Pieces / case', '${p['piecesPerCase'] ?? '—'}'), kv('Piece MRP', p['pieceMrp'] == null ? '—' : money(p['pieceMrp'])),
      kv('Case MRP', p['caseMrp'] == null ? '—' : money(p['caseMrp'])),
      p['retailerCasePrice'] == null ? const StatusChip(pendingRetailerPrice, tone: Tone.wait) : kv('Retailer price / case', money(p['retailerCasePrice']), strong: true),
      if (p.containsKey('distributorCasePrice')) kv('Distributor cost / case', p['distributorCasePrice'] == null ? '—' : money(p['distributorCasePrice']))];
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
        if (c.maxWidth >= 900) {
          return Row(children: [Expanded(flex: 4, child: title), for (final w in prices) Expanded(flex: 2, child: w), Expanded(flex: 2, child: state), actions]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, const SizedBox(height: 10), Wrap(spacing: 22, runSpacing: 8, children: prices), const SizedBox(height: 8), state, const SizedBox(height: 10), actions]);
      }));
  }
}
