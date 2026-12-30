import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../../widgets/step_run.dart';
import '../common/common.dart';
import 'discount_input.dart';

/// True only while the agency has switched order preparation on (a server setting). Every new control below is hidden otherwise; the server enforces it again.
final orderFlowProvider = FutureProvider.autoDispose<bool>((ref) async {
  try { return (await ref.watch(apiProvider).map('/orders/flow'))['enabled'] == true; } catch (_) { return false; }
});

/// The order total as the server works it out: the payable amount first, then the gross and the discount when there is one.
class OrderTotal extends StatelessWidget {
  final Map order;
  const OrderTotal({super.key, required this.order});
  @override
  Widget build(BuildContext context) {
    final o = order, payable = o['payableAmount'] ?? o['finalAmount'] ?? o['grandTotal'], gross = o['grossAmount'] ?? o['grandTotal'];
    final off = double.tryParse('${o['discountAmount'] ?? 0}') ?? 0;
    final percent = o['discountType'] == 'PERCENT' ? ' (${double.tryParse('${o['discountValue']}')?.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}%)' : '';
    final roundOff = off > 0 ? (double.tryParse('$payable') ?? 0) - ((double.tryParse('$gross') ?? 0) - off) : 0.0;
    const small = TextStyle(fontSize: 12, color: InaivoColors.inkMuted);
    return Column(key: const Key('order-total'), crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text('${off > 0 ? 'Payable' : 'Total'} ${money(payable)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      if (off > 0) Text('Gross ${money(gross)}', style: small),
      if (off > 0) Text('Discount$percent − ${money(o['discountAmount'])}', style: small),
      if (roundOff.abs() >= 0.005) Text('Round off ${roundOff < 0 ? '−' : '+'} ${money(roundOff.abs().toStringAsFixed(2))}', style: small),
    ]);
  }
}

/// The customer-facing bill. Every figure comes from the server; nothing is calculated here.
class BillSummary extends StatelessWidget {
  final Json order;
  const BillSummary({super.key, required this.order});
  @override
  Widget build(BuildContext context) {
    final o = order;
    if (o['preparationStatus'] != 'PREPARED' || o['preparedSubtotal'] == null) return const SizedBox.shrink();
    final confirmed = o['discountAmount'] != null && o['finalAmount'] != null;
    final off = o['discountType'] == 'PERCENT' ? '${double.tryParse('${o['discountValue']}')?.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}% off' : o['discountType'] == 'FIXED' ? 'Fixed amount' : 'No discount';
    Widget line(String a, String b, {bool bold = false}) => Container(margin: const EdgeInsets.only(top: 4), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7), decoration: BoxDecoration(color: bold ? const Color(0xFFE9F2E2) : null, borderRadius: BorderRadius.circular(8)),
      child: Row(children: [Expanded(child: Text(a, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500))), Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w700, fontSize: bold ? 16 : 14, color: bold ? InaivoColors.forest : b.startsWith('−') ? InaivoColors.brick : InaivoColors.ink))]));
    return Padding(padding: const EdgeInsets.only(top: 16), child: SectionCard(title: 'Bill', icon: Icons.currency_rupee, accent: const Color(0xFF8A6D1D), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(confirmed ? 'Prepared quantities and the agreed discount.' : 'Prepared quantities. The discount is being finalised.', style: const TextStyle(color: InaivoColors.inkMuted)),
      const SizedBox(height: 6), line('Prepared goods', money(o['preparedSubtotal'])),
      if (confirmed) line('Discount · $off', '− ${money(o['discountAmount'])}'),
      if (confirmed) line('Final amount', money(o['finalAmount']), bold: true),
    ])));
  }
}

/// A salesman's read-only view of his own order's amounts: subtotal, the discount amount the agency approved and the final payable amount, all worked out by the server. The discount rule itself is never sent
/// to him. Until the office has prepared the order the final figure is the server's current total, labelled an estimate.
class RepAmounts extends StatelessWidget {
  final Json order;
  const RepAmounts({super.key, required this.order});
  @override
  Widget build(BuildContext context) {
    final o = order;
    if (o['subtotal'] == null && o['finalAmount'] == null) return const SizedBox.shrink();
    final prepared = o['preparationStatus'] == 'PREPARED';
    final disc = double.tryParse('${o['discountAmount'] ?? 0}') ?? 0;
    Widget line(String a, String b, Key k, {bool bold = false}) => Padding(key: k, padding: const EdgeInsets.symmetric(vertical: 2), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(a), Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w600))]));
    return Padding(padding: const EdgeInsets.only(top: 16), child: SectionCard(title: 'Order amounts', child: Column(key: const Key('rep-amounts'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(prepared ? "Worked out by the agency's system. Read-only." : "Worked out by the agency's system. The agency confirms the final amount when it prepares the order.", style: const TextStyle(color: InaivoColors.inkMuted)),
      const SizedBox(height: 6),
      if (o['subtotal'] != null) line('Subtotal', money(o['subtotal']), const Key('rep-subtotal')),
      line('Discount', disc > 0 ? '− ${money(o['discountAmount'])}' : 'None', const Key('rep-discount')),
      if (o['finalAmount'] != null) line(prepared ? 'Final amount' : 'Estimated final amount', money(o['finalAmount']), const Key('rep-final'), bold: true),
    ])));
  }
}

