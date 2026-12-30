import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import '../share/document_share.dart';
import '../payments/pay_rules.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../requests/request_ui.dart';
import '../common/qty.dart';
import '../reports/report_pdf.dart';
import '../shell/app_shell.dart' show agencyProvider;
import 'my_stock_views.dart';
import 'line_receipt.dart';
import 'vehicle_sheets.dart';

/// Line sales: the salesman bills the extra stock on his vehicle on the spot. The server owns every price, discount, total and stock figure; this screen only asks.
double _d(Object? v) => double.tryParse('${v ?? ''}') ?? 0;
String _money(Object? v) => receiptMoney(v);
int? _per(Object? v) => v == null ? null : n(v);

String lineDiscountText(Json d) {
  final amount = _d(d['discount']);
  if (amount <= 0) return 'No discount applied';
  final value = _d(d['discountValue']);
  return d['discountType'] == 'PERCENT' ? 'Shop discount ${value == value.roundToDouble() ? value.toInt() : value}%' : 'Shop discount';
}

Widget _row(String label, String value, {bool strong = false, Color? color}) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
      Expanded(child: Text(label, style: TextStyle(color: strong ? null : InaivoColors.inkMuted, fontWeight: strong ? FontWeight.w800 : null, fontSize: strong ? 16 : 14))),
      Text(value, style: TextStyle(fontWeight: FontWeight.w800, fontSize: strong ? 20 : 14, color: color)),
    ]));

BoxDecoration _box({Color border = InaivoColors.line}) => BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: border));

// ------------------------------------------------------------------------------------------------ new bill
class LineSaleScreen extends ConsumerStatefulWidget {
  final String? vehicleId;
  const LineSaleScreen({super.key, this.vehicleId});
  @override
  ConsumerState<LineSaleScreen> createState() => _LineSaleState();
}

class _LineSaleState extends ConsumerState<LineSaleScreen> {
  Future<Json>? _setup;
  Json? _shop; // null with _cash = true is the cash customer
  bool _cash = false;
  final _name = TextEditingController(), _mobile = TextEditingController();
  final Map<String, int> _pieces = {};
  String _search = '';
  bool _busy = false;
  final String _key = newKey();

  Future<Json> _load() => ref.read(apiProvider).map('/line-sales/setup', query: {'vehicleId': widget.vehicleId});

  @override
  void dispose() {
    _name.dispose();
    _mobile.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _base => {
        'vehicleId': widget.vehicleId,
        'customerId': _cash ? null : _shop?['id'],
        'items': [for (final e in _pieces.entries) if (e.value > 0) {'productId': e.key, 'pieces': e.value}],
      };

  void _set(String id, int pieces, int available) => setState(() {
        final v = pieces.clamp(0, available);
        if (v == 0) {
          _pieces.remove(id);
        } else {
          _pieces[id] = v;
        }
      });

  Future<void> _pickShop(List<Json> shops) async {
    final picked = await showModalBottomSheet<Object>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _ShopPicker(shops));
    if (picked == null || !mounted) return;
    setState(() {
      _cash = picked == 'CASH';
      _shop = picked == 'CASH' ? null : (picked as Map).cast<String, dynamic>();
    });
  }

