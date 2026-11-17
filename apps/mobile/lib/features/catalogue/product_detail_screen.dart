import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'catalogue_api.dart';
import 'price_dialogs.dart';

class ProductDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const ProductDetailScreen({super.key, required this.id});
  @override ConsumerState<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends ConsumerState<ProductDetailScreen> {
  bool _busy = false;

  Future<void> _run(Future<dynamic> Function() call, String ok) async {
    setState(() => _busy = true);
    try { await call(); refreshCatalogue(ref, productId: widget.id); if (mounted) notify(context, ok); } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _image() async {
    final f = await pickImage();
    if (f == null || !mounted) return;
    final problem = imageProblem(f, maxBytes: kProductImageMaxBytes);
    if (problem != null) { notify(context, problem, error: true); return; }
    await _run(() async { final api = ref.read(apiProvider); final id = await uploadFile(api, 'product_image', f); await api.put('/products/${widget.id}/image', {'fileId': id}); }, 'Product image saved.');
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!, staff = me.can('product:write'), admin = me.can('product:approve');
    final q = ref.watch(productProvider(widget.id));
    return PageScaffold(
      title: q.valueOrNull?['name'] as String? ?? 'Product', subtitle: q.valueOrNull?['productCode'] as String?,
      actions: [
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/products'), icon: const Icon(Icons.arrow_back), label: const Text('Products')),
        if (staff && q.hasValue) ..._actions(q.value!, admin),
      ],
      child: AsyncView<Map<String, dynamic>>(
        value: q, onRetry: () => ref.invalidate(productProvider(widget.id)),
        builder: (p) => _Body(p: p, staff: staff, admin: admin, busy: _busy, run: _run),
      ),
    );
  }

  List<Widget> _actions(Map<String, dynamic> p, bool admin) {
    final id = widget.id, status = p['status'] as String;
    ButtonStyle s({bool danger = false}) => OutlinedButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: danger ? InaivoColors.brick : null);
    return [
      OutlinedButton.icon(style: s(), onPressed: _busy ? null : () => context.go('/products/$id/edit'), icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
      OutlinedButton.icon(style: s(), onPressed: _busy ? null : _image, icon: const Icon(Icons.image_outlined), label: Text(p['imageFileId'] != null ? 'Replace image' : 'Add image')),
      OutlinedButton.icon(style: s(), onPressed: _busy ? null : () => showPriceDialog(context, ref, p), icon: const Icon(Icons.currency_rupee), label: const Text('Propose price')),
      if (admin && status == 'PENDING') ...[
        OutlinedButton(style: s(danger: true), onPressed: _busy ? null : () async {
          final r = await askReason(context, title: 'Reject this product?');
          if (r != null) await _run(() => ref.read(apiProvider).post('/products/$id/reject', {'reason': r}), 'Product rejected.');
        }, child: const Text('Reject')),
        FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : () => _run(() => ref.read(apiProvider).post('/products/$id/approve'), 'Product approved.'), icon: const Icon(Icons.check), label: const Text('Approve')),
      ],
      if (admin && status == 'APPROVED')
        OutlinedButton(style: s(danger: true), onPressed: _busy ? null : () async {
          if (await confirmDialog(context, title: 'Deactivate this product?', body: '${p['name']} will disappear from the catalogue for customers and salesmen. You can activate it again later.', confirm: 'Deactivate', danger: true)) {
            await _run(() => ref.read(apiProvider).patch('/products/$id', {'status': 'INACTIVE'}), 'Product deactivated.');
          }
        }, child: const Text('Deactivate')),
      if (admin && status == 'INACTIVE')
        OutlinedButton(style: s(), onPressed: _busy ? null : () => _run(() => ref.read(apiProvider).patch('/products/$id', {'status': 'APPROVED'}), 'Product activated.'), child: const Text('Activate')),
    ];
  }
}

class _Banner extends StatelessWidget {
  final Color bg, fg; final Widget child;
  const _Banner(this.bg, this.fg, this.child);
  @override Widget build(BuildContext context) => Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)), child: DefaultTextStyle.merge(style: TextStyle(color: fg), child: child));
}

