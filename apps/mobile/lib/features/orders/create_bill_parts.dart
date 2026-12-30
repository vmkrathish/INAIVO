import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';

/// The server's view of the order being built (POST /orders/quote): products, quantity, subtotal, the default discount that applies and the final amount. Read-only.
/// Nothing is priced or discounted on the device: the request carries only products and quantities, and every figure shown is the server's. A figure the server does not send
/// (a role that may not see money) is simply not shown. Nobody types, changes, requests or approves a discount here.
class QuoteSummary extends ConsumerStatefulWidget {
  final List<Json> items; final String? customerId; final bool needsCustomer;
  /// Told when the server's answer for [sigOf] arrives, so a cart can show each row's server-calculated total next to its quantities.
  final void Function(String sig, Json quote)? onQuote;
  const QuoteSummary({super.key, required this.items, required this.customerId, required this.needsCustomer, this.onQuote});
  static String sigOf(String? customerId, bool needsCustomer, List<Json> items) => jsonEncode([customerId, needsCustomer, items]);
  @override ConsumerState<QuoteSummary> createState() => _QuoteSummaryState();
}
class _QuoteSummaryState extends ConsumerState<QuoteSummary> {
  Future<Json>? _f; String _sig = '';
  @override void initState() { super.initState(); _sync(); }
  @override void didUpdateWidget(covariant QuoteSummary old) { super.didUpdateWidget(old); _sync(); }
  void _sync() {
    final sig = QuoteSummary.sigOf(widget.customerId, widget.needsCustomer, widget.items);
    if (sig == _sig) return;
    _sig = sig;
    _f = (widget.needsCustomer || widget.items.isEmpty) ? null : ref.read(apiProvider).post('/orders/quote', {if (widget.customerId != null) 'customerId': widget.customerId, 'items': widget.items}).then((v) {
      final q = v as Json; if (mounted && _sig == sig) widget.onQuote?.call(sig, q); return q;
    });
  }
  static String _off(Map d) {
    if (d['type'] == 'PERCENT') { final v = double.tryParse('${d['value']}')?.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), ''); return '${v ?? ''}% default discount'; }
    return d['type'] == null && d['value'] == null ? 'Agency discount' : 'Default discount';   // a salesman receives the amount only, never the discount rule
  }
  @override
  Widget build(BuildContext context) {
    if (widget.needsCustomer) return const Text('Choose the customer to see the amounts.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5));
    if (_f == null) return const SizedBox.shrink();
    return FutureBuilder<Json>(future: _f, builder: (c, snap) {
      if (snap.hasError) return Text(failureText(snap.error!), key: const Key('quote-error'), style: const TextStyle(color: InaivoColors.brick));
      if (!snap.hasData) return const Row(children: [SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 8), Text('Pricing…')]);
      final q = snap.data!, d = (q['discount'] as Map?) ?? const {};
      Widget line(String a, String b, {Key? key, bool bold = false}) => Padding(key: key, padding: const EdgeInsets.symmetric(vertical: 2), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Flexible(child: Text(a)), const SizedBox(width: 12), Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500))]));   // a long product name wraps instead of overflowing a phone
      return Column(key: const Key('order-summary'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        line('Products', '${n(q['productCount'])}'), line('Total quantity', piecesText(n(q['totalPieces']))),
        for (final (i, l) in ((q['lines'] as List?) ?? const []).indexed) if (l is Map && l['lineTotal'] != null) line('${l['name']} · ${l['quantity']} × (${l['pieces']} pcs)', money(l['lineTotal']), key: Key('quote-line-total-$i')),
        if (q['subtotal'] != null) line('Subtotal', money(q['subtotal']), key: const Key('quote-subtotal')),
        if (d['state'] == 'DEFAULT_APPLIES' && d['amount'] != null) line(_off(d), '− ${money(d['amount'])}', key: const Key('quote-discount')) else if (q['subtotal'] != null) line('Discount', 'None', key: const Key('quote-discount')),
        if (q['finalAmount'] != null) line('Final amount', money(q['finalAmount']), key: const Key('quote-final'), bold: true),
        const SizedBox(height: 4),
        Text(n(q['unpricedLines']) > 0 ? 'Some items have no price yet. The agency confirms the price when it confirms the order.' : 'Prices and any discount are worked out by the server and cannot be changed here.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      ]);
    });
  }
}

/// What the person sees after Submit Order: the order number and its SUBMITTED status. No invoice has been made and no stock has been moved.
class OrderSubmittedCard extends StatelessWidget {
  final Json order; final VoidCallback onAnother; final String anotherLabel; final bool myOrders;
  const OrderSubmittedCard({super.key, required this.order, required this.onAnother, this.anotherLabel = 'Create another', this.myOrders = false});
  @override
  Widget build(BuildContext context) => SectionCard(title: 'Order submitted', child: Column(key: const Key('order-success'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(s(order['orderNumber']), key: const Key('order-number'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)), chip(order['status'] as String?),
      Text('Status: ${s(order['status'])}', key: const Key('order-status'), style: const TextStyle(color: InaivoColors.inkMuted)),
      if (order['shopName'] != null) Text(s(order['shopName']), style: const TextStyle(color: InaivoColors.inkMuted)),
      if (order['grandTotal'] != null) Text('Total ${money(order['payableAmount'] ?? order['grandTotal'])}', style: const TextStyle(fontWeight: FontWeight.w600))]),
    const SizedBox(height: 6),
    Text('${plural(n(order['lineCount']), 'item')} · ${mixedText(order['cases'], order['loosePieces'], order['pieces'])}. No invoice has been made and no stock has been moved. The agency reviews the order first.', style: const TextStyle(color: InaivoColors.inkMuted)),
    const SizedBox(height: 12),
    ActionRow([actionButton('View order', () => context.go('/orders/${order['id']}'), icon: Icons.receipt_long_outlined, primary: true), actionButton(anotherLabel, onAnother, icon: Icons.add), if (myOrders) actionButton('My Orders', () => context.go('/orders'), icon: Icons.list_alt_outlined)]),
  ]));
}
