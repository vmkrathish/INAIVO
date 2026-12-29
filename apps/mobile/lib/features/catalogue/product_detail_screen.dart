import '../../widgets/tags.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'catalogue_api.dart';
import 'price_dialogs.dart';
import 'product_kit.dart';
import '../dashboard/dash_kit.dart' show DashTone;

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
    final p = q.valueOrNull;
    return PageScaffold(
      title: p?['name'] as String? ?? 'Product', subtitle: p?['productCode'] as String?,
      header: p == null ? null : _Hero(p: p, actions: [
        OutlinedButton.icon(key: const ValueKey('back-to-products'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/products'), icon: const Icon(Icons.arrow_back), label: const Text('Back to Products')),
        if (staff) ..._actions(p, admin),
      ]),
      actions: p != null ? const [] : [
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/products'), icon: const Icon(Icons.arrow_back), label: const Text('Back to Products')),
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
      FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : () => context.go('/products/$id/edit'), icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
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

/// The page header: image, name, code, approval status, category and brand, and the actions this role may use.
class _Hero extends StatelessWidget {
  final Map<String, dynamic> p; final List<Widget> actions;
  const _Hero({required this.p, required this.actions});
  @override
  Widget build(BuildContext context) {
    final status = p['status'] as String, t = DashTone.brand, phone = MediaQuery.sizeOf(context).width < 600;
    final name = '${p['name']}';
    final head = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [StatusChip.status(status), Text('${p['productCode']}', style: const TextStyle(color: InaivoColors.inkMuted, fontWeight: FontWeight.w600))]),
      const SizedBox(height: 6),
      Text(name, key: const ValueKey('product-name'), style: TextStyle(fontSize: phone ? 21 : 25, fontWeight: FontWeight.w700, color: InaivoColors.forest, height: 1.2)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: [
        if (p['category'] != null && '${p['category']}'.isNotEmpty) KeyedSubtree(key: const ValueKey('chip-category'), child: CategoryTag('${p['category']}', plain: true)),
        if (p['brand'] != null && '${p['brand']}'.isNotEmpty) KeyedSubtree(key: const ValueKey('chip-brand'), child: BrandTag('${p['brand']}', plain: true)),
      ]),
      if (p['description'] != null && '${p['description']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${p['description']}', style: const TextStyle(color: InaivoColors.inkMuted))),
    ]);
    return Container(key: const ValueKey('product-header'), width: double.infinity, padding: EdgeInsets.all(phone ? 14 : 20), decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(16), border: Border.all(color: t.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          StoredImage(fileId: p['imageFileId'] as String?, name: name, size: phone ? 72 : 96), SizedBox(width: phone ? 12 : 18), Expanded(child: head),
        ]),
        const SizedBox(height: 14),
        Wrap(key: const ValueKey('product-actions'), spacing: 8, runSpacing: 8, children: actions),
      ]));
  }
}

/// The shared banner (kit.dart InfoBanner), spaced for a stack of notices on this page.
class _Banner extends StatelessWidget {
  final Tone tone; final Widget child;
  const _Banner(this.tone, this.child);
  @override Widget build(BuildContext context) => InfoBanner(tone: tone, margin: const EdgeInsets.only(bottom: 14), child: child);
}

