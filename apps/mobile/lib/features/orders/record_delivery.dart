import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../inventory/stock_card.dart' show StockProductImage;
import '../invoices/pdf_actions.dart';
import '../payments/payment_rules.dart';
import '../payments/pay_rules.dart';
import '../payments/payment_screens.dart' show validUpiRef;

/// How the shop pays for this delivery. CREDIT records no money: the bill stays due.
const deliveryPayMethods = [('CASH', 'Cash', Icons.payments_outlined), ('UPI', 'UPI', Icons.qr_code_2), ('CREDIT', 'Credit', Icons.schedule)];

int _paise(Object? v) => ((double.tryParse('${v ?? ''}'.trim()) ?? 0) * 100).round();
String _amountText(int paise) => paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2);

/// Office records a delivery: what goes (godown to shop), the invoice, and the money received for it.
class RecordDeliveryPage extends ConsumerStatefulWidget {
  final Json order;
  const RecordDeliveryPage({super.key, required this.order});
  @override ConsumerState<RecordDeliveryPage> createState() => _RecordDeliveryState();
}

class _RecordDeliveryState extends ConsumerState<RecordDeliveryPage> {
  String? _method, _error, _capped; bool _busy = false;
  final _amount = TextEditingController(), _ref = TextEditingController();
  late final String _key = newKey(), _payKey = newKey();
  String? get _invoiceId => (widget.order['invoice'] as Map?)?['id'] as String?;
  late Future<Json>? _invoice = _loadInvoice();
  int _due = 0;
  Payable? _payable;
  Payable get _take => _payable ?? Payable(thisDue: _due);

  int _left(Json i) => n(i['preparedPieces'] ?? i['quantityPieces']) - n(i['fulfilledPieces']);   // delivery follows the prepared quantity once the order is prepared
  late final List<Json> _todo = rows(widget.order['items']).where((i) => _left(i) > 0).toList();

  Future<Json>? _loadInvoice() => _invoiceId == null ? null : ref.read(apiProvider).map('/invoices/$_invoiceId').then((inv) {
    if (mounted) setState(() => _due = _paise(inv['outstanding']));
    fetchPayable(ref.read(apiProvider), _invoiceId!).then((p) { if (mounted && p != null) setState(() { _payable = p; _capped = capNonCash(_amount, _method, p); }); });
    return inv;
  });

  @override void dispose() { _amount.dispose(); _ref.dispose(); super.dispose(); }

  bool get _money => canDo(ref, 'invoice:manage') && _invoiceId != null;
  bool get _paying => _method != null && _method != 'CREDIT';
  PaymentRules get _rules => ref.read(paymentRulesProvider).value ?? defaultPaymentRules;

  void _pick(String m) => setState(() {
    _method = m; _error = null; _capped = null;
    if (m != 'CREDIT') {
      if (_amount.text.isEmpty) _amount.text = _amountText(_due);
      _capped = capNonCash(_amount, m, _take);
    }
  });

  /// UPI never takes more than is owed; cash may (no change), and the extra is explained under the box.
  void _typed(String v) => setState(() {
    _error = null; _capped = capNonCash(_amount, _method, _take);
  });

  Future<void> _preview(Json inv) async {
    try {
      final pdf = ref.read(pdfActionsProvider);
      final bytes = await pdf.fetch(ref.read(apiProvider), _invoiceId!);
      if (mounted) await pdf.view(context, bytes, invoiceFileName(inv['invoiceNumber'] as String?));
    } catch (e) { if (mounted) setState(() => _error = failureText(e)); }
  }

