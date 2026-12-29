import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../reports/report_pdf.dart';
import '../shell/app_shell.dart' show agencyProvider;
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
        Text(label, style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)),
        Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: InaivoColors.lineStrong)), child: Row(children: [
          IconButton(key: Key('minus-$keyName'), visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove, size: 18), onPressed: value > 0 ? () => onChanged(value - 1) : null),
          Expanded(child: _NumberBox(key: Key(keyName), value: value, onChanged: onChanged)),
          IconButton(key: Key('plus-$keyName'), visualDensity: VisualDensity.compact, icon: const Icon(Icons.add, size: 18), onPressed: () => onChanged(value + 1)),
        ])),
      ]));

  Widget _product(Json p) {
    final id = '${p['productId']}', per = n(p['piecesPerCase']), available = n(p['available']), pieces = _pieces[id] ?? 0;
    final cases = per > 0 ? pieces ~/ per : 0, loose = per > 0 ? pieces % per : pieces;
    return Container(key: ValueKey('sell-$id'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12),
        decoration: _box(border: pieces > 0 ? InaivoColors.forest : InaivoColors.line),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(s(p['name']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 2),
          Text('Available ${describeQty(available, per)}', style: const TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w700, fontSize: 13)),
          Text(p['casePrice'] == null ? 'No approved price' : '${_money(p['casePrice'])} per case', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          if (p['casePrice'] != null) ...[
            const SizedBox(height: 8),
            Row(children: [
              _stepper('cases-$id', 'Cases', cases, (v) => _set(id, v * per + loose, available)),
              const SizedBox(width: 10),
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
    return PageScaffold(refreshable: false, title: 'New line bill', subtitle: 'Only the extra stock on your vehicle can be sold here',
        actions: [TextButton.icon(onPressed: () => context.go('/my-stock'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
        child: FutureBuilder<Json>(future: _setup, builder: (c, snap) {
          if (snap.connectionState != ConnectionState.done) return const LoadingPanel();
          if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _setup = null));
          final products = rows(snap.data!['products']), shops = rows(snap.data!['shops']);
          final shown = products.where((p) => '${p['name']}'.toLowerCase().contains(_search.toLowerCase())).toList();
          final picked = mixedSplit([for (final p in products) if ((_pieces['${p['productId']}'] ?? 0) > 0) (_pieces['${p['productId']}']!, _per(p['piecesPerCase']))]);
          final ready = (_cash || _shop != null) && _pieces.isNotEmpty && !_busy;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('1. Customer', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 8),
            Material(color: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: InaivoColors.line)), child: ListTile(
              key: const Key('pick-shop'), leading: Icon(_cash ? Icons.payments_outlined : Icons.storefront_outlined, color: InaivoColors.forest), trailing: const Icon(Icons.chevron_right),
              title: Text(_cash ? 'Cash customer' : s(_shop?['shopName'], 'Select the shop'), style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(_cash ? 'New buyer, full payment' : _shop == null ? 'All shops, or cash customer' : '${s(_shop!['city'], '')} · Outstanding ${_money(_shop!['outstanding'])}'),
              onTap: () => _pickShop(shops))),
            if (_cash) ...[
              const SizedBox(height: 10),
              TextField(key: const Key('buyer-name'), controller: _name, maxLength: 120, decoration: deco('Name (optional)')),
              TextField(key: const Key('buyer-mobile'), controller: _mobile, maxLength: 15, keyboardType: TextInputType.phone, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+]'))], decoration: deco('Mobile number (optional)')),
            ],
            const SizedBox(height: 16),
            const Text('2. Products', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 8),
            if (products.isEmpty) const EmptyState(title: 'No extra stock', body: 'Extra stock loaded onto your vehicle appears here.', icon: Icons.inventory_2_outlined)
            else ...[
              if (products.length > 5) Padding(padding: const EdgeInsets.only(bottom: 10), child: SearchField(hint: 'Search products', onChanged: (v) => setState(() => _search = v))),
              for (final p in shown) _product(p),
            ],
            const SizedBox(height: 6),
            if (_pieces.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Selected: ${mixedText(picked.cases, picked.loose, picked.total)}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
            FilledButton.icon(key: const Key('review-bill'), style: FilledButton.styleFrom(minimumSize: const Size(0, 52)), onPressed: ready ? _review : null,
                icon: const Icon(Icons.receipt_long_outlined), label: Text(_busy ? 'Please wait…' : 'Review bill')),
          ]);
        }));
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
    final ok = paid >= 0 && paid <= total && (_mode == 'CREDIT' || paid > 0);
    final roundOff = q['subtotal'] == null ? 0.0 : total - (_d(q['subtotal']) - discount);
    Receipt receipt() {
      final a = receiptAgency(widget.agency), balance = total - (paid < 0 ? 0 : paid);
      return Receipt(agency: a.name, agencyLines: a.lines, phone: widget.phone.isEmpty ? null : widget.phone, date: DateFormat('d MMM y, h:mm a').format(_ist(DateTime.now().toIso8601String())), customer: widget.shopName,
          items: receiptItems(rows(q['lines'])), total: rupees(total),
          sums: [('Subtotal', _money(q['subtotal'])), if (discount > 0) (lineDiscountText(q), '- ${rupees(discount)}'), if (roundOff.abs() >= .005) ('Round off', rupees(roundOff))],
          money: [('Received', rupees(paid < 0 ? 0 : paid)), ('Balance', rupees(balance))], mode: _mode == 'CREDIT' ? 'Credit' : _mode == 'UPI' ? 'UPI' : 'Cash');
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
              ChoiceChip(key: Key('pay-${m.$1}'), label: Text(m.$2), selected: _mode == m.$1, onSelected: (_) => setState(() => _mode = m.$1)),
          ]),
          const SizedBox(height: 10),
          if (_mode == 'CREDIT') Text('No money now. ${rupees(total)} goes to this shop\'s outstanding.', style: const TextStyle(fontWeight: FontWeight.w600))
          else if (widget.cash) Text('Full amount ${rupees(total)} to be received now.', style: const TextStyle(fontWeight: FontWeight.w600))
          else ...[
            TextField(key: const Key('pay-amount'), controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: deco('Amount received now'), onChanged: (_) => setState(() {})),
            const SizedBox(height: 6),
            Text(paid > total ? 'This is more than the bill total.' : paid >= 0 && paid < total ? 'Balance ${rupees(total - paid)} goes to outstanding.' : 'Paid in full.',
                style: TextStyle(color: paid > total ? InaivoColors.brick : InaivoColors.inkMuted, fontSize: 13)),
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
  return switch (d['paymentStatus']) { 'CONFIRMED' => '$method · verified', 'REJECTED' => '$method · removed', _ => '$method · waiting for office check' };
}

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
      money: [('Received', _money(d['paid'])), ('Balance', _money(d['credit']))], mode: _d(d['paid']) <= 0 ? 'Credit' : d['method'] == 'UPI' ? 'UPI' : 'Cash');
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
          reportBox('Payment', [('Received', _money(d['paid']), false), ('Balance', _money(d['credit']), true), ('Mode', _paymentText(d), false)]),
        ]),
      ]);
}