class _Body extends ConsumerWidget {
  final Map<String, dynamic> p; final bool staff, admin, busy; final Future<void> Function(Future<dynamic> Function(), String) run;
  const _Body({required this.p, required this.staff, required this.admin, required this.busy, required this.run});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = p['status'] as String, pending = p['pendingPrice'] as Map<String, dynamic>?, changes = (p['pendingChangeRequests'] as num?)?.toInt() ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (status == 'PENDING') const _Banner(Tone.wait, Text('Waiting for approval. Customers and salesmen cannot see this product until an administrator approves it.')),
      if (status == 'REJECTED') _Banner(Tone.bad, Text('Rejected${p['rejectionReason'] != null ? ': ${p['rejectionReason']}' : '.'}${staff ? ' Edit the product and it goes back for approval.' : ''}')),
      if (staff && changes > 0) _Banner(Tone.info, Text('$changes change${changes > 1 ? 's are' : ' is'} waiting for an administrator\'s approval.')),
      if (staff && pending != null) _Banner(Tone.wait, Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('A price change is waiting for approval: piece MRP ${pending['pieceMrp'] == null ? '—' : money(pending['pieceMrp'])}, case MRP ${pending['caseMrp'] == null ? '—' : money(pending['caseMrp'])}, retailer price per case ${pending['retailerCasePrice'] == null ? 'not entered yet ($pendingRetailerPrice)' : money(pending['retailerCasePrice'])}'
          '.'),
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
      const SizedBox(height: 4),
      ProdSection(tone: DashTone.brand, icon: Icons.currency_rupee, title: 'Pricing overview', subtitle: p['priceEffectiveFrom'] == null ? null : 'Current prices in effect since ${dateText(p['priceEffectiveFrom'])}.', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        PTiles(key: const ValueKey('pricing-panel'), [
          PTile('Pieces per case', '${p['piecesPerCase'] ?? '—'}', tone: DashTone.cream),
          PTile('Individual piece MRP', p['pieceMrp'] == null ? '—' : money(p['pieceMrp']), tone: DashTone.cream),
          PTile('Total case MRP', p['caseMrp'] == null ? '—' : money(p['caseMrp']), hint: 'piece MRP × pieces per case', tone: DashTone.cream),
          PTile('Retailer selling price / case', p['retailerCasePrice'] == null ? pendingRetailerPrice : money(p['retailerCasePrice']), big: true, tone: p['retailerCasePrice'] == null ? DashTone.amber : DashTone.leafSoft, hint: p['priceEffectiveFrom'] == null ? null : 'in effect since ${dateText(p['priceEffectiveFrom'])}'),
        ]),
        if (p['retailerCasePrice'] == null) Padding(padding: const EdgeInsets.only(top: 12), child: Text('No approved price yet${pending != null ? ' (one is waiting for approval)' : ''}.', style: TextStyle(color: DashTone.amber.fg))),
        if (status == 'INACTIVE') Padding(padding: const EdgeInsets.only(top: 12), child: Container(key: const ValueKey('inactive-pricing-warning'), width: double.infinity, padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: DashTone.red.bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: DashTone.red.border)),
          child: Text('This product is inactive. Its prices are kept but it is not offered to customers or salesmen.', style: TextStyle(color: DashTone.red.fg)))),
      ])),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, c) {
        final groups = <Widget>[
          InfoGroup(tone: DashTone.brand, icon: Icons.inventory_2_outlined, title: 'Identification', rows: [('Product code', txt(p['productCode'])), ('Product name', txt(p['name'])), ('Barcode', txt(p['barcode']))]),
          InfoGroup(tone: DashTone.brand, icon: Icons.account_tree_outlined, title: 'Classification, brand and manufacturer', rows: [('Category', _tag(p['category'], category: true)), ('Brand', _tag(p['brand'])), ('Manufacturer', txt(p['manufacturer']))],
            note: 'The Category and Manufacturer follow the Brand.'),
          InfoGroup(tone: DashTone.brand, icon: Icons.receipt_long_outlined, title: 'HSN and tax', rows: [('HSN code', txt(p['hsnCode'])), ('Tax rate', txt(p['taxRate'] == null ? null : '${p['taxRate']}%'))]),
        ];
        Widget col(List<Widget> w) => Column(children: [for (var i = 0; i < w.length; i++) ...[if (i > 0) const SizedBox(height: 14), w[i]]]);
        if (c.maxWidth < 720) return col(groups);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: col([groups[0], groups[2]])), const SizedBox(width: 14), Expanded(child: col([groups[1]]))]);   // two columns, no equal-height rows, so a long value never stretches its neighbour
      }),
      if (staff) ...[
        const SizedBox(height: 14),
        ProdSection(tone: DashTone.brand, icon: Icons.history, title: 'Price history', subtitle: 'Every price change is kept as a dated version.', child: _History(id: p['id'] as String)),
      ],
    ]);
  }
}

Widget _tag(Object? v, {bool category = false}) => v == null || '$v'.isEmpty ? txt(null) : Align(alignment: Alignment.centerLeft, child: category ? CategoryTag('$v', plain: true) : BrandTag('$v', plain: true));

class _History extends ConsumerWidget {
  final String id;
  const _History({required this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncView<List<Map<String, dynamic>>>(value: ref.watch(pricesProvider(id)), onRetry: () => ref.invalidate(pricesProvider(id)), builder: (rows) => rows.isEmpty
    ? const EmptyState(title: 'No prices yet', icon: Icons.currency_rupee)
    : Column(key: const ValueKey('price-history'), children: [for (final r in rows) _Version(r)]));
}

/// One price version as a card: green when approved, amber while pending, red when rejected. Only what the record holds is shown.
class _Version extends StatelessWidget {
  final Map<String, dynamic> r;
  const _Version(this.r);
  @override
  Widget build(BuildContext context) {
    final st = '${r['approvalStatus']}', t = st == 'APPROVED' ? DashTone.green : st == 'REJECTED' ? DashTone.red : DashTone.amber;
    final inForce = st == 'APPROVED' && r['effectiveTo'] == null;
    Widget cell(String k, String v) => Padding(padding: const EdgeInsets.only(right: 18, bottom: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(k, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)), Text(v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))]));
    final actors = [if (r['createdByName'] != null) 'Proposed by ${r['createdByName']}', if (r['approvedByName'] != null) 'Approved by ${r['approvedByName']}'];
    return Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12), width: double.infinity, decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          StatusChip.status(st), if (inForce) Text('In force', style: TextStyle(color: t.fg, fontWeight: FontWeight.w700, fontSize: 12.5)),
          Text('From ${dateText(r['effectiveFrom'])}${r['effectiveTo'] != null ? ' to ${dateText(r['effectiveTo'])}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        ]),
        const SizedBox(height: 8),
        Wrap(children: [
          cell('Piece MRP', r['pieceMrp'] == null ? '—' : money(r['pieceMrp'])), cell('Case MRP', r['caseMrp'] == null ? '—' : money(r['caseMrp'])),
          cell('Retailer / case', r['retailerCasePrice'] == null ? pendingRetailerPrice : money(r['retailerCasePrice'])),
        ]),
        if (actors.isNotEmpty) Text(actors.join(' · '), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        if (r['rejectionReason'] != null) Text('Rejected: ${r['rejectionReason']}', style: TextStyle(color: DashTone.red.fg, fontSize: 12.5)),
      ]));
  }
}