/// Staff: approve a submitted order (stock is kept for it). With order preparation on, the same step reviews stock and sets the one overall bill discount; with it off it is a plain approval.
Future<void> approveOrder(BuildContext context, WidgetRef ref, Json o, VoidCallback done) async {
  final flow = o['orderType'] == 'CUSTOMER_ORDER' && await ref.read(orderFlowProvider.future);
  if (!context.mounted) return;
  if (flow) {
    final ok = await showDialog<bool>(context: context, builder: (_) => _ApproveDialog(order: o));
    if (ok == true) done();
    return;
  }
  final note = await reasonDialog(context, title: 'Approve this order?', label: 'Note', optional: true, markOptional: false, confirm: 'Approve order',
      body: '${o['orderNumber']}: stock is kept for the ordered quantities and the order moves to Confirmed. Who approved it, and when, is recorded.');
  if (note == null || !context.mounted) return;
  await runAction(context, () => ref.read(apiProvider).post('/orders/${o['id']}/confirm', {if (note.trim().isNotEmpty) 'note': note.trim()}), success: 'Order approved. Stock is now kept for it.', done: done);
  done();
}

/// Amounts and stock are the server's preview; nothing is calculated here.
class _ApproveDialog extends ConsumerStatefulWidget {
  final Json order;
  const _ApproveDialog({required this.order});
  @override ConsumerState<_ApproveDialog> createState() => _ApproveDialogState();
}

class _ApproveDialogState extends ConsumerState<_ApproveDialog> {
  // office staff's proposal, when there is one: the administrator starts from it
  late final Map? _asked0 = widget.order['pendingDiscountRequest'] as Map?;
  // a replacement starts from the discount the replaced order had (none stays none)
  late final Map? _was = widget.order['replacedDiscount'] as Map?;
  late String _mode = _asked0 != null ? '${_asked0['discountType']}' : _was?['type'] != null ? '${_was?['type']}' : widget.order['defaultDiscountType'] != null && !(_was != null && canDo(ref, 'discount:approve')) ? 'DEFAULT' : 'NONE';
  late final _value = TextEditingController(text: _asked0 != null ? '${_asked0['discountValue']}' : _was?['type'] != null ? '${_was?['value']}' : ''), _reason = TextEditingController(text: '${_asked0?['reason'] ?? ''}');
  final _note = TextEditingController();
  Json? _preview, _base; // _base: the order itself (gross bill and stock), whatever is typed in the discount field
  String? _error, _previewError;
  bool _busy = false;
  int _asked = 0;
  Timer? _wait;
  bool get _typed => _mode == 'PERCENT' || _mode == 'FIXED';
  double? get _gross => double.tryParse('${_base?['subtotal']}');
  String? get _invalid => _typed ? discountError(_mode, _value.text, gross: _gross, money: (v) => money(v.toStringAsFixed(2))) : null;
  bool get _ready => _invalid == null;
  @override void initState() { super.initState(); _loadBase(); _load(); }

  Future<void> _loadBase() async {
    try {
      final b = await ref.read(apiProvider).get('/orders/${widget.order['id']}/approval-preview', query: {'type': 'NONE'}) as Json;
      if (mounted) setState(() => _base = b);
    } catch (e) {
      if (mounted) setState(() => _previewError = failureText(e));
    }
  }
  @override void dispose() { _wait?.cancel(); _value.dispose(); _reason.dispose(); _note.dispose(); super.dispose(); }

  Future<void> _load() async {
    final asked = ++_asked;
    if (!_ready) { setState(() { _preview = null; _previewError = null; }); return; }
    try {
      final p = await ref.read(apiProvider).get('/orders/${widget.order['id']}/approval-preview', query: {'type': _mode, if (_typed) 'value': _value.text.trim()}) as Json;
      if (mounted && asked == _asked) setState(() { _preview = p; _previewError = null; });
    } catch (e) {
      if (mounted && asked == _asked) setState(() { _preview = null; _previewError = failureText(e); });
    }
  }