  Future<void> _review() async {
    final mobile = _mobile.text.trim();
    if (_cash && mobile.isNotEmpty && !RegExp(r'^[0-9+]{8,15}$').hasMatch(mobile)) {
      notify(context, 'Enter a valid mobile number, or leave it empty.', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final quote = (await ref.read(apiProvider).post('/line-sales/quote', _base) as Map).cast<String, dynamic>();
      if (!mounted) return;
      Map<String, dynamic>? agency;
      try { agency = await ref.read(agencyProvider.future); } catch (_) {/* the preview still opens */}
      if (!mounted) return;
      final pay = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true,
          builder: (_) => _Review(quote: quote, shopName: _cash ? 'Cash customer' : '${_shop!['shopName']}', cash: _cash, agency: agency, phone: _cash ? _mobile.text.trim() : '${_shop!['phone'] ?? ''}'));
      if (pay == null || !mounted) return;
      final body = {..._base, ...pay, 'expectedTotal': quote['total'], if (_cash && _name.text.trim().isNotEmpty) 'buyerName': _name.text.trim(), if (_cash && mobile.isNotEmpty) 'buyerMobile': mobile};
      final bill = (await ref.read(apiProvider).postWith('/line-sales', body, headers: {'Idempotency-Key': _key}) as Map).cast<String, dynamic>();
      if (!mounted) return;
      notify(context, 'Bill ${bill['saleNumber']} made');
      context.go('/line-bill/${bill['id']}');
    } catch (e) {
      if (mounted) {
        notify(context, failureText(e), error: true);
        setState(() => _setup = null); // stock or price may have moved: read them again
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _stepper(String keyName, String label, int value, ValueChanged<int> onChanged) => Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: InaivoColors.inkMuted)),
        const SizedBox(height: 4),
        Container(decoration: BoxDecoration(color: value > 0 ? InaivoColors.forestTint : const Color(0xFFF6F7F2), borderRadius: BorderRadius.circular(14), border: Border.all(color: value > 0 ? InaivoColors.forest : const Color(0xFFE6E8DE))), child: Row(children: [
          IconButton(key: Key('minus-$keyName'), icon: const Icon(Icons.remove, size: 20), color: InaivoColors.forest, onPressed: value > 0 ? () => onChanged(value - 1) : null),
          Expanded(child: _NumberBox(key: Key(keyName), value: value, onChanged: onChanged)),
          IconButton(key: Key('plus-$keyName'), icon: const Icon(Icons.add, size: 20), color: InaivoColors.forest, onPressed: () => onChanged(value + 1)),
        ])),
      ]));

  Widget _tag(String text, {bool strong = false}) => Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(color: strong ? InaivoColors.forestTint : const Color(0xFFF1F2EC), borderRadius: BorderRadius.circular(8)),
      child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: strong ? InaivoColors.forest : InaivoColors.ink)));

  Widget _product(Json p) {
    final id = '${p['productId']}', per = n(p['piecesPerCase']), available = n(p['available']), pieces = _pieces[id] ?? 0;
    final cases = per > 0 ? pieces ~/ per : 0, loose = per > 0 ? pieces % per : pieces;
    return Container(key: ValueKey('sell-$id'), margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: pieces > 0 ? InaivoColors.forest : Colors.transparent, width: 1.6),
            boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 12, offset: Offset(0, 4))]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(s(p['name']), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17))),
            if (pieces > 0) const Icon(Icons.check_circle, color: InaivoColors.forest, size: 22),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (per > 0) _tag('$per pieces per case', strong: true),
            _tag(p['casePrice'] == null ? 'No approved price' : '${_money(p['casePrice'])} per case', strong: true),
          ]),
          const SizedBox(height: 6),
          Text('Available ${describeQty(available, per)}', style: const TextStyle(color: InaivoColors.inkMuted, fontWeight: FontWeight.w600, fontSize: 13)),
          if (p['casePrice'] != null) ...[
            const SizedBox(height: 10),
            Row(children: [
              _stepper('cases-$id', 'Cases', cases, (v) => _set(id, v * per + loose, available)),
              const SizedBox(width: 12),
              _stepper('loose-$id', 'Pieces', loose, (v) => _set(id, cases * per + v, available)),
            ]),
          ],
        ]));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.vehicleId == null || !canDo(ref, 'sale:line')) {
      return const PageScaffold(title: 'New line bill', child: EmptyState(title: 'Not allowed', body: 'Line sales are made by a salesman from My stock.', icon: Icons.lock_outline));
    }
    _setup ??= _load();
    final chosen = _cash || _shop != null;
    return SoftInputs(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 24), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RequestHero(icon: Icons.receipt_long_outlined, title: 'New line bill', detail: 'Only the extra stock on your vehicle can be sold here',
            done: (chosen ? 1 : 0) + (_pieces.isNotEmpty ? 1 : 0), total: 2, onClose: () => context.go('/my-stock')),
        const SizedBox(height: 14),
        FutureBuilder<Json>(future: _setup, builder: (c, snap) {
          if (snap.connectionState != ConnectionState.done) return const LoadingPanel();
          if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _setup = null));
          final products = rows(snap.data!['products']), shops = rows(snap.data!['shops']);
          final shown = products.where((p) => '${p['name']}'.toLowerCase().contains(_search.toLowerCase())).toList();
          final picked = mixedSplit([for (final p in products) if ((_pieces['${p['productId']}'] ?? 0) > 0) (_pieces['${p['productId']}']!, _per(p['piecesPerCase']))]);
          final ready = chosen && _pieces.isNotEmpty && !_busy;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            StepCard(icon: Icons.person_outline, title: '1. Customer', done: chosen, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SizedBox(height: 8),
              Material(color: chosen ? InaivoColors.forestTint : const Color(0xFFF6F7F2), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Color(0xFFE6E8DE))), child: ListTile(
                key: const Key('pick-shop'), leading: Icon(_cash ? Icons.payments_outlined : Icons.storefront_outlined, color: InaivoColors.forest), trailing: const Icon(Icons.chevron_right),
                title: Text(_cash ? 'Cash customer' : s(_shop?['shopName'], 'Select the shop'), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(_cash ? 'New buyer, full payment' : _shop == null ? 'All shops, or cash customer' : '${s(_shop!['city'], '')} · Outstanding ${_money(_shop!['outstanding'])}'),
                onTap: () => _pickShop(shops))),
              if (_cash) ...[
                const SizedBox(height: 12),
                TextField(key: const Key('buyer-name'), controller: _name, maxLength: 120, textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Name (optional)', prefixIcon: Icon(Icons.badge_outlined), counterText: '')),
                const SizedBox(height: 10),
                TextField(key: const Key('buyer-mobile'), controller: _mobile, maxLength: 15, keyboardType: TextInputType.phone, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+]'))],
                    decoration: const InputDecoration(labelText: 'Mobile number (optional)', prefixIcon: Icon(Icons.phone_outlined), counterText: '')),
              ],
            ])),
            const SizedBox(height: 18),
            const Text('2. Products', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
            const SizedBox(height: 10),
            if (products.isEmpty) const EmptyState(title: 'No extra stock', body: 'Extra stock loaded onto your vehicle appears here.', icon: Icons.inventory_2_outlined)
            else ...[
              if (products.length > 5) Padding(padding: const EdgeInsets.only(bottom: 12), child: SearchField(hint: 'Search products', onChanged: (v) => setState(() => _search = v))),
              for (final p in shown) _product(p),
            ],
            const SizedBox(height: 6),
            if (_pieces.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('Selected: ${mixedText(picked.cases, picked.loose, picked.total)}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
            FilledButton.icon(key: const Key('review-bill'), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))), onPressed: ready ? _review : null,
                icon: const Icon(Icons.receipt_long_outlined), label: Text(_busy ? 'Please wait…' : 'Review bill')),
          ]);
        }),
      ])))));
  }
}

