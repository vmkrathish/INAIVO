import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'catalogue_api.dart' show StoredImage;
import 'product_filters.dart';

final _masterProvider = FutureProvider.autoDispose.family<List<Json>, String>((ref, q) => ref.watch(apiProvider).list('/products', query: {'search': q}));

/// Salesman: the product master, read only. Name, category, brand, manufacturer and the APPROVED retailer selling price per case. No MRP, no purchase cost, no tax and no edit controls: the server does not send them.
class ProductMasterScreen extends ConsumerStatefulWidget {
  const ProductMasterScreen({super.key});
  @override ConsumerState<ProductMasterScreen> createState() => _ProductMasterState();
}
class _ProductMasterState extends ConsumerState<ProductMasterScreen> {
  String _q = '';
  ProductFilters _filters = ProductFilters.none;
  @override
  Widget build(BuildContext context) => PageScaffold(title: 'Products', subtitle: "The agency's approved product master. This list is read only.", child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    SearchField(hint: 'Search name, code, category or brand', onChanged: (v) => setState(() => _q = v)), const SizedBox(height: 14),
    if (ref.watch(_masterProvider(_q)).valueOrNull != null) Padding(padding: const EdgeInsets.only(bottom: 14), child: ProductFilterBar(products: ref.watch(_masterProvider(_q)).value!, value: _filters, onChanged: (f) => setState(() => _filters = f))),
    AsyncView<List<Json>>(value: ref.watch(_masterProvider(_q)), onRetry: () => ref.invalidate(_masterProvider), builder: (all) { final list = filterProducts(all, _filters); return list.isEmpty
      ? EmptyState(title: _q.isEmpty && !_filters.active ? 'No products yet' : 'No products match', body: _q.isEmpty && !_filters.active ? 'Approved products appear here.' : 'Try a different search or filter.', icon: Icons.inventory_2_outlined)
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('${list.length} ${list.length == 1 ? 'product' : 'products'}', style: const TextStyle(fontWeight: FontWeight.w600))),
          for (final p in list) Padding(padding: const EdgeInsets.only(bottom: 10), child: RecordCard(leading: StoredImage(fileId: p['imageFileId'] as String?, name: s(p['name'])), title: s(p['name']), subtitle: s(p['productCode']), lines: ['Category: ${s(p['category'])}', 'Brand: ${s(p['brand'])}', 'Retailer price / case: ${p['retailerCasePrice'] == null ? 'Price not yet approved' : money(p['retailerCasePrice'])}', 'Manufacturer: ${s(p['manufacturer'])}'])),
        ]); }),
  ]));
}
