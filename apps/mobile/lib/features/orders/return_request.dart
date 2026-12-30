import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../inventory/stock_card.dart' show StockProductImage;

const returnReasons = ['Damaged', 'Leaking', 'Expired', 'Wrong product', 'Extra quantity', 'Other'];

/// Cases first, then loose pieces; pieces only when there is no case figure.
String returnQty(Map r) {
  if (r['cases'] == null) return piecesText(n(r['pieces']));
  final c = n(r['cases']), l = n(r['loosePieces']);
  return [if (c > 0 || l == 0) caseCountText(c), if (l > 0) piecesText(l)].join(' + ');
}

/// Asking for a return: pick the delivered order, say how much of each product, say why.
class NewReturnPage extends ConsumerStatefulWidget {
  final String? presetOrder;
  const NewReturnPage({super.key, this.presetOrder});
  @override ConsumerState<NewReturnPage> createState() => _NewReturnState();
}

class _NewReturnState extends ConsumerState<NewReturnPage> {
  String? _order, _why, _error, _capped; bool _busy = false;
  final _note = TextEditingController();
  final Map<String, TextEditingController> _cases = {}, _loose = {};
  Future<List<Json>>? _eligible; List<Json> _items = const [];
  late final Future<Json> _orders = ref.read(apiProvider).map('/orders', query: {'limit': 100});

  @override void initState() { super.initState(); if (widget.presetOrder != null) _load(widget.presetOrder!); }
  @override void dispose() { _note.dispose(); for (final c in [..._cases.values, ..._loose.values]) { c.dispose(); } super.dispose(); }

  void _load(String id) {
    _order = id; _items = const []; _error = null;
    for (final c in [..._cases.values, ..._loose.values]) { c.clear(); }
    _eligible = ref.read(apiProvider).list('/returns/eligible', query: {'orderId': id}).then((l) {
      final open = l.where((i) => n(i['eligiblePieces']) > 0).toList();
      if (mounted) setState(() => _items = open);
      return open;
    });
  }

  int? _per(Json i) => (i['casePieces'] as num?)?.toInt();
  TextEditingController _c(Map<String, TextEditingController> m, Json i) => m.putIfAbsent('${i['productId']}', TextEditingController.new);
  int? _total(Json i) => totalFor(_c(_cases, i).text, _c(_loose, i).text, _per(i));

  String get _summary {
    var products = 0, cases = 0, loose = 0;
    for (final i in _items) {
      final t = _total(i) ?? 0;
      if (t <= 0) continue;
      final q = splitPieces(t, _per(i));
      products++; cases += q.cases; loose += q.loose;
    }
    if (products == 0) return 'Nothing selected yet';
    return '$products ${products == 1 ? 'product' : 'products'} · ${[if (cases > 0) caseCountText(cases), if (loose > 0) piecesText(loose)].join(' + ')}';
  }

