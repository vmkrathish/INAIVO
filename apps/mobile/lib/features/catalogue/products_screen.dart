import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'catalogue_api.dart';

/// The catalogue. Shows piece MRP, case MRP and the retailer's price per case only: no price per piece, no half- or quarter-case prices.
class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});
  @override ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  String _status = 'ALL', _search = '', _category = '';
  Timer? _debounce;
  final _box = TextEditingController();
  @override void dispose() { _debounce?.cancel(); _box.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final staff = ref.watch(authUserProvider)?.can('product:write') ?? false;
    final status = staff ? _status : 'APPROVED';
    final q = ref.watch(productsProvider((staff ? status : '', _search, _category)));
    final cats = staff ? ref.watch(mastersProvider('categories')).valueOrNull ?? const [] : const <Map<String, dynamic>>[];
    final filtered = _search.isNotEmpty || _category.isNotEmpty || (staff && _status != 'ALL');
    return PageScaffold(
      title: 'Products', subtitle: "The catalogue with piece MRP, case MRP and the retailer's price per case. Staff also see the distributor price.",
      actions: [if (staff) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/products/new'), icon: const Icon(Icons.add), label: const Text('Add product'))],
      child: SectionCard(padding: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.all(14), child: Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(width: 320, child: TextField(controller: _box, decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: 'Search name, code or barcode', isDense: true,
            suffixIcon: _box.text.isEmpty ? null : IconButton(icon: const Icon(Icons.close), onPressed: () { _box.clear(); setState(() => _search = ''); })),
            onChanged: (v) { _debounce?.cancel(); _debounce = Timer(const Duration(milliseconds: 300), () { if (mounted) setState(() => _search = v.trim()); }); })),
          if (staff) _StatusTabs(value: _status, onChanged: (v) => setState(() => _status = v)),
          if (staff) SizedBox(width: 210, child: DropdownButtonFormField<String>(initialValue: _category, isDense: true, isExpanded: true, decoration: const InputDecoration(isDense: true), items: [
            const DropdownMenuItem(value: '', child: Text('All categories')), for (final c in cats) DropdownMenuItem(value: c['id'] as String, child: Text(c['name'] as String, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _category = v ?? ''))),
        ])),
        const Divider(height: 1),
        AsyncView<List<Map<String, dynamic>>>(value: q, onRetry: () => ref.invalidate(productsProvider), builder: (list) {
          if (list.isEmpty) {
            return EmptyState(title: filtered ? 'No products match' : 'No products yet', body: filtered ? 'Try a different search or filter.' : 'Products appear here once they are added and approved.', icon: Icons.inventory_2_outlined);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.all(14), child: ResponsiveGrid(maxColumns: 3, tabletColumns: 2, phoneColumns: 1, gap: 12, children: [for (final p in list) ProductRow(p: p)])),
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 14), child: Text('${list.length} ${list.length == 1 ? 'product' : 'products'}', style: const TextStyle(color: InaivoColors.inkMuted))),
          ]);
        }),
      ])),
    );
  }
}

/// A status tab strip: a soft track, a white raised selected tab and a small status dot, instead of default chips.
class _StatusTabs extends StatelessWidget {
  final String value; final ValueChanged<String> onChanged;
  const _StatusTabs({required this.value, required this.onChanged});
  static const _tabs = [('ALL', 'All', null), ('APPROVED', 'Approved', Color(0xFF2F8F4E)), ('PENDING', 'Pending', Color(0xFFD49A1A)), ('INACTIVE', 'Inactive', Color(0xFF8A958D)), ('REJECTED', 'Rejected', Color(0xFFB4412B))];
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3), decoration: BoxDecoration(color: InaivoColors.sunk, borderRadius: BorderRadius.circular(11), border: Border.all(color: InaivoColors.line)),
    child: Wrap(spacing: 2, runSpacing: 2, children: [for (final (v, l, dot) in _tabs) Semantics(selected: value == v, button: true, label: l, child: InkWell(
      borderRadius: BorderRadius.circular(8), onTap: () => onChanged(v),
      child: Container(
        constraints: const BoxConstraints(minHeight: 36), padding: const EdgeInsets.symmetric(horizontal: 12), alignment: Alignment.center,
        decoration: BoxDecoration(color: value == v ? Colors.white : Colors.transparent, borderRadius: BorderRadius.circular(8),
          boxShadow: value == v ? const [BoxShadow(color: Color(0x14000000), blurRadius: 3, offset: Offset(0, 1))] : null),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (dot != null) Container(width: 7, height: 7, margin: const EdgeInsets.only(right: 7), decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          Text(l, style: TextStyle(fontSize: 13.5, fontWeight: value == v ? FontWeight.w600 : FontWeight.w500, color: value == v ? InaivoColors.ink : InaivoColors.inkMuted)),
        ]),
      ),
    ))]),
  );
}