  Future<void> _approve() async {
    setState(() { _busy = true; _error = null; });
    final request = _typed && !canDo(ref, 'discount:approve');
    try {
      await ref.read(apiProvider).post('/orders/${widget.order['id']}/confirm', {if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
        'discount': {'mode': _mode, if (_typed) 'value': _value.text.trim(), if (_typed && _reason.text.trim().isNotEmpty) 'reason': _reason.text.trim()}});
      if (mounted) { notify(context, request ? 'Discount sent to the administrator. The order stays waiting for approval.' : 'Order approved. Stock is now kept for it.'); Navigator.pop(context, true); }
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order, admin = canDo(ref, 'discount:approve'), hasDefault = o['defaultDiscountType'] != null, p = _preview;
    final stock = rows(_base?['stock']), short = stock.any((x) => x['enough'] != true), request = _typed && !admin;
    const bad = TextStyle(color: InaivoColors.brick);
    Widget line(String a, String b, {bool bold = false, Color? color}) => Padding(padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Flexible(child: Text(a, style: TextStyle(fontWeight: bold ? FontWeight.w700 : null))),
          const SizedBox(width: 8), Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w700, fontSize: bold ? 16 : null, color: color))]));
    // the payable amount is rounded to a whole rupee by the server; the difference is shown so the lines add up
    final roundOff = p == null ? 0 : ((double.parse('${p['finalAmount']}') - (double.parse('${p['subtotal']}') - double.parse('${p['discountAmount']}'))) * 100).round() / 100;
    final percent = p?['discountType'] == 'PERCENT' ? ' (${double.tryParse('${p!['discountValue']}')?.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}%)' : '';
    return AlertDialog(title: const Text('Approve this order?'), scrollable: true, insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24), content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${o['orderNumber']}: stock is kept for the ordered quantities and the order moves to Confirmed. Who approved it, and when, is recorded.', style: const TextStyle(color: InaivoColors.inkMuted)),
      const SizedBox(height: 10),
      for (final x in stock) Text('${s(x['productName'])}: ${describeQty(n(x['orderedPieces']), (x['casePieces'] as num?)?.toInt())} ordered, ${describeQty(n(x['availablePieces']), (x['casePieces'] as num?)?.toInt())} available${x['enough'] == true ? '' : ' · not enough'}', style: x['enough'] == true ? null : bad),
      const SizedBox(height: 12),
      const Text('Overall bill discount', style: TextStyle(fontWeight: FontWeight.w700)),
      if (_was != null && _asked0 == null) Text('The replaced order ${s(o['replacesOrderNumber'], '')} had ${_was['type'] == null ? 'no discount' : _was['type'] == 'PERCENT' ? 'a ${_was['value']}% discount' : 'a discount of ${money(_was['value'])}'}.', style: const TextStyle(color: InaivoColors.inkMuted)),
      const SizedBox(height: 6),
      ChoiceRow(options: [if (!hasDefault || admin) ('NONE', 'No discount'), if (hasDefault) ('DEFAULT', 'Customer default (${o['defaultDiscountType'] == 'PERCENT' ? '${'${o['defaultDiscountValue']}'.replaceFirst(RegExp(r'\.?0+$'), '')}%' : money(o['defaultDiscountValue'])})'), ('PERCENT', 'Percent (%)'), ('FIXED', 'Fixed amount (₹)')], value: _mode,
          onChanged: (v) { if (v == null || v == _mode) return; setState(() { _mode = v; _value.clear(); _error = null; _preview = null; _previewError = null; }); _load(); }),
      if (_typed) Padding(padding: const EdgeInsets.only(top: 12), child: DiscountInput(kind: _mode, controller: _value, gross: _gross, error: _invalid,
          onTyped: (_) { setState(() { _preview = null; _error = null; }); _wait?.cancel(); _wait = Timer(const Duration(milliseconds: 350), _load); },
          onPicked: (v) { _wait?.cancel(); setState(() { _value.text = v; _preview = null; _error = null; }); _load(); })),
      if (_typed) Padding(padding: const EdgeInsets.only(top: 12), child: TextField(key: const Key('approve-reason'), controller: _reason, maxLength: 300, decoration: deco('Reason').copyWith(helperText: 'Never shown to customers or salesmen'))),
      if (request) const Text("This discount needs the administrator's approval. The invoice can be issued after the administrator decides.", style: TextStyle(color: InaivoColors.inkMuted)),
      if (_previewError != null) Text(_previewError!, style: bad),
      const SizedBox(height: 10),
      TextField(key: const Key('approve-note'), controller: _note, maxLength: 300, decoration: deco('Note').copyWith(helperText: 'Staff only')),
      if (_base != null) Container(key: const Key('approval-amounts'), margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(border: Border.all(color: Colors.black12), borderRadius: BorderRadius.circular(10)), child: Column(children: [
        line('Gross bill amount', money(_base!['subtotal'])),
        line('Discount$percent', p == null ? '—' : '− ${money(p['discountAmount'])}', color: InaivoColors.forest),
        if (roundOff != 0) line('Round off', '${roundOff > 0 ? '+' : '−'} ${money(roundOff.abs().toStringAsFixed(2))}'),
        const Divider(height: 10),
        line(request ? 'Final payable if approved' : 'Final payable amount', p == null ? '—' : money(p['finalAmount']), bold: true),
      ])),
      if (short) const Text('There is not enough stock. Reject the order, or add stock first.', style: bad),
      if (_error != null) Text(_error!, style: bad),
    ])), actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Not yet')),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(140, 44)), onPressed: _busy || p == null || !_ready || short ? null : _approve, child: const Text('Approve order')),
    ]);
  }
}