  Future<void> _send() async {
    final items = <Json>[];
    for (final i in _items) {
      final t = _total(i);
      if (t == null || t > n(i['eligiblePieces'])) { setState(() => _error = '${s(i['productName'])}: you can return at most ${describeQty(n(i['eligiblePieces']), _per(i))}.'); return; }
      if (t > 0) items.add({'productId': i['productId'], 'quantityPieces': t});
    }
    final note = _note.text.trim();
    if (items.isEmpty) { setState(() => _error = 'Enter how much you want to return.'); return; }
    if (_why == null) { setState(() => _error = 'Choose why you are returning these goods.'); return; }
    if (_why == 'Other' && note.length < 3) { setState(() => _error = 'Write the reason in the note box.'); return; }
    setState(() { _busy = true; _error = null; });
    final reason = _why == 'Other' ? note : [_why!, if (note.isNotEmpty) note].join(': ');
    try {
      final r = await ref.read(apiProvider).post('/returns', {'orderId': _order, 'reason': reason, 'items': items}) as Json;
      if (mounted) { notify(context, 'Return ${r['returnNumber']} requested'); Navigator.pop(context, true); }
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }

  /// One numbered step: a white box with its heading inside.
  Widget _section(String number, String title, Widget child, {Widget? action}) => Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(height: 32, child: Row(children: [
        Container(width: 24, height: 24, alignment: Alignment.center, decoration: BoxDecoration(color: const Color(0xFFE3EFDC), borderRadius: BorderRadius.circular(7)),
          child: Text(number, style: const TextStyle(color: InaivoColors.forest, fontSize: 13, fontWeight: FontWeight.w800))),
        const SizedBox(width: 10), Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: InaivoColors.ink))),
        if (action != null) action,
      ])),
      const SizedBox(height: 10), child,
    ]));

  Widget _orderCard(Json o) {
    final on = o['id'] == _order;
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: Semantics(selected: on, button: true, child: InkWell(key: Key('return-order-${o['id']}'), borderRadius: BorderRadius.circular(10),
      onTap: _busy ? null : () => setState(() { if (!on) _load('${o['id']}'); }),
      child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: on ? const Color(0xFFF2F7EE) : Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: on ? InaivoColors.forest : InaivoColors.line)),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(o['orderNumber']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: InaivoColors.ink)),
            const SizedBox(height: 2), Text('${dateText(o['orderDate'])} · ${returnQty(o)}', style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
          ])),
          const SizedBox(width: 8), Text(money(o['payableAmount'] ?? o['grandTotal']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
        ])))));
  }

  /// Puts a total back into the two boxes.
  void _set(Json i, int total) {
    final q = splitPieces(total, _per(i));
    setState(() { _c(_cases, i).text = q.cases > 0 ? '${q.cases}' : ''; _c(_loose, i).text = q.loose > 0 ? '${q.loose}' : ''; _error = null; });
  }

  /// More than what can be returned is replaced by the highest amount.
  void _typed(Json i) {
    final t = _total(i), max = n(i['eligiblePieces']);
    if (t != null && t <= max) { setState(() { _error = null; _capped = null; }); return; }
    final q = splitPieces(max, _per(i));
    void write(TextEditingController c, int v) { final x = v > 0 ? '$v' : ''; c.value = TextEditingValue(text: x, selection: TextSelection.collapsed(offset: x.length)); }
    setState(() { write(_c(_cases, i), q.cases); write(_c(_loose, i), q.loose); _error = null; _capped = '${i['productId']}'; });
  }

  /// One quantity: its name on top, then [-] number [+].
  Widget _entry(Json i, {required String label, required Map<String, TextEditingController> map, required String name, required int step}) {
    final c = _c(map, i), total = _total(i) ?? 0, max = n(i['eligiblePieces']);
    Widget button(IconData icon, String key, VoidCallback? tap) => SizedBox(width: 36, height: 44, child: IconButton(key: Key('$key-${i['productId']}'), onPressed: _busy ? null : tap, icon: Icon(icon, size: 18),
      color: InaivoColors.forest, disabledColor: InaivoColors.line, style: IconButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(36, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: const BorderSide(color: InaivoColors.line)))));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
      const SizedBox(height: 6),
      Row(children: [
        button(Icons.remove, '$name-less', total <= 0 ? null : () { _set(i, total > step ? total - step : 0); _capped = null; }),
        const SizedBox(width: 4),
        Expanded(child: TextField(key: Key('qty-$name'), controller: c, enabled: !_busy, textAlign: TextAlign.center, keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], onChanged: (_) => _typed(i),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          decoration: InputDecoration(isDense: true, hintText: '0', contentPadding: const EdgeInsets.symmetric(vertical: 12),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: InaivoColors.line)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: InaivoColors.forest, width: 1.6))))),
        const SizedBox(width: 4),
        button(Icons.add, '$name-more', total + step > max ? null : () { _set(i, total + step); _capped = null; }),
      ]),
    ]);
  }

  Widget _product(Json i) {
    final per = _per(i), t = _total(i) ?? 0;
    return Container(margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(12), decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: t > 0 ? InaivoColors.forest : InaivoColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          StockProductImage(productId: '${i['productId']}', name: s(i['productName']), size: 56), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
            const SizedBox(height: 3),
            if (per != null) Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2), decoration: BoxDecoration(color: const Color(0xFFE3EFDC), borderRadius: BorderRadius.circular(6)),
              child: Text('1 case = $per pieces', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: InaivoColors.forest))),
            const SizedBox(height: 3), Text('Can return ${describeQty(n(i['eligiblePieces']), per)}', style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
          ])),
          const SizedBox(width: 6),
          OutlinedButton(key: Key('return-all-${i['productId']}'), onPressed: _busy ? null : () { _set(i, n(i['eligiblePieces'])); _capped = null; }, style: OutlinedButton.styleFrom(minimumSize: const Size(0, 32), padding: const EdgeInsets.symmetric(horizontal: 12), visualDensity: VisualDensity.compact), child: const Text('All')),
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (per != null) ...[Expanded(child: _entry(i, label: 'Cases', map: _cases, name: 'cases', step: per)), const SizedBox(width: 10)],
          Expanded(child: _entry(i, label: per == null ? 'Pieces' : 'Loose pieces', map: _loose, name: 'loose', step: 1)),
        ]),
        if (_capped == '${i['productId']}') Padding(padding: const EdgeInsets.only(top: 8), child: Text('Changed to the highest you can return: ${describeQty(n(i['eligiblePieces']), per)}.', textAlign: TextAlign.center, style: const TextStyle(color: InaivoColors.brick, fontSize: 12.5, fontWeight: FontWeight.w600))),
      ]));
  }

  Widget _reason(String r) {
    final on = _why == r;
    return Semantics(selected: on, button: true, child: InkWell(borderRadius: BorderRadius.circular(10), onTap: _busy ? null : () => setState(() { _why = r; _error = null; }),
      child: Container(height: 44, alignment: Alignment.center, decoration: BoxDecoration(color: on ? InaivoColors.forest : Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: on ? InaivoColors.forest : InaivoColors.line)),
        child: Text(r, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: on ? Colors.white : InaivoColors.ink)))));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(centerTitle: false, titleSpacing: 0, backgroundColor: Colors.white, surfaceTintColor: Colors.white,
      title: const Text('Request a return', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider(height: 1, color: InaivoColors.line))),
    body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620), child: Column(children: [
      Expanded(child: SingleChildScrollView(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FutureBuilder<Json>(future: _orders, builder: (c, snap) {
          var list = rows(snap.data?['items']).where((o) => n(o['fulfilledPieces']) > 0 && o['orderType'] == 'CUSTOMER_ORDER').toList();
          final chosen = list.where((o) => o['id'] == _order).toList();
          if (chosen.isNotEmpty) list = chosen;
          return _section('1', 'Select order',
            snap.hasError ? ErrorPanel(snap.error!) : !snap.hasData ? const LoadingPanel()
              : list.isEmpty ? const EmptyState(title: 'No delivered orders', body: 'You can return goods after an order is delivered.', icon: Icons.inventory_2_outlined)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final o in list) _orderCard(o)]),
            action: chosen.isEmpty ? null : TextButton(onPressed: _busy ? null : () => setState(() { _order = null; _eligible = null; _items = const []; _error = null; }), style: TextButton.styleFrom(minimumSize: const Size(0, 32), visualDensity: VisualDensity.compact), child: const Text('Change')));
        }),
        if (_eligible != null) ...[
          _section('2', 'Return quantity', FutureBuilder<List<Json>>(future: _eligible, builder: (c, snap) {
            if (snap.hasError) return ErrorPanel(snap.error!);
            if (snap.connectionState != ConnectionState.done) return const LoadingPanel();
            if (snap.data!.isEmpty) return const EmptyState(title: 'Nothing to return', body: 'Everything delivered on this order has already been returned.', icon: Icons.undo);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final i in snap.data!) _product(i)]);
          })),
          if (_items.isNotEmpty) _section('3', 'Reason for return', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var x = 0; x < returnReasons.length; x += 2) Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(children: [
              Expanded(child: _reason(returnReasons[x])), const SizedBox(width: 8), Expanded(child: _reason(returnReasons[x + 1])),
            ])),
            const SizedBox(height: 2),
            TextField(key: const Key('return-note'), controller: _note, maxLength: 400, minLines: 2, maxLines: 4, decoration: deco(_why == 'Other' ? 'Write the reason' : 'Note (optional)').copyWith(counterText: '')),
          ])),
        ],
      ]))),
      if (_items.isNotEmpty) Container(padding: const EdgeInsets.fromLTRB(16, 10, 16, 12), decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: InaivoColors.line))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, key: const Key('return-error'), style: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600))),
          Row(children: [const Text('Returning', style: TextStyle(color: InaivoColors.inkMuted)), const SizedBox(width: 12),
            Expanded(child: Text(_summary, key: const Key('return-summary'), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800)))]),
          const SizedBox(height: 10),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))), onPressed: _busy ? null : _send, child: Text(_busy ? 'Sending…' : 'Send return request')),
        ])),
    ])))));
}