/// One product as a card: name and code on top, status at the corner, then the prices in a quiet grid with the retailer price highlighted.
class ProductRow extends StatelessWidget {
  final Map<String, dynamic> p;
  const ProductRow({super.key, required this.p});
  @override
  Widget build(BuildContext context) {
    final status = '${p['status']}';
    final accent = switch (status) { 'PENDING' => const Color(0xFFD49A1A), 'INACTIVE' => const Color(0xFF9AA59D), 'REJECTED' => const Color(0xFFB4412B), _ => const Color(0xFF2F8F4E) };
    final tint = switch (status) { 'PENDING' => const Color(0xFFFFFCF3), 'INACTIVE' => const Color(0xFFFAFAF8), 'REJECTED' => const Color(0xFFFFF8F6), _ => Colors.white };
    Widget kv(String k, String v) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(k, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5)), const SizedBox(height: 1), Text(v, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14))]);
    final retailer = p['retailerCasePrice'] != null
      ? Text(money(p['retailerCasePrice']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: InaivoColors.forest))
      : (status == 'INACTIVE' || status == 'REJECTED' ? const Text('—') : const StatusChip(pendingRetailerPrice, tone: Tone.wait));
    final meta = [p['category'], p['brand']].where((e) => e != null && '$e'.isNotEmpty).join(' · ');
    return Semantics(label: '${p['name']}, ${p['productCode']}', child: Material(
      color: tint, borderRadius: BorderRadius.circular(12), elevation: 0,
      child: InkWell(borderRadius: BorderRadius.circular(12), onTap: () => context.go('/products/${p['id']}'), child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(12), boxShadow: const [BoxShadow(color: Color(0x0A142819), blurRadius: 3, offset: Offset(0, 1))]),
        foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border(top: BorderSide(color: accent, width: 3))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            StoredImage(fileId: p['imageFileId'] as String?, name: '${p['name']}'), const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${p['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15, height: 1.25)),
              const SizedBox(height: 2),
              Text('${p['productCode']}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12, letterSpacing: .2), overflow: TextOverflow.ellipsis),
              if (meta.isNotEmpty) Text(meta, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5), overflow: TextOverflow.ellipsis),
            ])),
            const SizedBox(width: 8), StatusChip.status(status),
          ]),
          const SizedBox(height: 12), const Divider(height: 1), const SizedBox(height: 12),
          Wrap(spacing: 22, runSpacing: 10, children: [
            kv('Pieces / case', '${p['piecesPerCase'] ?? '—'}'), kv('Piece MRP', p['pieceMrp'] == null ? '—' : money(p['pieceMrp'])), kv('Case MRP', p['caseMrp'] == null ? '—' : money(p['caseMrp'])),
            // The server only sends the distributor price to administrators and office staff; the key is absent for everyone else.
            if (p.containsKey('distributorCasePrice')) kv('Distributor price / case', p['distributorCasePrice'] == null ? '—' : money(p['distributorCasePrice'])),
          ]),
          const SizedBox(height: 10),
          Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(8)),
            child: Row(children: [const Expanded(child: Text('Retailer price / case', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12))), const SizedBox(width: 8), Flexible(child: retailer)])),
        ]),
      )),
    ));
  }
}