/// Where the order is, in plain steps. Staff also see who did each step and when. Every fact is the server's.
class OrderProgress extends StatelessWidget {
  final Json order; final bool manage;
  const OrderProgress({super.key, required this.order, required this.manage});
  @override
  Widget build(BuildContext context) {
    final o = order, st = '${o['status']}', inv = (o['invoice'] as Map?)?['status'];
    final approved = o['confirmedAt'] != null || const ['CONFIRMED', 'INVOICED', 'PARTIALLY_DELIVERED', 'DELIVERED'].contains(st);
    final invoiced = inv == 'ISSUED' || const ['INVOICED', 'PARTIALLY_DELIVERED', 'DELIVERED'].contains(st);
    String? who(String? name, dynamic at) => manage && name != null ? 'by $name${at != null ? ' · ${dateText(at, time: true)}' : ''}' : null;
    final done = rows(o['fulfilments']);
    final progress = o['deliveryProgress'] as Map?, arrived = progress == null ? st == 'DELIVERED' : progress['status'] == 'DELIVERED';
    final steps = <(String, bool, String?, bool)>[
      ('Submitted', true, o['orderDate'] != null ? dateText(o['orderDate'], time: true) : null, false),
      if (st == 'REJECTED') ('Rejected', true, who(o['rejectedByName'] as String?, o['rejectedAt']), true)
      else if (st == 'CANCELLED') ('Cancelled', true, null, true)
      else ...[('Approved', approved, approved ? who(o['confirmedByName'] as String?, o['confirmedAt']) : null, false), ('Invoice issued', invoiced, null, false),
        ('Delivered', arrived, arrived && done.isNotEmpty ? dateText(done.last['createdAt'], time: true) : st == 'PARTIALLY_DELIVERED' ? 'Part delivered' : null, false)],
    ];
    // A vertical timeline: a green ticked box for each step reached, an empty box for the ones still to come.
    // the ticks travel from "Submitted" to where the order is now
    final reached = steps.lastIndexWhere((x) => x.$2) + 1;
    return Padding(key: const Key('order-progress'), padding: const EdgeInsets.only(top: 14), child: StepRun(reached: reached, builder: (at) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < steps.length; i++) _step(steps[i].$1, steps[i].$2, steps[i].$3, steps[i].$4, last: i == steps.length - 1,
          lit: steps[i].$2 && StepRun.stepLit(i, at), fill: i + 1 < steps.length && steps[i + 1].$2 ? StepRun.linkFill(i, at) : 0),
    ])));
  }

  Widget _step(String label, bool on, String? detail, bool bad, {required bool last, required bool lit, required double fill}) {
    final colour = bad ? InaivoColors.brick : InaivoColors.forest;
    return IntrinsicHeight(key: Key('step-$label-${on ? 'done' : 'todo'}'), child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(width: 28, child: Column(children: [
        AnimatedContainer(duration: const Duration(milliseconds: 160), width: 26, height: 26,
          decoration: BoxDecoration(color: lit ? colour : Colors.white, borderRadius: BorderRadius.circular(7), border: Border.all(color: lit ? colour : InaivoColors.line, width: 2)),
          child: AnimatedScale(scale: lit ? 1 : 0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutBack,
            child: on ? Icon(bad ? Icons.close : Icons.check, size: 17, color: Colors.white) : null)),
        if (!last) Expanded(child: Container(width: 3, margin: const EdgeInsets.symmetric(vertical: 2), color: InaivoColors.line,
          child: Stack(children: [Positioned(top: 0, left: 0, right: 0, bottom: 0, child: Align(alignment: Alignment.topCenter,
            child: FractionallySizedBox(heightFactor: fill, widthFactor: 1, child: ColoredBox(color: colour))))]))),
      ])),
      const SizedBox(width: 12),
      Expanded(child: Padding(padding: EdgeInsets.only(top: 3, bottom: last ? 0 : 16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: TextStyle(fontWeight: on ? FontWeight.w700 : FontWeight.w500, fontSize: 14.5, color: on ? InaivoColors.ink : InaivoColors.inkMuted)),
        if (detail != null) Text(detail, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
      ]))),
    ]));
  }
}

/// Staff: reject a submitted order with a reason the person who placed it will see (and an optional internal note).
Future<void> rejectOrder(BuildContext context, WidgetRef ref, Json o, VoidCallback done) async {
  final reason = await reasonDialog(context, title: 'Reject this order?', label: 'Reason (shown to the person who placed the order)', min: 3, confirm: 'Reject order', danger: true, body: '${o['orderNumber']}: nothing is kept for a rejected order.');
  if (reason == null || !context.mounted) return;
  final note = await reasonDialog(context, title: 'Internal note', label: 'Internal note (staff only)', optional: true, confirm: 'Reject order', danger: true, body: 'Optional. Never shown to the customer or the salesman.');
  if (note == null || !context.mounted) return;
  await runAction(context, () => ref.read(apiProvider).post('/orders/${o['id']}/reject', {'reason': reason, if (note.trim().isNotEmpty) 'internalNote': note.trim()}), success: 'Order rejected.', done: done);
  done();
}