/// A whole number the salesman can type; it follows the stepper buttons and the stock limit.
class _NumberBox extends StatefulWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const _NumberBox({super.key, required this.value, required this.onChanged});
  @override
  State<_NumberBox> createState() => _NumberBoxState();
}

class _NumberBoxState extends State<_NumberBox> {
  late final _c = TextEditingController(text: '${widget.value}');
  @override
  void didUpdateWidget(_NumberBox old) {
    super.didUpdateWidget(old);
    if ((int.tryParse(_c.text) ?? 0) != widget.value) _c.value = TextEditingValue(text: '${widget.value}', selection: TextSelection.collapsed(offset: '${widget.value}'.length));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(controller: _c, textAlign: TextAlign.center, keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
      decoration: const InputDecoration(border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, isDense: true, filled: false, contentPadding: EdgeInsets.symmetric(vertical: 8)),
      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
      onTap: () => _c.selection = TextSelection(baseOffset: 0, extentOffset: _c.text.length),
      onChanged: (t) => widget.onChanged(int.tryParse(t) ?? 0));
}

class _ShopPicker extends StatefulWidget {
  final List<Json> shops;
  const _ShopPicker(this.shops);
  @override
  State<_ShopPicker> createState() => _ShopPickerState();
}

class _ShopPickerState extends State<_ShopPicker> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final shown = widget.shops.where((x) => '${x['shopName']} ${x['ownerName']} ${x['city']} ${x['phone']}'.toLowerCase().contains(q)).toList();
    return Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom), child: SizedBox(height: MediaQuery.sizeOf(context).height * .78, child: Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: SearchField(hint: 'Search shop, owner or mobile', onChanged: (v) => setState(() => _q = v))),
      ListTile(key: const Key('cash-customer'), tileColor: InaivoColors.forestTint, leading: const Icon(Icons.payments_outlined, color: InaivoColors.forest),
          title: const Text('Cash customer', style: TextStyle(fontWeight: FontWeight.w800)), subtitle: const Text('New person, not in the shop list'), onTap: () => Navigator.pop(context, 'CASH')),
      Expanded(child: shown.isEmpty ? const Center(child: Text('No shop matches.')) : ListView.builder(itemCount: shown.length, itemBuilder: (c, i) {
        final x = shown[i], owed = _d(x['outstanding']);
        return ListTile(key: ValueKey('shop-${x['id']}'), title: Text(s(x['shopName'])), subtitle: Text('${s(x['ownerName'], '')} · ${s(x['city'], '')}'),
            trailing: owed > 0 ? Text('Due ${rupees(owed)}', style: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w700, fontSize: 12.5)) : null, onTap: () => Navigator.pop(context, x));
      })),
    ])));
  }
}

