import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'catalogue_api.dart';

/// Propose a new price: POST /products/{id}/prices. It goes to an administrator for approval unless an administrator approves it on the spot.
Future<void> showPriceDialog(BuildContext context, WidgetRef ref, Map<String, dynamic> p) => showDialog<void>(context: context, builder: (_) => _PriceDialog(p: p, parent: ref));

class _PriceDialog extends ConsumerStatefulWidget {
  final Map<String, dynamic> p; final WidgetRef parent;
  const _PriceDialog({required this.p, required this.parent});
  @override ConsumerState<_PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends ConsumerState<_PriceDialog> {
  final _form = GlobalKey<FormState>();
  late final _mrp = TextEditingController(text: '${widget.p['pieceMrp'] ?? ''}');
  late final _retail = TextEditingController(text: '${widget.p['retailerCasePrice'] ?? ''}');
  late final _dist = TextEditingController(text: '${widget.p['distributorCasePrice'] ?? ''}');
  bool _now = false, _busy = false; String? _error;

  @override void dispose() { _mrp.dispose(); _retail.dispose(); _dist.dispose(); super.dispose(); }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).post('/products/${widget.p['id']}/prices', {
        'pieceMrp': _mrp.text.trim(), 'retailerCasePrice': _retail.text.trim().isEmpty ? null : _retail.text.trim(),
        'distributorCasePrice': !widget.p.containsKey('distributorCasePrice') || _dist.text.trim().isEmpty ? null : _dist.text.trim(), 'approveNow': _now && _retail.text.trim().isNotEmpty});
      refreshCatalogue(widget.parent, productId: widget.p['id'] as String);
      if (!mounted) return;
      Navigator.pop(context);
      notify(context, _now ? 'Price approved and now in effect.' : 'Price sent for approval.');
    } catch (e) { if (mounted) setState(() { _busy = false; _error = failureText(e); }); }
  }

  @override
  Widget build(BuildContext context) {
    final admin = ref.watch(authUserProvider)?.can('product:approve') ?? false, ppc = widget.p['piecesPerCase'];
    return AlertDialog(
      title: const Text('Propose a price'),
      content: SizedBox(width: 420, child: Form(key: _form, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${widget.p['name']}  ·  ${ppc ?? '—'} pieces per case', style: const TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 14),
        TextFormField(controller: _mrp, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: deco('Individual piece MRP', prefix: '₹ ', help: 'Total case MRP is worked out from this.'), validator: validateMoney),
        const SizedBox(height: 14),
        TextFormField(controller: _retail, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: deco('Retailer selling price per case (optional)', prefix: '₹ ', help: 'Leave empty to enter it later: a price cannot be approved without it.'), validator: validateMoneyOptional, onChanged: (_) => setState(() {})),
        const SizedBox(height: 14),
        if (widget.p.containsKey('distributorCasePrice')) TextFormField(controller: _dist, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: deco('Distributor purchase cost per case (optional)', prefix: '₹ ', help: 'What the agency pays its supplier. Only administrators see it; never a selling price.'), validator: validateMoneyOptional),
        if (admin && _retail.text.trim().isNotEmpty) CheckboxListTile(contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: _now, onChanged: (v) => setState(() => _now = v ?? false),
          title: const Text('Approve immediately'), subtitle: const Text('You are an administrator; this price takes effect now.')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      ])))),
      actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : (_now && _retail.text.trim().isNotEmpty ? 'Save and approve' : 'Send for approval')))],
    );
  }
}

/// Every price version of a product, newest first: GET /products/{id}/prices.
Future<void> showPriceHistory(BuildContext context, Map<String, dynamic> p) => showDialog<void>(context: context, builder: (_) => Dialog(
  child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640, maxHeight: 640), child: Padding(padding: const EdgeInsets.all(20), child: Consumer(builder: (context, ref, _) {
    final q = ref.watch(pricesProvider(p['id'] as String));
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Expanded(child: Text('Price history · ${p['name']}', style: InaivoType.textHeading)), IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))]),
      Flexible(child: AsyncView<List<Map<String, dynamic>>>(value: q, onRetry: () => ref.invalidate(pricesProvider(p['id'] as String)), builder: (rows) => rows.isEmpty
        ? const EmptyState(title: 'No prices yet', icon: Icons.currency_rupee)
        : ListView.separated(shrinkWrap: true, itemCount: rows.length, separatorBuilder: (_, __) => const Divider(height: 1), itemBuilder: (_, i) {
            final r = rows[i];
            return Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                StatusChip.status('${r['approvalStatus']}'), Text('From ${dateText(r['effectiveFrom'])}${r['effectiveTo'] != null ? ' to ${dateText(r['effectiveTo'])}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))]),
              const SizedBox(height: 6),
              Text('Piece MRP ${r['pieceMrp'] == null ? '—' : money(r['pieceMrp'])}  ·  Case MRP ${r['caseMrp'] == null ? '—' : money(r['caseMrp'])}  ·  Retailer price / case ${r['retailerCasePrice'] == null ? pendingRetailerPrice : money(r['retailerCasePrice'])}'
                '${r['distributorCasePrice'] == null ? '' : '  ·  Distributor cost / case ${money(r['distributorCasePrice'])}'}'),
              Text([if (r['createdByName'] != null) 'Proposed by ${r['createdByName']}', if (r['approvedByName'] != null) 'approved by ${r['approvedByName']}', if (r['rejectionReason'] != null) 'rejected: ${r['rejectionReason']}'].join(' · '),
                style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
            ]));
          })))
    ]);
  }))),
));

/// Administrator: enters the retailer selling price on a price that is waiting for approval: PUT /prices/{id}/retailer-price.
Future<void> showRetailerPriceDialog(BuildContext context, WidgetRef ref, {required String priceId, required String productId, required String name, String? caseMrp}) {
  final c = TextEditingController();
  String? error; bool busy = false;
  return showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
    title: Text('Retailer price for $name'),
    content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(controller: c, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => set(() {}),
        decoration: deco('Retailer selling price per case', prefix: '₹ ', help: caseMrp == null ? null : 'Cannot be higher than the case MRP (${money(caseMrp)}).')),
      const SizedBox(height: 8), const Text('This is the price retailers pay. It is kept separate from the purchase cost, which is never used as a selling price.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(error!, style: const TextStyle(color: InaivoColors.brick))),
    ])),
    actions: [TextButton(onPressed: busy ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: busy || validateMoney(c.text) != null ? null : () async {
        set(() { busy = true; error = null; });
        try {
          await ref.read(apiProvider).put('/prices/$priceId/retailer-price', {'retailerCasePrice': c.text.trim()});
          refreshCatalogue(ref, productId: productId);
          if (ctx.mounted) Navigator.pop(ctx);
          if (context.mounted) notify(context, 'Retailer price saved. You can now approve the price.');
        } catch (e) { set(() { busy = false; error = failureText(e); }); }
      }, child: Text(busy ? 'Saving…' : 'Save retailer price'))],
  )));
}

/// Asks for a reason and returns it; null if cancelled.
Future<String?> askReason(BuildContext context, {required String title, String confirm = 'Reject'}) {
  final c = TextEditingController();
  return showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
    title: Text(title),
    content: SizedBox(width: 400, child: TextField(controller: c, autofocus: true, maxLines: 3, maxLength: 500, onChanged: (_) => set(() {}), decoration: deco('Reason', help: 'The person who proposed it will see this.'))),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(100, 44), backgroundColor: InaivoColors.brick), onPressed: c.text.trim().isEmpty ? null : () => Navigator.pop(ctx, c.text.trim()), child: Text(confirm))],
  )));
}