class LineBillScreen extends ConsumerStatefulWidget {
  final String id;
  const LineBillScreen(this.id, {super.key});
  @override
  ConsumerState<LineBillScreen> createState() => _LineBillState();
}

class _LineBillState extends ConsumerState<LineBillScreen> {
  Future<Json>? _f;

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
    return PageScaffold(refreshable: false, title: 'Line sale bill', actions: [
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
          _row('Payment', _paymentText(d)),
        ])),
        const SizedBox(height: 10),
        FilledButton.icon(key: const Key('print-receipt'), style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), icon: const Icon(Icons.print), label: const Text('Print receipt'),
            onPressed: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => ReceiptPreviewScreen(savedReceipt(d))))),
        const SizedBox(height: 10),
        SheetButtons(fileName: '${d['saleNumber']}.pdf', build: (agency) => buildLineBillSheet(d, agency: agency)),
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
  /// On screens where line sales are only one part (Daily closing, a vehicle's day), say nothing on a day without any.
  final bool hideWhenEmpty;
  final EdgeInsets padding;
  const LineSalesDay({super.key, this.vehicleId, this.date, this.showBills = true, this.hideWhenEmpty = false, this.padding = EdgeInsets.zero});
  @override
  ConsumerState<LineSalesDay> createState() => _LineSalesDayState();
}

class _LineSalesDayState extends ConsumerState<LineSalesDay> {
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
      final cases = mixedSplit([for (final p in products) (n(p['pieces']), _per(p['piecesPerCase']))]);
      return Padding(padding: widget.padding, child: Column(key: const Key('line-sales-day'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(padding: const EdgeInsets.all(14), decoration: _box(), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _row('Line sales${widget.date == null ? ' today' : ''}', _money(t['total']), strong: true),
          Text('${n(t['bills'])} ${n(t['bills']) == 1 ? 'bill' : 'bills'} · ${mixedText(cases.cases, cases.loose, cases.total)} sold${n(t['cancelled']) > 0 ? ' · ${n(t['cancelled'])} cancelled' : ''}',
              style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
          const Divider(height: 18),
          _row('Cash', _money(t['cash'])),
          _row('UPI', _money(t['upi'])),
          _row('Credit (outstanding)', _money(t['credit'])),
        ])),
        if (widget.showBills) ...[
          const SizedBox(height: 10),
          if (sales.isEmpty) const Text('No line sale on this day.', style: TextStyle(color: InaivoColors.inkMuted)),
          for (final x in sales) Padding(padding: const EdgeInsets.only(bottom: 8), child: Material(color: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: InaivoColors.line)),
            child: ListTile(key: ValueKey('line-${x['id']}'), onTap: () => context.push('/line-bill/${x['id']}'),
              title: Text('${s(x['saleNumber'])} · ${s(x['buyerName'] ?? x['shopName'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${s(x['salesmanName'])} · ${x['cancelled'] == true ? 'Cancelled' : _paymentText(x)}'),
              trailing: Text(_money(x['total']), style: TextStyle(fontWeight: FontWeight.w800, decoration: x['cancelled'] == true ? TextDecoration.lineThrough : null))))),
        ],
      ]));
    });
  }
}
