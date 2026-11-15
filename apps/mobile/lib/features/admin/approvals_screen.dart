import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../catalogue/price_dialogs.dart';
import '../shell/app_shell.dart' show approvalsProvider;

const _fieldLabel = {'name': 'Name', 'description': 'Description', 'barcode': 'Barcode', 'category_id': 'Category', 'brand_id': 'Brand', 'manufacturer_id': 'Manufacturer', 'image_file_id': 'Product image'};
const _paths = {'product': 'products', 'price': 'prices', 'change': 'change-requests'};

/// Everything waiting for an administrator: new products, price changes and edits to approved products. GET /approvals, then approve / reject.
class ApprovalsScreen extends ConsumerStatefulWidget {
  const ApprovalsScreen({super.key});
  @override ConsumerState<ApprovalsScreen> createState() => _ApprovalsScreenState();
}

class _ApprovalsScreenState extends ConsumerState<ApprovalsScreen> {
  String? _busyId;

  Future<void> _decide(String kind, String id, String label, {required bool approve}) async {
    String? reason;
    if (!approve) {
      reason = await askReason(context, title: 'Reject $label?');
      if (reason == null) return;
    }
    setState(() => _busyId = id);
    try {
      final api = ref.read(apiProvider);
      await api.post('/${_paths[kind]}/$id/${approve ? 'approve' : 'reject'}', approve ? null : {'reason': reason});
      refreshCatalogue(ref); ref.invalidate(approvalsProvider);
      if (mounted) notify(context, approve ? 'Approved: $label' : 'Rejected: $label');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    if (mounted) setState(() => _busyId = null);
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    if (!me.can('product:write')) return const PageScaffold(title: 'Approvals', child: EmptyState(title: 'Not available', body: 'Approvals are for administrators and office staff.', icon: Icons.lock_outline));
    final admin = me.can('product:approve'), q = ref.watch(approvalsProvider);
    return PageScaffold(
      title: 'Approvals', subtitle: admin ? 'Review what office staff have proposed. Nothing goes live until you approve it.' : 'What you have proposed and is waiting for an administrator.',
      actions: [OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => ref.invalidate(approvalsProvider), icon: const Icon(Icons.refresh), label: const Text('Refresh'))],
      child: AsyncView<Map<String, dynamic>>(value: q, onRetry: () => ref.invalidate(approvalsProvider), builder: (d) {
        final products = (d['products'] as List).cast<Map<String, dynamic>>(), prices = (d['prices'] as List).cast<Map<String, dynamic>>(), changes = (d['changeRequests'] as List).cast<Map<String, dynamic>>();
        final stock = (d['stockInwards'] as num?)?.toInt() ?? 0;
        if (products.isEmpty && prices.isEmpty && changes.isEmpty && stock == 0) {
          return const SectionCard(child: EmptyState(title: 'Nothing is waiting', body: 'New products, price changes and edits appear here for approval.', icon: Icons.check_circle_outline));
        }
        Widget actions(String kind, String id, String label) => Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), foregroundColor: InaivoColors.brick), onPressed: _busyId == id ? null : () => _decide(kind, id, label, approve: false), child: const Text('Reject')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 40)), onPressed: _busyId == id ? null : () => _decide(kind, id, label, approve: true), child: Text(_busyId == id ? 'Working…' : 'Approve')),
        ]);
        Widget item({required String title, required String sub, required Widget? action, String? goto, Widget? extra}) => Container(
          padding: const EdgeInsets.symmetric(vertical: 12), decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: InaivoColors.line))),
          child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 10, spacing: 12, children: [
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: InkWell(onTap: goto == null ? null : () => context.go(goto), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)), Text(sub, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), if (extra != null) extra]))),
            if (action != null) action,
          ]));
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (products.isNotEmpty) SectionCard(title: 'New products', subtitle: '${products.length} waiting', child: Column(children: [for (final p in products) item(
            title: '${p['name']}', sub: '${p['productCode']} · proposed by ${p['createdByName'] ?? 'unknown'} · ${dateText(p['createdAt'], time: true)}', goto: '/products/${p['id']}',
            action: admin ? actions('product', '${p['id']}', '${p['name']}') : null)])),
          if (prices.isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Price changes', subtitle: '${prices.length} waiting', child: Column(children: [for (final p in prices) item(
            title: '${p['productName']}', goto: '/products/${p['productId']}',
            sub: '${p['productCode']} · proposed by ${p['createdByName'] ?? 'unknown'} · ${dateText(p['createdAt'], time: true)}',
            extra: Padding(padding: const EdgeInsets.only(top: 4), child: Text('Piece MRP ${p['pieceMrp'] == null ? '—' : money(p['pieceMrp'])} · Case MRP ${p['caseMrp'] == null ? '—' : money(p['caseMrp'])} · Retailer price / case ${p['retailerCasePrice'] == null ? pendingRetailerPrice : money(p['retailerCasePrice'])}'
              '${p['currentRetailerCasePrice'] == null ? '' : ' (now ${money(p['currentRetailerCasePrice'])})'}'
              '${p['distributorCasePrice'] == null ? '' : ' · Distributor price / case ${money(p['distributorCasePrice'])}'}')),
            action: !admin ? null : p['retailerCasePrice'] != null ? actions('price', '${p['id']}', '${p['productName']} price') : Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), foregroundColor: InaivoColors.brick), onPressed: _busyId == '${p['id']}' ? null : () => _decide('price', '${p['id']}', '${p['productName']} price', approve: false), child: const Text('Reject')),
              FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 40)), onPressed: () => showRetailerPriceDialog(context, ref, priceId: '${p['id']}', productId: '${p['productId']}', name: '${p['productName']}', caseMrp: p['caseMrp'] as String?), child: const Text('Set retailer price')),
            ]))]))],
          if (changes.isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Edits to approved products', subtitle: '${changes.length} waiting', child: Column(children: [for (final c in changes) item(
            title: '${c['productName'] ?? 'Product'}', goto: c['productId'] == null ? null : '/products/${c['productId']}',
            sub: '${c['productCode'] ?? ''} · requested by ${c['requestedByName'] ?? 'unknown'} · ${dateText(c['createdAt'], time: true)}',
            extra: Padding(padding: const EdgeInsets.only(top: 4), child: Text([for (final e in (c['proposedData'] as Map).entries) '${_fieldLabel[e.key] ?? e.key}: ${'${e.key}'.endsWith('_id') ? 'changed' : (e.value ?? '—')}'].join('  ·  '))),
            action: admin ? actions('change', '${c['id']}', '${c['productName'] ?? 'change'}') : null)]))],
          if (stock > 0) ...[const SizedBox(height: 16), SectionCard(title: 'Stock inwards', child: Text('$stock stock inward${stock == 1 ? '' : 's'} waiting. Stock inward is not available in the app yet.', style: const TextStyle(color: InaivoColors.inkMuted)))],
        ]);
      }),
    );
  }
}