/// The last look before the bill is made: items, discount, total and how much is received now.
class _Review extends StatefulWidget {
  final Json quote;
  final String shopName;
  final bool cash;
  final Map<String, dynamic>? agency;
  final String phone;
  const _Review({required this.quote, required this.shopName, required this.cash, this.agency, this.phone = ''});
  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  String _mode = 'CASH';
  late final _amount = TextEditingController(text: _plain(_d(widget.quote['total'])));
  final _ref = TextEditingController();
  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  String? _capped;
  void _cap(double total) => _capped = _mode == 'CREDIT' ? null : capNonCash(_amount, _mode, Payable(thisDue: (total * 100).round()));
  @override
  void dispose() {
    _amount.dispose();
    _ref.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.quote, total = _d(q['total']), discount = _d(q['discount']);
    final paid = _mode == 'CREDIT' ? 0.0 : widget.cash ? total : (double.tryParse(_amount.text.trim()) ?? -1);
    final mayExtra = _mode == 'CASH' && !widget.cash;   // a shop with an account: no change, so the extra stays with the shop
    final ok = paid >= 0 && (paid <= total || mayExtra) && (_mode == 'CREDIT' || paid > 0);
    final roundOff = q['subtotal'] == null ? 0.0 : total - (_d(q['subtotal']) - discount);
    Receipt receipt() {
      final a = receiptAgency(widget.agency), got = paid < 0 ? 0.0 : paid, balance = got > total ? 0.0 : total - got;
      return Receipt(agency: a.name, agencyLines: a.lines, phone: widget.phone.isEmpty ? null : widget.phone, date: DateFormat('d MMM y, h:mm a').format(_ist(DateTime.now().toIso8601String())), customer: widget.shopName,
          items: receiptItems(rows(q['lines'])), total: rupees(total),
          sums: [('Subtotal', _money(q['subtotal'])), if (discount > 0) (lineDiscountText(q), '- ${rupees(discount)}'), if (roundOff.abs() >= .005) ('Round off', rupees(roundOff))],
          money: [('Received', rupees(got)), ('Balance', rupees(balance)), if (got > total) ('Extra paid', rupees(got - total))], mode: _mode == 'CREDIT' ? 'Credit' : _mode == 'UPI' ? 'UPI' : 'Cash');
    }
    return Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom), child: ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), children: [
          Text(widget.shopName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: 8),
          for (final l in rows(q['lines'])) Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s(l['name']), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${describeQty(n(l['pieces']), _per(l['piecesPerCase']))} · ${_money(l['casePrice'])} per case', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
            ])),
            Text(_money(l['amount']), style: const TextStyle(fontWeight: FontWeight.w700)),
          ])),
          const Divider(height: 18),
          _row('Subtotal', _money(q['subtotal'])),
          _row(lineDiscountText(q), discount > 0 ? '− ${rupees(discount)}' : rupees(0), color: discount > 0 ? InaivoColors.forest : null),
          if (roundOff.abs() >= .005) _row('Round off', rupees(roundOff)),
          _row('Total', rupees(total), strong: true),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            for (final m in [('CASH', 'Cash'), ('UPI', 'UPI'), if (!widget.cash) ('CREDIT', 'Credit')])
              ChoiceChip(key: Key('pay-${m.$1}'), label: Text(m.$2), selected: _mode == m.$1, onSelected: (_) => setState(() { _mode = m.$1; _cap(total); })),
          ]),
          const SizedBox(height: 10),
          if (_mode == 'CREDIT') Text('No money now. ${rupees(total)} goes to this shop\'s outstanding.', style: const TextStyle(fontWeight: FontWeight.w600))
          else if (widget.cash) Text('Full amount ${rupees(total)} to be received now.', style: const TextStyle(fontWeight: FontWeight.w600))
          else ...[
            TextField(key: const Key('pay-amount'), controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: deco('Amount received now'), onChanged: (_) => setState(() => _cap(total))),
            const SizedBox(height: 6),
            Text(_capped ?? (paid > total ? '${rupees(paid - total)} extra: clears old bills first, the rest stays in the shop wallet.'
                    : paid >= 0 && paid < total ? 'Balance ${rupees(total - paid)} goes to outstanding.' : 'Paid in full.'), key: const Key('pay-note'),
                style: TextStyle(color: _capped != null ? InaivoColors.brick : paid > total ? InaivoColors.forest : InaivoColors.inkMuted, fontSize: 13, fontWeight: paid > total || _capped != null ? FontWeight.w700 : null)),
          ],
          if (_mode == 'UPI') ...[const SizedBox(height: 8), TextField(controller: _ref, maxLength: 40, decoration: deco('UPI transaction ID (optional)'))],
          const SizedBox(height: 14),
          OutlinedButton.icon(key: const Key('preview-receipt'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), icon: const Icon(Icons.receipt_long_outlined), label: const Text('Preview bill receipt'),
              onPressed: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => ReceiptPreviewScreen(receipt())))),
          const SizedBox(height: 8),
          FilledButton.icon(key: const Key('confirm-bill'), style: FilledButton.styleFrom(minimumSize: const Size(0, 52)), icon: const Icon(Icons.check),
              label: const Text('Confirm and make bill'),
              onPressed: ok ? () => Navigator.pop(context, <String, dynamic>{'paid': paid, if (paid > 0) 'method': _mode, if (_mode == 'UPI' && _ref.text.trim().isNotEmpty) 'reference': _ref.text.trim()}) : null),
        ])));
  }
}