class _Body extends ConsumerWidget {
  final Map<String, dynamic> p; final bool staff, admin, busy; final Future<void> Function(Future<dynamic> Function(), String) run;
  const _Body({required this.p, required this.staff, required this.admin, required this.busy, required this.run});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = p['status'] as String, pending = p['pendingPrice'] as Map<String, dynamic>?, changes = (p['pendingChangeRequests'] as num?)?.toInt() ?? 0;
    Widget price(String k, String v, {String? hint, bool accent = false}) => SizedBox(width: 210, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(k, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), const SizedBox(height: 2),
      Text(v, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: accent ? InaivoColors.forest : null)),
      if (hint != null) Text(hint, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5))]));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (status == 'PENDING') const _Banner(InaivoColors.amberTint, InaivoColors.amber, Text('Waiting for approval. Customers and salesmen cannot see this product until an administrator approves it.')),
      if (status == 'REJECTED') _Banner(InaivoColors.brickTint, InaivoColors.brick, Text('Rejected${p['rejectionReason'] != null ? ': ${p['rejectionReason']}' : '.'}${staff ? ' Edit the product and it goes back for approval.' : ''}')),
      if (staff && changes > 0) _Banner(InaivoColors.slateTint, InaivoColors.slate, Text('$changes change${changes > 1 ? 's are' : ' is'} waiting for an administrator\'s approval.')),
      if (staff && pending != null) _Banner(InaivoColors.amberTint, InaivoColors.amber, Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('A price change is waiting for approval: piece MRP ${pending['pieceMrp'] == null ? '—' : money(pending['pieceMrp'])}, case MRP ${pending['caseMrp'] == null ? '—' : money(pending['caseMrp'])}, retailer price per case ${pending['retailerCasePrice'] == null ? 'not entered yet ($pendingRetailerPrice)' : money(pending['retailerCasePrice'])}'
          '${pending['distributorCasePrice'] != null ? ', distributor purchase cost per case ${money(pending['distributorCasePrice'])}' : ''}.'),
        if (admin) ...[
          OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: InaivoColors.brick), onPressed: busy ? null : () async {
            final r = await askReason(context, title: 'Reject this price?');
            if (r != null) await run(() => ref.read(apiProvider).post('/prices/${pending['id']}/reject', {'reason': r}), 'Price rejected.');
          }, child: const Text('Reject')),
          if (pending['retailerCasePrice'] == null)
            FilledButton(onPressed: busy ? null : () => showRetailerPriceDialog(context, ref, priceId: '${pending['id']}', productId: '${p['id']}', name: '${p['name']}', caseMrp: pending['caseMrp'] as String?), child: const Text('Set retailer price')),
          FilledButton(onPressed: busy || pending['retailerCasePrice'] == null ? null : () => run(() => ref.read(apiProvider).post('/prices/${pending['id']}/approve'), 'Price approved and now in effect.'), child: const Text('Approve price')),
        ],
      ])),
      ResponsiveGrid(maxColumns: 2, children: [
        SectionCard(title: 'Pricing', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [StoredImage(fileId: p['imageFileId'] as String?, name: '${p['name']}', size: 84), const SizedBox(width: 16), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            StatusChip.status(status), if (p['description'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${p['description']}'))]))]),
          const SizedBox(height: 18),
          Wrap(spacing: 20, runSpacing: 16, children: [
            price('Pieces per case', '${p['piecesPerCase'] ?? '—'}'),
            price('Individual piece MRP', p['pieceMrp'] == null ? '—' : money(p['pieceMrp'])),
            price('Total case MRP', p['caseMrp'] == null ? '—' : money(p['caseMrp']), hint: 'piece MRP × pieces per case'),
            price('Retailer selling price / case', p['retailerCasePrice'] == null ? pendingRetailerPrice : money(p['retailerCasePrice']), accent: true, hint: p['priceEffectiveFrom'] == null ? null : 'in effect since ${dateText(p['priceEffectiveFrom'])}'),
            if (p.containsKey('distributorCasePrice')) price('Distributor purchase cost / case', p['distributorCasePrice'] == null ? '—' : money(p['distributorCasePrice']), hint: 'internal; not a selling price'),
          ]),
          if (p['retailerCasePrice'] == null) Padding(padding: const EdgeInsets.only(top: 12), child: Text('No approved price yet${pending != null ? ' (one is waiting for approval)' : ''}.', style: const TextStyle(color: InaivoColors.inkMuted))),
        ])),
        SectionCard(title: 'Details', child: FactList([
          ('Product code', txt(p['productCode'])), ('Category', txt(p['category'])), ('Brand', txt(p['brand'])), ('Manufacturer', txt(p['manufacturer'])),
          ('Barcode', txt(p['barcode'])), ('HSN code', txt(p['hsnCode'])), ('Tax rate', txt(p['taxRate'] == null ? null : '${p['taxRate']}%')),
        ])),
      ]),
      if (staff) ...[
        const SizedBox(height: 16),
        SectionCard(title: 'Price history', subtitle: 'Every price change is kept as a dated version.', child: _History(id: p['id'] as String)),
      ],
    ]);
  }
}

class _History extends ConsumerWidget {
  final String id;
  const _History({required this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncView<List<Map<String, dynamic>>>(value: ref.watch(pricesProvider(id)), onRetry: () => ref.invalidate(pricesProvider(id)), builder: (rows) => rows.isEmpty
    ? const EmptyState(title: 'No prices yet', icon: Icons.currency_rupee)
    : Column(children: [for (final r in rows) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Piece MRP ${r['pieceMrp'] == null ? '—' : money(r['pieceMrp'])}  ·  Case MRP ${r['caseMrp'] == null ? '—' : money(r['caseMrp'])}  ·  Retailer / case ${r['retailerCasePrice'] == null ? pendingRetailerPrice : money(r['retailerCasePrice'])}'
            '${r['distributorCasePrice'] == null ? '' : '  ·  Distributor cost / case ${money(r['distributorCasePrice'])}'}'),
          Text('From ${dateText(r['effectiveFrom'])}${r['effectiveTo'] != null ? ' to ${dateText(r['effectiveTo'])}' : ''}${r['createdByName'] != null ? ' · by ${r['createdByName']}' : ''}${r['rejectionReason'] != null ? ' · rejected: ${r['rejectionReason']}' : ''}',
            style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))])),
        const SizedBox(width: 8), StatusChip.status('${r['approvalStatus']}'),
      ]))]));
}