/// Staff: prepare quantities, enter ONE overall discount, confirm it, generate the invoice. Rebuilt (keyed) on every server revision, so it always starts from the server's state.
class PreparationCard extends ConsumerStatefulWidget {
  final Json order; final VoidCallback onChanged;
  const PreparationCard({super.key, required this.order, required this.onChanged});
  @override ConsumerState<PreparationCard> createState() => _PreparationCardState();
}
class _PreparationCardState extends ConsumerState<PreparationCard> {
  late final List<Json> _items = rows(widget.order['items']);
  late final Map<String, TextEditingController> _qty = {for (final i in _items) '${i['id']}': TextEditingController(text: '${i['preparedPieces'] ?? i['quantityPieces']}')};
  late String _type = (widget.order['discountType'] ?? (widget.order['internal'] as Map?)?['draftDiscountType'] ?? 'NONE') as String;
  late final TextEditingController _value = TextEditingController(text: '${widget.order['discountValue'] ?? (widget.order['internal'] as Map?)?['draftDiscountValue'] ?? ''}'.replaceAll('null', ''));
  late final TextEditingController _reason = TextEditingController(text: '${(widget.order['internal'] as Map?)?['discountReason'] ?? ''}'.replaceAll('null', ''));
  final _rvalue = TextEditingController(), _rreason = TextEditingController(), _dnote = TextEditingController(); String _rtype = 'PERCENT';
  bool _editing = false, _busy = false; String? _error; late final String _invKey = newKey();
  int get _rev => n(widget.order['billingRev']);
  @override void dispose() { for (final c in _qty.values) { c.dispose(); } _value.dispose(); _reason.dispose(); _rvalue.dispose(); _rreason.dispose(); _dnote.dispose(); super.dispose(); }
  int _pcs(Json i) => int.tryParse(_qty['${i['id']}']!.text.trim()) ?? 0;
  List<Map<String, Object?>> get _lines => [for (final i in _items) {'orderItemId': i['id'], 'preparedPieces': _pcs(i)}];
  Future<void> _run(Future<dynamic> Function() f, String ok) async {
    setState(() { _busy = true; _error = null; });
    try { await f(); if (mounted) notify(context, ok); widget.onChanged(); if (mounted) setState(() => _editing = false); }
    catch (e) { if (mounted) setState(() => _error = failureText(e)); widget.onChanged(); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _start() => _run(() => ref.read(apiProvider).post('/orders/${widget.order['id']}/preparation/start', {}), 'Preparation started. Every line starts at the ordered quantity.');
  Future<void> _save() => _run(() => ref.read(apiProvider).put('/orders/${widget.order['id']}/preparation', {'expectedRev': _rev, 'lines': _lines}), 'Quantities saved. Confirm them to adjust the kept stock.');
  Future<void> _confirmQty() => _run(() async {
    final s = await ref.read(apiProvider).put('/orders/${widget.order['id']}/preparation', {'expectedRev': _rev, 'lines': _lines}) as Json;
    await ref.read(apiProvider).post('/orders/${widget.order['id']}/preparation/confirm', {'expectedRev': s['billingRev'] ?? _rev});
  }, 'Quantities confirmed. Stock kept for this order now matches them.');
  Future<void> _discount() => _run(() => ref.read(apiProvider).put('/orders/${widget.order['id']}/discount', {'expectedRev': _rev, 'type': _type, 'value': _type == 'NONE' ? '0' : (_value.text.trim().isEmpty ? '0' : _value.text.trim()), if (_reason.text.trim().isNotEmpty) 'reason': _reason.text.trim(), 'confirm': true}), 'Discount confirmed.');
  Future<void> _issue() => _run(() => ref.read(apiProvider).postWith('/orders/${widget.order['id']}/issue-invoice', {'expectedRev': _rev}, headers: {'Idempotency-Key': _invKey}), 'Invoice issued.');
  Future<void> _applyDefault() => _run(() => ref.read(apiProvider).post('/orders/${widget.order['id']}/discount/apply-default', {'expectedRev': _rev}), "The customer's default discount was applied.");
  Future<void> _noDiscount() => _run(() => ref.read(apiProvider).put('/orders/${widget.order['id']}/discount', {'expectedRev': _rev, 'type': 'NONE', 'value': '0', 'confirm': true}), 'Confirmed: no discount.');
  Future<void> _request() => _run(() => ref.read(apiProvider).post('/orders/${widget.order['id']}/discount/request', {'expectedRev': _rev, 'type': _rtype, 'value': _rvalue.text.trim(), if (_rreason.text.trim().isNotEmpty) 'reason': _rreason.text.trim()}), 'Discount request sent to the administrator.');
  Future<void> _decide(bool approve) async {
    final id = (widget.order['pendingDiscountRequest'] as Map?)?['id'];
    if (id == null) return;
    setState(() { _busy = true; _error = null; });
    try {
      final r = await ref.read(apiProvider).post('/orders/discount-requests/$id/decide', {'approve': approve, if (_dnote.text.trim().isNotEmpty) 'note': _dnote.text.trim()}) as Json;
      if (mounted) { r['result'] == 'STALE' ? notify(context, 'The order changed after this request, so it was closed. Ask for the discount again.', error: true) : notify(context, approve ? 'Discount approved.' : 'Discount request rejected.'); }
      widget.onChanged();
    } catch (e) { if (mounted) setState(() => _error = failureText(e)); widget.onChanged(); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _sync() => _run(() => ref.read(apiProvider).post('/orders/${widget.order['id']}/sync-invoice', {'expectedRev': _rev}), 'Invoice draft synchronised with the order.');
  String _defaultText(Json o) => o['defaultDiscountType'] == 'PERCENT' ? '${double.tryParse('${o['defaultDiscountValue']}')?.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}%' : money(o['defaultDiscountValue']);
  List<Widget> _discountSection(Json o, bool confirmed, Map<String, dynamic>? pending) {
    final admin = canDo(ref, 'discount:approve'), last = (o['lastDiscountDecision'] as Map?)?.cast<String, dynamic>();
    const muted = TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5);
    return [
      if (confirmed && !admin) Text('Discount confirmed${(o['internal'] as Map?)?['confirmedByName'] != null ? ' by ${(o['internal'] as Map)['confirmedByName']}' : ''}. Only an administrator can change it.', key: const Key('discount-locked'), style: muted),
      if (pending != null) ...[
        Text('Discount request${pending['requestedByName'] != null ? ' from ${pending['requestedByName']}' : ''}: ${pending['discountType'] == 'PERCENT' ? '${double.tryParse('${pending['discountValue']}')?.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}%' : 'fixed'} · ${money(pending['requestedAmount'])}${pending['reason'] != null ? ' · “${pending['reason']}”' : ''}. ${admin ? 'Nothing is applied to the bill until you decide.' : 'Waiting for the administrator. Nothing is applied to the bill until it is approved.'}', key: const Key('discount-pending'), style: const TextStyle(fontWeight: FontWeight.w600)),
        if (admin) ...[
          const SizedBox(height: 8), TextField(controller: _dnote, maxLength: 300, maxLines: 2, onChanged: (_) => setState(() {}), decoration: deco('Note (required to reject)', optional: true)),
          ActionRow([actionButton('Approve discount', _busy ? null : () => _decide(true), icon: Icons.check, primary: true, busy: _busy), actionButton('Reject discount', (_busy || _dnote.text.trim().length < 3) ? null : () => _decide(false), icon: Icons.block, danger: true)]),
        ],
      ]
      else if (admin) ...[
        const Text('One discount for the whole bill: a percentage or a fixed rupee amount. The server calculates it from the prepared goods.', style: muted),
        const SizedBox(height: 8),
        ChoiceRow(options: const [('NONE', 'No discount'), ('PERCENT', 'Percent (%)'), ('FIXED', 'Fixed (₹)')], value: _type, onChanged: (v) => setState(() => _type = v ?? 'NONE')),
        if (_type != 'NONE') ...[
          const SizedBox(height: 8), TextField(controller: _value, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))], onChanged: (_) => setState(() {}), decoration: deco(_type == 'PERCENT' ? 'Discount percent' : 'Discount amount (₹)')),
          const SizedBox(height: 8), TextField(controller: _reason, maxLength: 300, maxLines: 2, decoration: deco('Reason (internal: never shown to customers or salesmen)', optional: true)),
        ],
        if (!confirmed) const Text('Confirm the discount (or “no discount”) to continue. Changing the quantities later clears this confirmation.', style: muted),
        const SizedBox(height: 8),
        ActionRow([actionButton(confirmed ? 'Update discount' : 'Confirm discount', (_busy || (_type != 'NONE' && _value.text.trim().isEmpty)) ? null : _discount, icon: Icons.percent, primary: !confirmed, busy: _busy)]),
      ]
      else if (!confirmed) ...[
        if (last?['status'] == 'REJECTED') Text('The last discount request was rejected${last?['decisionNote'] != null ? ': ${last?['decisionNote']}' : '.'}', key: const Key('discount-rejected'), style: const TextStyle(color: InaivoColors.brick)),
        const Text("Office staff cannot set a discount. Apply the customer's standing discount, or ask the administrator to approve a different one.", style: muted),
        const SizedBox(height: 8),
        if (o['defaultDiscountType'] != null) ActionRow([actionButton("Apply the customer's default discount (${_defaultText(o)})", _busy ? null : _applyDefault, icon: Icons.percent, primary: true, busy: _busy)])
        else ActionRow([actionButton('Confirm: no discount', _busy ? null : _noDiscount, icon: Icons.check, primary: true, busy: _busy)]),
        const SizedBox(height: 12), const Text('Need a different discount?', style: TextStyle(fontWeight: FontWeight.w700)), const SizedBox(height: 6),
        ChoiceRow(options: const [('PERCENT', 'Percent (%)'), ('FIXED', 'Fixed (₹)')], value: _rtype, onChanged: (v) => setState(() => _rtype = v ?? 'PERCENT')),
        const SizedBox(height: 8), TextField(controller: _rvalue, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))], onChanged: (_) => setState(() {}), decoration: deco(_rtype == 'PERCENT' ? 'Requested percent' : 'Requested amount (₹)')),
        const SizedBox(height: 8), TextField(controller: _rreason, maxLength: 300, maxLines: 2, decoration: deco('Why (the administrator sees this)', optional: true)),
        ActionRow([actionButton('Request discount approval', (_busy || (double.tryParse(_rvalue.text.trim()) ?? 0) <= 0) ? null : _request, icon: Icons.send_outlined, busy: _busy)]),
      ],
    ];
  }
  @override
  Widget build(BuildContext context) {
    final o = widget.order, status = o['preparationStatus'] as String?, inv = (o['invoice'] as Map?)?.cast<String, dynamic>(), confirmed = o['discountConfirmed'] == true, pending = (o['pendingDiscountRequest'] as Map?)?.cast<String, dynamic>();
    if (status == null) {
      return Padding(padding: const EdgeInsets.only(top: 16), child: SectionCard(title: 'Order preparation', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Check what can really be supplied, set the quantities, add one overall discount, then generate the invoice.', style: TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 10),
        ActionRow([actionButton('Start preparation', _start, icon: Icons.check, primary: true, busy: _busy)]),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      ])));
    }
    final inputs = status == 'IN_PREPARATION' || _editing;
    final over = _items.where((i) => _pcs(i) > n(i['quantityPieces'])).firstOrNull;
    final total = _items.fold<int>(0, (t, i) => t + _pcs(i));
    final mismatch = o['invoiceMismatch'];
    return Padding(padding: const EdgeInsets.only(top: 16), child: SectionCard(title: 'Order preparation', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(inputs ? 'Set the prepared quantity for each line (never more than ordered), then confirm.' : 'Quantities confirmed.', style: const TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 8),
      for (final i in _items) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w600)), Text('Ordered ${describeQty(n(i['quantityPieces']), (i['casePieces'] as num?)?.toInt())}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))])),
        SizedBox(width: 110, child: inputs
          ? TextField(controller: _qty['${i['id']}'], keyboardType: TextInputType.number, textAlign: TextAlign.right, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: deco('Prepared'), onChanged: (_) => setState(() {}))
          : Text(describeQty(n(i['preparedPieces'] ?? i['quantityPieces']), (i['casePieces'] as num?)?.toInt()), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700))),
      ])),
      if (inputs) ...[
        const SizedBox(height: 8),
        ActionRow([actionButton('Save quantities', (_busy || over != null || total < 1) ? null : _save, icon: Icons.save_outlined), actionButton('Confirm quantities', (_busy || over != null || total < 1) ? null : _confirmQty, icon: Icons.check, primary: true, busy: _busy)]),
        if (over != null) Text('${s(over['productName'])}: at most ${over['quantityPieces']} pieces were ordered.', style: const TextStyle(color: InaivoColors.brick)),
        if (over == null && total < 1) const Text('Prepare at least one piece, or reject or cancel the order.', style: TextStyle(color: InaivoColors.brick)),
      ],
      if (status == 'PREPARED' && !_editing && inv?['status'] != 'ISSUED') Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerLeft, child: actionButton('Change quantities', () => setState(() => _editing = true), icon: Icons.edit_outlined))),
      if (status == 'PREPARED' && !_editing) ...[
        const Divider(height: 24),
        const Text('Overall bill discount', style: TextStyle(fontWeight: FontWeight.w700)),
        ..._discountSection(o, confirmed, pending),
        if (confirmed && inv == null && pending == null) Padding(padding: const EdgeInsets.only(top: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ActionRow([actionButton('Issue invoice', _issue, icon: Icons.description_outlined, primary: true, busy: _busy)]),
          const Text('Creates the invoice from the prepared quantities and the approved discount and issues it in one step. An issued invoice cannot be edited.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))])),
      ],
      if (inv != null && inv['status'] == 'ISSUED') Padding(padding: const EdgeInsets.only(top: 12), child: Text('Invoice issued · ${inv['invoiceNumber']}', style: const TextStyle(fontWeight: FontWeight.w700))),
      if (inv != null && inv['status'] == 'DRAFT') Padding(padding: const EdgeInsets.only(top: 12), child: mismatch != null
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('The invoice draft no longer matches this order ($mismatch).', style: const TextStyle(color: InaivoColors.brick)), const SizedBox(height: 6),
            ActionRow([actionButton('Synchronise invoice', (_busy || !confirmed) ? null : _sync, icon: Icons.sync, busy: _busy)]), if (!confirmed) const Text('Confirm the quantities and the discount first.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))])
        : const Text('Invoice draft is ready. Open it from the invoice chip above to review and issue it.', style: TextStyle(color: InaivoColors.inkMuted))),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
    ])));
  }
}