// ------------------------------------------------------------------------------------------------ one bill
String _paymentText(Json d) {
  if (_d(d['paid']) <= 0) return 'Credit';
  final method = d['method'] == 'UPI' ? 'UPI' : 'Cash';
  return switch (d['paymentStatus']) { 'CONFIRMED' => '$method · verified', 'REJECTED' => '$method · removed', _ => method == 'UPI' ? 'UPI · check needed' : 'Cash · received' };
}

/// Only a UPI payment waits for someone to look at the bank; cash is counted when the day is closed.
bool upiToCheck(Map d) => d['cancelled'] != true && d['method'] == 'UPI' && _d(d['paid']) > 0 && d['paymentStatus'] == 'PENDING';

DateTime _ist(Object? v) => (DateTime.tryParse('${v ?? ''}') ?? DateTime.now()).toUtc().add(const Duration(hours: 5, minutes: 30));

/// The roll receipt of a bill that has been made.
Receipt savedReceipt(Json d) {
  final a = receiptAgency((d['agency'] as Map?)?.cast<String, dynamic>()), discount = _d(d['discount']);
  final phone = '${(d['buyer'] as Map?)?['phone'] ?? d['buyerMobile'] ?? ''}'.trim();
  return Receipt(agency: a.name, agencyLines: a.lines, phone: phone.isEmpty ? null : phone, number: '${d['saleNumber']}', date: DateFormat('d MMM y, h:mm a').format(_ist(d['createdAt'])),
      customer: [d['shopName'], d['buyerName']].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
      who: [if (d['salesmanName'] != null) 'Salesman: ${d['salesmanName']}', if (d['registrationNumber'] != null) 'Vehicle: ${d['registrationNumber']}'],
      items: receiptItems(rows(d['items'])), total: _money(d['total']), cancelled: d['cancelled'] == true,
      sums: [('Subtotal', _money(d['subtotal'])), if (discount > 0) (lineDiscountText(d), '- ${rupees(discount)}'), if (_d(d['roundOff']) != 0) ('Round off', _money(d['roundOff']))],
      money: [('Received', _money(d['paid'])), ('Balance', _money(d['credit'])), if (_d(d['extra']) > 0) ('Extra paid', _money(d['extra']))], mode: _d(d['paid']) <= 0 ? 'Credit' : d['method'] == 'UPI' ? 'UPI' : 'Cash');
}

Future<Uint8List> buildLineBillSheet(Json d, {required String agency}) {
  final buyer = (d['buyer'] as Map?)?.cast<String, dynamic>() ?? {};
  final discount = _d(d['discount']);
  final who = [d['shopName'], buyer['owner_name'], buyer['phone']].where((x) => x != null && '$x'.isNotEmpty).join(' · ');
  return reportDocument(agency: agency, title: d['cancelled'] == true ? 'Line sale bill (CANCELLED)' : 'Line sale bill', period: '${d['saleNumber']} · ${DateFormat('d MMM y, h:mm a').format(_ist(d['createdAt']))}', build: () => [
        pw.Text('Billed to: $who', style: const pw.TextStyle(fontSize: 9)),
        pw.Text('Salesman: ${s(d['salesmanName'])}    Vehicle: ${s(d['registrationNumber'])}', style: const pw.TextStyle(fontSize: 9)),
        pw.SizedBox(height: 8),
        reportTable(['Product', 'Quantity', 'Rate per case', 'Amount'], [
          for (final i in rows(d['items'])) [s(i['name']), describeQty(n(i['pieces']), _per(i['piecesPerCase'])), _money(i['casePrice']), _money(i['amount'])]
        ], [3, 1.8, 1.3, 1.3], size: 9),
        pw.SizedBox(height: 8),
        reportBoxes([
          reportBox('Total', [('Subtotal', _money(d['subtotal']), false), (lineDiscountText(d), discount > 0 ? '- ${rupees(discount)}' : rupees(0), false), if (_d(d['roundOff']) != 0) ('Round off', _money(d['roundOff']), false), ('Bill total', _money(d['total']), true)]),
          reportBox('Payment', [('Received', _money(d['paid']), false), ('Balance', _money(d['credit']), true), if (_d(d['extra']) > 0) ('Extra paid', _money(d['extra']), false), ('Mode', _paymentText(d), false)]),
        ]),
      ]);
}