  Future<void> _save() async {
    final lines = [for (final i in _todo) {'orderItemId': i['id'], 'pieces': _left(i)}];
    if (lines.isEmpty) { setState(() => _error = 'Everything on this order is already delivered.'); return; }
    final collect = _money && _due > 0;
    if (collect && _method == null) { setState(() => _error = 'Choose how the shop is paying.'); return; }
    if (collect && _paying && _paise(_amount.text) <= 0) { setState(() => _error = 'Enter the amount received, or choose Credit.'); return; }
    final refText = _ref.text.trim();
    if (collect && _method == 'UPI' && (refText.isEmpty ? _rules.upiReference : !validUpiRef(refText))) { setState(() => _error = 'Enter the UPI reference (6-40 letters or digits).'); return; }
    setState(() { _busy = true; _error = null; });
    final api = ref.read(apiProvider);
    try {
      await api.postWith('/orders/${widget.order['id']}/fulfil', {'source': 'GODOWN', 'lines': lines}, headers: {'Idempotency-Key': _key});
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); return; }
    var message = 'Delivery recorded. The delivery bill is on the order.';
    if (collect && _paying) {
      final amount = _amount.text.trim();
      try {
        await api.postWith('/invoices/$_invoiceId/payments', {'amount': amount, 'method': _method, if (refText.isNotEmpty) 'reference': refText}, headers: {'Idempotency-Key': _payKey});
        message = 'Delivery and payment of ${money(amount)} recorded.';
      } catch (e) { message = 'Delivery recorded, but the payment was NOT saved (${failureText(e)}). Add it from the invoice.'; }
    }
    if (mounted) { notify(context, message); Navigator.pop(context, true); }
  }

  Widget _section(String title, Widget child, {Widget? action}) => Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(height: 32, child: Row(children: [Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: InaivoColors.ink))), if (action != null) action])),
      const SizedBox(height: 8), child,
    ]));

  Widget _row(String label, String value, {bool bold = false}) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
    Expanded(child: Text(label, style: TextStyle(color: bold ? InaivoColors.ink : InaivoColors.inkMuted, fontWeight: bold ? FontWeight.w800 : FontWeight.w500))),
    Text(value, style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600, fontSize: bold ? 16 : 14)),
  ]));

  Widget _payTile((String, String, IconData) m) {
    final on = _method == m.$1, color = on ? Colors.white : InaivoColors.ink;
    return Semantics(selected: on, button: true, child: InkWell(key: Key('pay-${m.$1}'), borderRadius: BorderRadius.circular(10), onTap: _busy ? null : () => _pick(m.$1),
      child: Container(height: 58, decoration: BoxDecoration(color: on ? InaivoColors.forest : Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: on ? InaivoColors.forest : InaivoColors.line)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(m.$3, size: 19, color: color), const SizedBox(height: 3), Text(m.$2, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: color))]))));
  }

  Widget _payment(Json inv) {
    if (_due <= 0) return const Text('This bill is already paid in full.', style: TextStyle(fontWeight: FontWeight.w700, color: InaivoColors.forest));
    final got = _paying ? _paise(_amount.text) : 0, rest = _due - got;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [for (var x = 0; x < deliveryPayMethods.length; x++) ...[if (x > 0) const SizedBox(width: 8), Expanded(child: _payTile(deliveryPayMethods[x]))]]),
      if (_paying) ...[
        const SizedBox(height: 12),
        TextField(key: const Key('pay-amount'), controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: _typed,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))], style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17), decoration: deco('Amount received', prefix: '₹ ')),
        if (_capped != null) PayNote(_capped!, warn: true)
        else if (extraNote(_paise(_amount.text), _take) != null) PayNote(extraNote(_paise(_amount.text), _take)!),
        if (_method != 'CASH') ...[const SizedBox(height: 10), TextField(key: const Key('pay-ref'), controller: _ref, maxLength: 40, decoration: deco(_method == 'UPI' ? 'UPI reference' : 'Reference (optional)').copyWith(counterText: ''))],
      ],
      if (_method != null) Container(margin: const EdgeInsets.only(top: 10), padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: rest > 0 ? const Color(0xFFFFF4E0) : const Color(0xFFEDF4E8), borderRadius: BorderRadius.circular(10)),
        child: Text(rest <= 0 ? 'Fully paid' : got > 0 ? 'Part paid · ${money(_amountText(rest))} stays on credit' : 'On credit · ${money(_amountText(rest))} to be collected later',
          key: const Key('pay-result'), style: const TextStyle(fontWeight: FontWeight.w700))),
    ]);
  }

  Widget _product(Json i) => Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
    StockProductImage(productId: '${i['productId']}', name: s(i['productName']), size: 52), const SizedBox(width: 12),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w700)),
      if (i['casePieces'] != null) Text('1 case = ${i['casePieces']} pieces', style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
    ])),
    const SizedBox(width: 8),
    Text(describeQty(_left(i), (i['casePieces'] as num?)?.toInt()), key: Key('deliver-qty-${i['id']}'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
  ]));

  @override
  Widget build(BuildContext context) {
    final got = _paying ? _paise(_amount.text) : 0;
    return Scaffold(
      appBar: AppBar(centerTitle: false, titleSpacing: 0, backgroundColor: Colors.white, surfaceTintColor: Colors.white,
        title: const Text('Record delivery', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider(height: 1, color: InaivoColors.line))),
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620), child: Column(children: [
        Expanded(child: SingleChildScrollView(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 10), child: Text('${s(widget.order['orderNumber'])} · ${s(widget.order['shopName'], '')}', style: const TextStyle(color: InaivoColors.inkMuted))),
          _section('Goods: Godown → Shop', Column(key: const Key('from-GODOWN'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final i in _todo) _product(i)])),
          if (_invoice != null) FutureBuilder<Json>(future: _invoice, builder: (c, snap) {
            if (snap.hasError) return _section('Invoice', Column(children: [ErrorPanel(snap.error!), TextButton(onPressed: () => setState(() => _invoice = _loadInvoice()), child: const Text('Try again'))]));
            if (!snap.hasData) return const LoadingPanel();
            final inv = snap.data!;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _section('Invoice ${s(inv['invoiceNumber'], '')}', Column(children: [
                _row('Bill amount', money(inv['grandTotal'])), _row('Already paid', money(inv['paidTotal'] ?? 0)), _row('Balance on this bill', money(_amountText(_due)), bold: true),
              ]), action: TextButton.icon(key: const Key('invoice-preview'), onPressed: () => _preview(inv), style: TextButton.styleFrom(minimumSize: const Size(0, 32), visualDensity: VisualDensity.compact), icon: const Icon(Icons.visibility_outlined, size: 18), label: const Text('Preview'))),
              if (_money) _section('Payment', _payment(inv)),
            ]);
          }),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 2), child: Text('Record only after the goods are handed over. This cannot be undone here; a mistake is corrected with a return.', style: TextStyle(color: InaivoColors.brick, fontSize: 12.5))),
        ]))),
        Container(padding: const EdgeInsets.fromLTRB(16, 10, 16, 12), decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: InaivoColors.line))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, key: const Key('delivery-error'), style: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600))),
            FilledButton(key: const Key('delivery-save'), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))), onPressed: _busy ? null : _save,
              child: Text(_busy ? 'Saving…' : got > 0 ? 'Record delivery + ${money(_amountText(got))}' : 'Record delivery')),
          ])),
      ])))));
  }
}
