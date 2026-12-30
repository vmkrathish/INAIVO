import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../data/auth_repository.dart';
import '../shell/notifications.dart';
import '../../design/tokens.g.dart';
import '../../widgets/hero.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../common/common.dart' show plural;
import '../catalogue/price_dialogs.dart';
import '../shell/app_shell.dart' show approvalsProvider;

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
      reason = await askReason(context, title: 'Reject $label?', optional: kind == 'change');
      if (reason == null) return;
    } else {
      final detail = kind == 'price' ? 'The new price becomes the active price from now on; the old price stays in the history.' : kind == 'change' ? 'Only the requested fields are applied to the product.' : 'The product becomes available.';
      if (!await confirmDialog(context, title: 'Approve this?', body: '$label. $detail', confirm: 'Approve')) return;
    }
    setState(() => _busyId = id);
    try {
      final api = ref.read(apiProvider);
      Future<void> send({bool ack = false}) => api.post('/${_paths[kind]}/$id/${approve ? 'approve' : 'reject'}', approve ? (ack ? {'acknowledgeConflict': true} : null) : {'reason': reason});
      try { await send(); } catch (e) {
        // the product changed after the request was made: approving over it needs a second, explicit yes
        if (approve && kind == 'change' && ApiFailure.from(e).code == 'STALE_REQUEST') {
          if (!mounted || !await confirmDialog(context, title: 'Product changed since this request', body: '$label was edited after this request was made, so the approved values are no longer the ones the requester saw. Approving applies the requested fields on top of the current product. Reject it instead if the request is out of date.', confirm: 'Approve anyway', danger: true)) { if (mounted) setState(() => _busyId = null); return; }
          await send(ack: true);
        } else { rethrow; }
      }
      refreshCatalogue(ref); ref.invalidate(approvalsProvider); ref.invalidate(notificationsProvider);
      if (mounted) notify(context, approve ? 'Approved: $label' : 'Rejected: $label');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    if (mounted) setState(() => _busyId = null);
  }

  /// Field by field: what is approved now against what was asked for. A field the product has moved on from since the request is flagged.
  Widget _comparison(Map<String, dynamic> c) {
    final rows = ((c['changes'] as List?) ?? const []).cast<Map<String, dynamic>>();
    return Padding(padding: const EdgeInsets.only(top: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, key: const ValueKey('field-comparison'), children: [
      if (c['conflict'] == true) const Text('This product was changed after the request was made. Check the current values before approving.', style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600, fontSize: 12.5)),
      for (final r in rows) Padding(padding: const EdgeInsets.only(top: 3), child: Text.rich(TextSpan(style: const TextStyle(fontSize: 13), children: [
        TextSpan(text: '${r['label']}: ', style: const TextStyle(fontWeight: FontWeight.w600)),
        TextSpan(text: '${r['current'] ?? '—'}', style: const TextStyle(color: InaivoColors.inkMuted)),
        const WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.arrow_forward, size: 15, color: InaivoColors.inkMuted))),   // an icon, not the glyph: Anek Latin has no arrow, so a text arrow would depend on the device's fallback font
        TextSpan(text: '${r['requested'] ?? 'cleared'}', style: const TextStyle(fontWeight: FontWeight.w700)),
        if (r['conflict'] == true) const TextSpan(text: '  (changed since the request)', style: TextStyle(color: InaivoColors.brick)),
      ]))),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    if (!me.can('product:write')) return const PageScaffold(title: 'Approvals', child: EmptyState(title: 'Not available', body: 'Approvals are for administrators and office staff.', icon: Icons.lock_outline));
    final admin = me.can('product:approve'), q = ref.watch(approvalsProvider);
    return PageScaffold(
      title: 'Approvals',
      header: HeroBand(title: 'Approvals', icon: Icons.fact_check_outlined, tone: HeroTone.green,
        subtitle: admin ? 'Review what office staff have proposed. Nothing goes live until you approve it.' : 'What you have proposed and is waiting for an administrator.',
        actions: [FilledButton.icon(style: heroButton(context, HeroTone.green), onPressed: () => ref.invalidate(approvalsProvider), icon: const Icon(Icons.refresh, size: 18), label: const Text('Refresh'))]),
      child: AsyncView<Map<String, dynamic>>(value: q, onRetry: () => ref.invalidate(approvalsProvider), builder: (d) {
        final products = (d['products'] as List).cast<Map<String, dynamic>>(), prices = (d['prices'] as List).cast<Map<String, dynamic>>(), changes = (d['changeRequests'] as List).cast<Map<String, dynamic>>();
        final stock = (d['stockInwards'] as num?)?.toInt() ?? 0;
        if (products.isEmpty && prices.isEmpty && changes.isEmpty && stock == 0) {
          return const CalmEmpty(title: 'Nothing is waiting', body: 'New products, price changes and edits appear here for approval.', icon: Icons.task_alt);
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
          if (products.isNotEmpty) SectionCard(title: 'New products', icon: Icons.inventory_2_outlined, accent: InaivoColors.forest, subtitle: '${products.length} waiting', child: Column(children: [for (final p in products) item(
            title: '${p['name']}', sub: '${p['productCode']} · proposed by ${p['createdByName'] ?? 'unknown'} · ${dateText(p['createdAt'], time: true)}', goto: '/products/${p['id']}',
            action: admin ? actions('product', '${p['id']}', '${p['name']}') : null)])),
          if (prices.isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Price changes', icon: Icons.currency_rupee, accent: InaivoColors.amber, subtitle: '${prices.length} waiting', child: Column(children: [for (final p in prices) item(
            title: '${p['productName']}', goto: '/products/${p['productId']}',
            sub: '${p['productCode']} · proposed by ${p['createdByName'] ?? 'unknown'} · ${dateText(p['createdAt'], time: true)}',
            extra: Padding(padding: const EdgeInsets.only(top: 4), child: Text('Piece MRP ${p['pieceMrp'] == null ? '—' : money(p['pieceMrp'])} · Case MRP ${p['caseMrp'] == null ? '—' : money(p['caseMrp'])} · Retailer price / case ${p['retailerCasePrice'] == null ? pendingRetailerPrice : money(p['retailerCasePrice'])}'
              '${p['currentRetailerCasePrice'] == null ? '' : ' (now ${money(p['currentRetailerCasePrice'])})'}')),
            action: !admin ? null : p['retailerCasePrice'] != null ? actions('price', '${p['id']}', '${p['productName']} price') : Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), foregroundColor: InaivoColors.brick), onPressed: _busyId == '${p['id']}' ? null : () => _decide('price', '${p['id']}', '${p['productName']} price', approve: false), child: const Text('Reject')),
              FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 40)), onPressed: () => showRetailerPriceDialog(context, ref, priceId: '${p['id']}', productId: '${p['productId']}', name: '${p['productName']}', caseMrp: p['caseMrp'] as String?), child: const Text('Set retailer price')),
            ]))]))],
          if (changes.isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Product modifications', icon: Icons.edit_note, accent: InaivoColors.slate, subtitle: '${changes.length} waiting', child: Column(children: [for (final c in changes) item(
            title: '${c['productName'] ?? 'Product'}', goto: c['productId'] == null ? null : '/products/${c['productId']}',
            sub: '${c['productCode'] ?? ''} · ${c['requestType'] ?? 'Product Modification'} · requested by ${c['requestedByName'] ?? 'unknown'} · ${dateText(c['createdAt'], time: true)} · ${c['status'] ?? 'PENDING'}',
            extra: _comparison(c),
            action: admin ? actions('change', '${c['id']}', '${c['productName'] ?? 'change'}') : null)]))],
          if (stock > 0) ...[const SizedBox(height: 16), SectionCard(title: 'Stock inwards', icon: Icons.local_shipping_outlined, accent: InaivoColors.slate, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${plural(stock, 'stock inward')} waiting. Review and approve ${stock == 1 ? 'it' : 'them'} on the Stock Inward page.', style: const TextStyle(color: InaivoColors.inkMuted)),
            const SizedBox(height: 10), OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/inventory/inwards'), child: const Text('Open Stock Inward')),
          ]))],
        ]);
      }),
    );
  }
}