class LineBillScreen extends ConsumerStatefulWidget {
  final String id;
  const LineBillScreen(this.id, {super.key});
  @override
  ConsumerState<LineBillScreen> createState() => _LineBillState();
}

class _LineBillState extends ConsumerState<LineBillScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await ref.read(apiProvider).map('/line-sales/${widget.id}');
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  Future<Json>? _f;

  bool _checking = false;

  Future<void> _settle(Json d, bool arrived) async {
    String? why;
    if (!arrived) {
      why = await reasonDialog(context, title: 'Money not received?', label: 'What did you find?', min: 3, confirm: 'Mark not received', danger: true, body: 'The bill stays. The payment is removed and the shop still owes the amount.');
      if (why == null || !mounted) return;
    } else if (await confirmDialog(context, title: 'Acknowledge ${_money(d['paid'])}?', body: 'Do this only after you see this UPI money in the bank or UPI app.', confirm: 'Acknowledge') != true) {
      return;
    }
    if (!mounted) return;
    setState(() => _checking = true);
    try {
      await ref.read(apiProvider).post('/payments/${d['paymentId']}/${arrived ? 'verify' : 'reject'}', {if (why != null) 'reason': why});
      if (mounted) notify(context, arrived ? 'Payment acknowledged.' : 'Marked as not received.');
    } catch (e) {
      if (mounted) notify(context, failureText(e), error: true);
    }
    if (mounted) setState(() { _checking = false; _f = null; });
  }

  Widget _upiCheck(Json d) => Container(key: const Key('upi-check'), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: const Color(0xFFFFF7E6), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFE5B454), width: 1.5)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [const Icon(Icons.qr_code_2, color: Color(0xFF8A5A00)), const SizedBox(width: 8), Expanded(child: Text('Check this UPI payment · ${_money(d['paid'])}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5)))]),
      const SizedBox(height: 6),
      const Text('Open your bank or UPI app and see that the money arrived. Then acknowledge it.', style: TextStyle(fontSize: 13, color: InaivoColors.inkMuted)),
      const SizedBox(height: 10),
      FilledButton.icon(key: const Key('upi-ack'), style: FilledButton.styleFrom(minimumSize: const Size(0, 48)), onPressed: _checking ? null : () => _settle(d, true), icon: const Icon(Icons.verified_outlined), label: const Text('Acknowledge')),
      const SizedBox(height: 8),
      OutlinedButton.icon(key: const Key('upi-reject'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), foregroundColor: InaivoColors.brick), onPressed: _checking ? null : () => _settle(d, false), icon: const Icon(Icons.close), label: const Text('Not received')),
    ]));

  Future<void> _cancel() async {
    final reason = await showDialog<String>(context: context, builder: (_) => const _CancelDialog());
    if (reason == null || !mounted) return;
    try {
      await ref.read(apiProvider).post('/line-sales/${widget.id}/cancel', {'reason': reason});
      if (mounted) notify(context, 'Bill cancelled. The stock is back on your vehicle.');
    } catch (e) {
      if (mounted) notify(context, failureText(e), error: true);
    }
    if (mounted) setState(() => _f = null);
  }

  @override
  Widget build(BuildContext context) {
    _f ??= ref.read(apiProvider).map('/line-sales/${widget.id}');
    final seller = canDo(ref, 'sale:line');
    return PageScaffold(title: 'Line sale bill', actions: [
      TextButton.icon(onPressed: () => context.go(seller ? '/my-stock' : '/closing'), icon: const Icon(Icons.arrow_back), label: Text(seller ? 'My stock' : 'Daily closing')),
    ], child: FutureBuilder<Json>(future: _f, builder: (c, snap) {
      if (snap.connectionState != ConnectionState.done) return const LoadingPanel();
      if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _f = null));
      final d = snap.data!, cancelled = d['cancelled'] == true, discount = _d(d['discount']);
      final today = DateUtils.isSameDay(_ist(d['createdAt']), _ist(DateTime.now().toIso8601String()));
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(padding: const EdgeInsets.all(14), decoration: _box(border: cancelled ? InaivoColors.brick : InaivoColors.line), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text(s(d['saleNumber']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))), StatusChip(cancelled ? 'Cancelled' : 'Line sale', tone: cancelled ? Tone.wait : Tone.good)]),
          Text(dateText(d['createdAt'], time: true), style: const TextStyle(color: InaivoColors.inkMuted)),
          const SizedBox(height: 6),
          Text(s(d['shopName']), style: const TextStyle(fontWeight: FontWeight.w700)),
          if (d['buyerName'] != null || d['buyerMobile'] != null) Text([d['buyerName'], d['buyerMobile']].whereType<Object>().join(' · ')),
          if (cancelled) Text('Reason: ${s(d['cancelReason'])}', style: const TextStyle(color: InaivoColors.brick)),
        ])),
        const SizedBox(height: 10),
        Container(padding: const EdgeInsets.all(14), decoration: _box(), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final i in rows(d['items'])) Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s(i['name']), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${describeQty(n(i['pieces']), _per(i['piecesPerCase']))} · ${_money(i['casePrice'])} per case', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
            ])),
            Text(_money(i['amount']), style: const TextStyle(fontWeight: FontWeight.w700)),
          ])),
          const Divider(height: 18),
          _row('Subtotal', _money(d['subtotal'])),
          _row(lineDiscountText(d), discount > 0 ? '− ${rupees(discount)}' : rupees(0)),
          if (_d(d['roundOff']) != 0) _row('Round off', _money(d['roundOff'])),
          _row('Total', _money(d['total']), strong: true),
          _row('Received', _money(d['paid'])),
          _row('Balance', _money(d['credit']), color: _d(d['credit']) > 0 ? InaivoColors.brick : null),
          if (_d(d['extra']) > 0) _row('Extra paid (old bills / shop wallet)', _money(d['extra']), color: InaivoColors.forest),
          _row('Payment', _paymentText(d)),
        ])),
        if (upiToCheck(d) && canDo(ref, 'payment:verify') && d['paymentId'] != null) ...[const SizedBox(height: 10), _upiCheck(d)],
        const SizedBox(height: 10),
        FilledButton.icon(key: const Key('print-receipt'), style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), icon: const Icon(Icons.print), label: const Text('Print receipt'),
            onPressed: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => ReceiptPreviewScreen(savedReceipt(d))))),
        const SizedBox(height: 10),
        SheetButtons(fileName: '${d['saleNumber']}.pdf', build: (agency) => buildLineBillSheet(d, agency: agency),
            customer: cancelled ? null : (company) => ShareTarget(phone: savedReceipt(d).phone, kind: 'bill', company: company)),
        if (seller) ...[
          const SizedBox(height: 10),
          FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 48)), icon: const Icon(Icons.add), label: const Text('New line bill'), onPressed: () => context.go('/line-sale?vehicle=${d['vehicleId']}')),
          if (!cancelled && today) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(key: const Key('cancel-bill'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), foregroundColor: InaivoColors.brick), icon: const Icon(Icons.cancel_outlined), label: const Text('Cancel this bill'), onPressed: _cancel),
          ],
        ],
      ]);
    }));
  }
}