const kMinSearch = 2, kSearchLimit = 25;
/// "CUS-0001 · Ravi · Salem · 9000000001" (the customer ID comes first when the server sends one).
String _who(Json c) => [if (c['customerCode'] != null && '${c['customerCode']}'.isNotEmpty) '${c['customerCode']}', s(c['ownerName']), s(c['city']), s(c['phone'])].join(' · ');
const kSearchDebounce = Duration(milliseconds: 300);
const _orderForTitle = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .6, color: InaivoColors.forest);
Widget _shopBadge(Json c) {
  final name = s(c['shopName']).trim();
  return CircleAvatar(radius: 19, backgroundColor: InaivoColors.forest, child: Text((name.length > 2 ? name.substring(0, 2) : name).toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)));
}

/// Type-ahead customer search for placing an order on someone's behalf. The server searches shop name, owner and phone; this asks only after a pause in typing and at least [kMinSearch] characters.
class CustomerSearchField extends ConsumerStatefulWidget {
  final Json? selected; final ValueChanged<Json?> onChanged;
  const CustomerSearchField({super.key, required this.selected, required this.onChanged});
  @override ConsumerState<CustomerSearchField> createState() => _CustomerSearchFieldState();
}
class _CustomerSearchFieldState extends ConsumerState<CustomerSearchField> {
  final _text = TextEditingController(); Timer? _timer; String _term = ''; List<Json>? _rows; Object? _error; bool _loading = false; int _seq = 0;
  @override void dispose() { _timer?.cancel(); _text.dispose(); super.dispose(); }
  void _typed(String v) {
    _timer?.cancel();
    final t = v.trim();
    if (t.length < kMinSearch) { _seq++; setState(() { _term = ''; _rows = null; _error = null; _loading = false; }); return; }
    setState(() { _loading = true; _error = null; });                         // "Searching…" shows during the pause as well
    _timer = Timer(kSearchDebounce, () => _search(t));
  }
  Future<void> _search(String t) async {
    final mine = ++_seq;
    try {
      final r = await ref.read(apiProvider).list('/orders/customer-picker', query: {'search': t, 'limit': '$kSearchLimit'});
      if (mounted && mine == _seq) setState(() { _term = t; _rows = r; _loading = false; });   // a late answer for older text is dropped
    } catch (e) { if (mounted && mine == _seq) setState(() { _term = t; _error = e; _loading = false; }); }
  }
  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    if (sel != null) {
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.forest, width: 2)),
        child: ListTileTheme(data: const ListTileThemeData(contentPadding: EdgeInsets.zero), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('ORDER FOR', style: _orderForTitle),
          ListTile(key: const Key('picked-customer'), leading: _shopBadge(sel), title: Text(s(sel['shopName']), style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(_who(sel)),
            trailing: TextButton(onPressed: () { _text.clear(); setState(() { _rows = null; _term = ''; _error = null; _loading = false; }); widget.onChanged(null); }, child: const Text('Change'))),
        ])),
      );
    }
    final long = _text.text.trim().length >= kMinSearch, rows = _rows ?? const <Json>[];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('ORDER FOR', style: _orderForTitle),
      const SizedBox(height: 8),
      TextField(key: const Key('customer-search'), controller: _text, onChanged: _typed, style: const TextStyle(fontSize: 15),
        decoration: const InputDecoration(prefixIcon: Icon(Icons.storefront_outlined), hintText: 'Shop name, owner, phone or ID',
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12)), borderSide: BorderSide(color: InaivoColors.forest, width: 1.5)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12)), borderSide: BorderSide(color: InaivoColors.forest, width: 2)))),
      const SizedBox(height: 6),
      if (!long) Text('Type at least $kMinSearch characters of the customer ID, shop name, owner or phone number.', key: const Key('customer-search-hint'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))
      else if (_loading) const Row(children: [SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 8), Text('Searching…')])
      else if (_error != null) Row(children: [Expanded(child: Text(failureText(_error!), style: const TextStyle(color: InaivoColors.brick))), TextButton(onPressed: () { setState(() { _loading = true; _error = null; }); _search(_text.text.trim()); }, child: const Text('Retry'))])
      else if (_rows != null && rows.isEmpty) Text('No customer matches “$_term”. Check the spelling or try the phone number.', style: const TextStyle(color: InaivoColors.inkMuted))
      else if (_rows != null) Card(margin: EdgeInsets.zero, child: Column(children: [
        for (final c in rows) ListTile(dense: true, leading: _shopBadge(c), title: Text(s(c['shopName']), style: const TextStyle(fontWeight: FontWeight.w600)), subtitle: Text(_who(c)), onTap: () => widget.onChanged(c)),
        if (rows.length >= kSearchLimit) const Padding(padding: EdgeInsets.all(8), child: Text('Showing the first $kSearchLimit. Type more to narrow the list.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
      ])),
    ]));
  }
}