class _CancelDialog extends StatefulWidget {
  const _CancelDialog();
  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final _c = TextEditingController();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Cancel this bill?'),
        content: TextField(controller: _c, maxLength: 300, autofocus: true, decoration: deco('Reason'), onChanged: (_) => setState(() {})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep bill')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: _c.text.trim().length < 3 ? null : () => Navigator.pop(context, _c.text.trim()), child: const Text('Cancel bill')),
        ],
      );
}

// ------------------------------------------------------------------------------------------------ one day's line sales
/// Totals and bills of one day: used by the salesman's "My sales" tab, Daily closing and Taken vs returned.
class LineSalesDay extends ConsumerStatefulWidget {
  final String? vehicleId;
  final String? date; // null = today
  final bool showBills;
  /// A vehicle's day already shows the value and quantity above: only the split into cash, UPI and credit is new there.
  final bool compact;
  /// On screens where line sales are only one part (Daily closing, a vehicle's day), say nothing on a day without any.
  final bool hideWhenEmpty;
  final EdgeInsets padding;
  const LineSalesDay({super.key, this.vehicleId, this.date, this.showBills = true, this.compact = false, this.hideWhenEmpty = false, this.padding = EdgeInsets.zero});
  @override
  ConsumerState<LineSalesDay> createState() => _LineSalesDayState();
}

class _LineSalesDayState extends ConsumerState<LineSalesDay> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await ref.read(apiProvider).map('/line-sales', query: {if (widget.date != null) 'date': widget.date, if (widget.vehicleId != null) 'vehicleId': widget.vehicleId});
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  Future<Json>? _f;
  @override
  void didUpdateWidget(LineSalesDay old) {
    super.didUpdateWidget(old);
    if (old.vehicleId != widget.vehicleId || old.date != widget.date) _f = null;
  }

  @override
  Widget build(BuildContext context) {
    _f ??= ref.read(apiProvider).map('/line-sales', query: {if (widget.date != null) 'date': widget.date, if (widget.vehicleId != null) 'vehicleId': widget.vehicleId});
    return FutureBuilder<Json>(future: _f, builder: (c, snap) {
      if (snap.connectionState != ConnectionState.done) return const LoadingPanel();
      if (snap.hasError) {
        final failure = ApiFailure.from(snap.error!);
        // a server that has no line sales yet: show nothing instead of an error on a page that works
        if (failure.code == kServerMissingFeatureCode || failure.code == 'NOT_FOUND' || failure.code == 'NOT_AVAILABLE') return const SizedBox.shrink();
        return ErrorPanel(snap.error!, onRetry: () => setState(() => _f = null));
      }
      final t = (snap.data!['totals'] as Map?)?.cast<String, dynamic>() ?? {}, sales = rows(snap.data!['sales']), products = rows(snap.data!['products']);
      if (widget.hideWhenEmpty && sales.isEmpty) return const SizedBox.shrink();
      final check = sales.where(upiToCheck).toList(), ordered = [...check, ...sales.where((x) => !upiToCheck(x))];
      final checkSum = check.fold<double>(0, (a, x) => a + _d(x['paid']));
      final cases = mixedSplit([for (final p in products) (n(p['pieces']), _per(p['piecesPerCase']))]);
      return Padding(padding: widget.padding, child: Column(key: const Key('line-sales-day'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.compact) SectionCard(key: const Key('line-sales-split'), title: 'Line sales · ${n(t['bills'])} ${n(t['bills']) == 1 ? 'bill' : 'bills'}${n(t['cancelled']) > 0 ? ' · ${n(t['cancelled'])} cancelled' : ''}',
          child: Row(children: [for (final (label, value) in [('Cash', t['cash']), ('UPI', t['upi']), ('Credit', t['credit'])]) Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)), Text(_money(value), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))]))]))
        else LineSalesHero(
          title: 'Line sales${widget.date == null ? ' today' : ''}', total: _money(t['total']),
          detail: '${n(t['bills'])} ${n(t['bills']) == 1 ? 'bill' : 'bills'} · ${mixedText(cases.cases, cases.loose, cases.total)} sold${n(t['cancelled']) > 0 ? ' · ${n(t['cancelled'])} cancelled' : ''}',
          cash: _money(t['cash']), upi: _money(t['upi']), credit: _money(t['credit'])),
        if (widget.showBills) ...[
          const SizedBox(height: 10),
          if (check.isNotEmpty && canDo(ref, 'payment:verify')) Container(key: const Key('upi-waiting'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFFFFF7E6), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE5B454))),
            child: Row(children: [const Icon(Icons.notification_important_outlined, color: Color(0xFF8A5A00)), const SizedBox(width: 10), Expanded(child: Text('${check.length} UPI ${check.length == 1 ? 'payment' : 'payments'} to check · ${rupees(checkSum)}. Tap the bill below.', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)))])),
          if (sales.isEmpty) const QuietEmpty('No line sale on this day.'),
          for (final x in ordered) Padding(padding: const EdgeInsets.only(bottom: 10), child: LineBillCard(
              key: ValueKey('line-${x['id']}'), onTap: () async { await context.push('/line-bill/${x['id']}'); if (mounted) setState(() => _f = null); },
              shop: s(x['buyerName'] ?? x['shopName']), number: s(x['saleNumber']), who: s(x['salesmanName']), total: _money(x['total']), cancelled: x['cancelled'] == true,
              status: x['cancelled'] == true ? 'Cancelled' : _paymentText(x),
              tone: x['cancelled'] == true || x['paymentStatus'] == 'REJECTED' ? Tone.bad : _d(x['paid']) <= 0 || upiToCheck(x) ? Tone.wait : Tone.good)),
        ],
      ]));
    });
  }
}