/// E1: an approved order is read-only. What is left: issue its invoice, or (before any invoice) cancel it and place a corrected copy.
class ApprovedOrderCard extends ConsumerStatefulWidget {
  final Json order; final VoidCallback onChanged;
  const ApprovedOrderCard({super.key, required this.order, required this.onChanged});
  @override ConsumerState<ApprovedOrderCard> createState() => _ApprovedOrderState();
}
class _ApprovedOrderState extends ConsumerState<ApprovedOrderCard> {
  final _key = newKey();
  String? _busy;

  Future<void> _issue() async {
    setState(() => _busy = 'issue');
    try {
      await ref.read(apiProvider).postWith('/orders/${widget.order['id']}/issue-invoice', {'expectedRev': widget.order['billingRev'] ?? 0}, headers: {'Idempotency-Key': _key});
      if (mounted) notify(context, 'Invoice issued.');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = null); widget.onChanged(); }
  }

  Future<void> _replace() async {
    final reason = await reasonDialog(context, title: 'Cancel and replace this order?', label: 'Reason', min: 3, confirm: 'Cancel and replace', danger: true,
        body: '${widget.order['orderNumber']} is cancelled and its kept stock released. A copy is created waiting for approval, where you can correct it.');
    if (reason == null || !mounted) return;
    try {
      final next = await ref.read(apiProvider).postWith('/orders/${widget.order['id']}/replace', {'reason': reason}) as Json;
      widget.onChanged();
      if (mounted) { notify(context, 'Order cancelled. ${next['orderNumber']} is waiting for approval.'); context.go('/orders/${next['id']}'); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); widget.onChanged(); }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order, inv = o['invoice'] as Map?;
    return SectionCard(title: 'Approved order', subtitle: 'Products, quantities, discount and totals are locked. To correct something, cancel it and place a replacement.', child: ActionRow([
      if (inv == null && const ['CONFIRMED', 'PARTIALLY_DELIVERED', 'DELIVERED'].contains(o['status'])) actionButton('Issue invoice', _issue, icon: Icons.description_outlined, primary: true, busy: _busy == 'issue'),
      if (inv != null) actionButton(inv['status'] == 'ISSUED' ? 'Invoice ${inv['invoiceNumber']}' : 'Invoice draft', () => context.go('/invoices/${inv['id']}'), icon: Icons.description_outlined),
      if (inv == null && o['status'] == 'CONFIRMED' && '${o['fulfilledPieces']}' == '0') actionButton('Cancel and replace', _replace, icon: Icons.swap_horiz),
    ]));
  }
}
