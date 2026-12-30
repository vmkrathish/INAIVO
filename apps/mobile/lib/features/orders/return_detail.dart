import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/doc_header.dart';
import '../inventory/stock_card.dart' show StockProductImage;
import '../inventory/vehicle_sheets.dart' show SheetButtons;

const _disposeReasons = ['Damaged', 'Leaking', 'Expired', 'Wrong product'];

/// The reason without its note ("Damaged: two bottles" -> "Damaged").
String reasonKind(Object? reason) => '${reason ?? ''}'.split(':').first.trim();

/// What accepting does with the goods: RESTOCK (godown goes up), DAMAGED (disposed, godown unchanged), or null = staff decide.
String? acceptOutcome(Object? reason) {
  final k = reasonKind(reason);
  return k == 'Extra quantity' ? 'RESTOCK' : _disposeReasons.contains(k) ? 'DAMAGED' : null;
}

String _outcomeText(Object? o) => const {'RESTOCK': 'Added back to godown stock', 'DAMAGED': 'Disposed, not added to godown stock', 'REJECTED': 'Rejected', 'PENDING_INSPECTION': 'Waiting for inspection'}['$o'] ?? 'Waiting for the agency';

int? _per(Map i) => (i['casePieces'] as num?)?.toInt();
/// The pieces this line stands for: what was asked, or what was accepted once a decision is made.
num returnedPieces(Map i) {
  final decided = const ['RESTOCK', 'DAMAGED'].contains(i['outcome']);
  return n(decided ? i['approvedQuantityPieces'] ?? i['quantityPieces'] : i['quantityPieces']);
}

String returnedQty(Map i) => describeQty(returnedPieces(i).toInt(), _per(i));

/// Value of the goods on this return (rejected lines count nothing).
double returnValue(Iterable<Map> items) => items.where((i) => i['outcome'] != 'REJECTED').fold(0.0, (a, i) =>
    a + ((double.tryParse('${i['unitValue']}') ?? 0) * returnedPieces(i) * 100).round() / 100);

/// A4 return note: agency block, return details, the goods, the value and three signatures. It is the office's paper record.
Future<Uint8List> buildReturnNote(Map r, Map agency) async {
  final doc = pw.Document();
  const grey = PdfColors.grey700, line = PdfColors.grey500;
  final items = rows(r['items']);
  String plain(Object? v) => '${v ?? ''}'.replaceAll('·', '-');
  pw.Widget fact(String label, String value) => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 4), child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.SizedBox(width: 74, child: pw.Text(label, style: const pw.TextStyle(color: grey, fontSize: 9))),
    pw.Expanded(child: pw.Text(value, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)))]));
  pw.Widget box(String title, List<pw.Widget> children) => pw.Container(padding: const pw.EdgeInsets.all(8), decoration: pw.BoxDecoration(border: pw.Border.all(color: line, width: .7)),
    child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [pw.Text(title, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)), pw.SizedBox(height: 6), ...children]));
  pw.Widget step(String text, bool done) => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 4), child: pw.Row(children: [
    pw.Container(width: 9, height: 9, decoration: pw.BoxDecoration(color: done ? PdfColors.grey700 : null, border: pw.Border.all(width: .7))),
    pw.SizedBox(width: 6), pw.Text(text, style: const pw.TextStyle(fontSize: 10))]));
  final decided = const ['COMPLETED', 'REJECTED'].contains(r['status']);
  doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.all(36), build: (_) => [
    agencyHeader(agency, title: 'Return note'),
    pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Expanded(child: box('1. Return', [fact('Return no.', s(r['returnNumber'])), fact('Order', s(r['orderNumber'], '-')), fact('Requested', dateText(r['requestedAt'], time: true)), fact('Reason', plain(r['reason']))])),
      pw.SizedBox(width: 8),
      pw.Expanded(child: box('2. Shop', [fact('Shop', s(r['shopName'], '-')), fact('Decided by', r['reviewedByName'] == null ? 'Not yet' : '${r['reviewedByName']}, ${dateText(r['reviewedAt'], time: true)}'), if (r['reviewNote'] != null) fact('Office note', plain(r['reviewNote']))])),
    ]),
    pw.SizedBox(height: 12),
    pw.Text('3. Goods', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
    pw.SizedBox(height: 4),
    pw.TableHelper.fromTextArray(headers: ['No.', 'Product', 'Quantity', 'Result', 'Value (Rs)'],
      data: [for (var x = 0; x < items.length; x++) ['${x + 1}', s(items[x]['productName']), returnedQty(items[x]), _outcomeText(items[x]['outcome']), returnValue([items[x]]).toStringAsFixed(2)]],
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10), cellStyle: const pw.TextStyle(fontSize: 10), headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      columnWidths: {0: const pw.FixedColumnWidth(30), 1: const pw.FlexColumnWidth(2.4), 2: const pw.FlexColumnWidth(1.3), 3: const pw.FlexColumnWidth(2), 4: const pw.FlexColumnWidth(1.1)},
      cellAlignments: {0: pw.Alignment.centerLeft, 1: pw.Alignment.centerLeft, 4: pw.Alignment.centerRight}),
    pw.SizedBox(height: 6),
    pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text('Return value: Rs ${returnValue(items).toStringAsFixed(2)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 13))),
    pw.SizedBox(height: 12),
    box('4. Steps', [step('Return requested', true), step('Goods seen and checked', r['inspectedAt'] != null || decided), step('Office decision: ${r['status'] == 'REJECTED' ? 'rejected' : r['status'] == 'COMPLETED' ? 'accepted' : 'pending'}', decided), step('Credit given to the shop', r['status'] == 'COMPLETED')]),
    pw.SizedBox(height: 56),
    pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [for (final who in ['Shop (sign and seal)', 'Collected by', 'Approved by']) pw.Container(width: 150, padding: const pw.EdgeInsets.only(top: 4),
      decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: .6))), child: pw.Text(who, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 10)))]),
  ]));
  return doc.save();
}

/// One return: what came back, why, and (for staff) the decision.
class ReturnDetailPage extends ConsumerStatefulWidget {
  final String id;
  const ReturnDetailPage({super.key, required this.id});
  @override ConsumerState<ReturnDetailPage> createState() => _ReturnDetailState();
}

class _ReturnDetailState extends ConsumerState<ReturnDetailPage> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await ref.read(apiProvider).map('/returns/${widget.id}');
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  late Future<Json> _f = ref.read(apiProvider).map('/returns/${widget.id}');
  Future<List<Json>>? _vehicles, _people; String? _person;
  String? _action, _kind, _vehicle, _error; final _note = TextEditingController(); bool _busy = false, _changed = false;
  @override void dispose() { _note.dispose(); super.dispose(); }

  Future<void> _save(Json r, List<Json> todo) async {
    if (_action == null) { setState(() => _error = 'Choose Accept, Check first or Reject.'); return; }
    final outcome = _action == 'ACCEPT' ? (acceptOutcome(r['reason']) ?? _kind) : _action;
    if (outcome == null) { setState(() => _error = 'Choose what happens to the goods.'); return; }
    final typed = _note.text.trim();
    if (outcome == 'PENDING_INSPECTION' && _person == null) { setState(() => _error = 'Choose who will check the goods.'); return; }
    if (outcome == 'REJECTED' && typed.length < 3) { setState(() => _error = 'Write why the return is rejected.'); return; }
    final note = [if (typed.isNotEmpty) typed, if (_vehicle != null && outcome != 'REJECTED') 'Pickup vehicle: $_vehicle'].join(' · ');
    setState(() { _busy = true; _error = null; });
    try {
      if (outcome == 'PENDING_INSPECTION') {
        await ref.read(apiProvider).post('/returns/${widget.id}/assign', {'userId': _person, if (note.isNotEmpty) 'note': note});
      } else await ref.read(apiProvider).post('/returns/${widget.id}/resolve', {'decisions': [for (final i in todo) {'itemId': i['id'], 'outcome': outcome}], if (note.isNotEmpty) 'note': note});
      if (!mounted) return;
      notify(context, 'Return updated.');
      setState(() { _busy = false; _changed = true; _action = null; _note.clear(); _f = ref.read(apiProvider).map('/returns/${widget.id}'); });
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }

  Widget _section(String title, Widget child) => Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: InaivoColors.ink)), const SizedBox(height: 10), child]));

  Widget _fact(String label, String value) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    SizedBox(width: 96, child: Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))), Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)))]));

  Widget _choice(String key, String? value, String title, String help, void Function() pick, {bool enabled = true}) {
    final on = value == key;
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: Semantics(selected: on, button: true, child: InkWell(key: Key('decide-$key'), borderRadius: BorderRadius.circular(10), onTap: _busy || !enabled ? null : () => setState(() { pick(); _error = null; }),
      child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: on ? const Color(0xFFEDF4E8) : Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: on ? InaivoColors.forest : InaivoColors.line, width: on ? 2 : 1)),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: enabled ? InaivoColors.ink : InaivoColors.inkMuted)), const SizedBox(height: 2), Text(help, style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted))])),
          Icon(on ? Icons.check_circle : Icons.circle_outlined, size: 20, color: on ? InaivoColors.forest : InaivoColors.line),
        ])))));
  }

  Widget _product(Json i, bool staff) {
    final per = _per(i), pcs = returnedPieces(i).toInt();
    return Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      StockProductImage(productId: '${i['productId']}', name: s(i['productName']), size: 56), const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
        Text([s(i['productCode'], ''), if (per != null) '1 case = $per pieces'].where((x) => x.isNotEmpty).join(' · '), style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
        if (i['outcome'] != null) Text(_outcomeText(i['outcome']), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: InaivoColors.forest)),
      ])),
      const SizedBox(width: 8),
      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text(describeQty(pcs, per), key: Key('return-qty-${i['id']}'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
        if (staff) Text(money(returnValue([i]).toStringAsFixed(2)), style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
      ]),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final staff = canDo(ref, 'return:manage'), admin = canDo(ref, 'user:manage') || canDo(ref, 'inventory:approve');
    return PopScope(canPop: false, onPopInvokedWithResult: (done, _) { if (!done) Navigator.of(context).pop(_changed); }, child: FutureBuilder<Json>(future: _f, builder: (c, snap) {
      final r = snap.data, items = rows(r?['items']);
      final todo = items.where((i) => i['outcome'] == null || i['outcome'] == 'PENDING_INSPECTION').toList();
      final decide = staff && r != null && todo.isNotEmpty, fixed = acceptOutcome(r?['reason']);
      final needsAdmin = !admin;
      if (decide && _action == 'PENDING_INSPECTION' && _people == null) _people = ref.read(apiProvider).list('/returns/inspectors');
      if (decide && _vehicles == null) _vehicles = ref.read(apiProvider).list('/inventory/vehicles').catchError((Object _) => <Json>[]);
      return Scaffold(
        appBar: AppBar(centerTitle: false, titleSpacing: 0, backgroundColor: Colors.white, surfaceTintColor: Colors.white,
          title: Text(r == null ? 'Return' : s(r['returnNumber']), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider(height: 1, color: InaivoColors.line))),
        body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620), child: snap.hasError ? ErrorPanel(snap.error!) : r == null ? const LoadingPanel() : Column(children: [
          Expanded(child: PullToRefresh(child: SingleChildScrollView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _section('Details', Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(bottom: 6), child: chip(r['status'] as String?)),
              _fact('Shop', s(r['shopName'])), _fact('Order', s(r['orderNumber'], '-')), _fact('Requested', dateText(r['requestedAt'], time: true)), _fact('Reason', s(r['reason'], '-')),
              if (r['reviewNote'] != null) _fact('Office note', '${r['reviewNote']}'),
            ])),
            _section('Goods returned', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final i in items) _product(i, staff),
              if (staff) Row(children: [const Expanded(child: Text('Return value', style: TextStyle(fontWeight: FontWeight.w800))), Text(money(returnValue(items).toStringAsFixed(2)), key: const Key('return-value'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17))]),
              if (staff) Padding(padding: const EdgeInsets.only(top: 4), child: Text(r['status'] == 'COMPLETED' ? 'Given to the shop as credit. It comes off unpaid bills, then the next bill.' : 'On accept, the shop gets this as credit against unpaid and next bills.', style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))),
            ])),
            if (staff && r['inspectorId'] != null) _section('Checking', Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _fact('Given to', s(r['inspectorName'])),
              if (r['inspectedAt'] == null) const Text('Waiting for the reply.', style: TextStyle(color: InaivoColors.inkMuted))
              else ...[_fact('Result', r['inspectionResult'] == 'GOOD' ? 'Goods are good' : 'Goods are bad'), _fact('Reply', s(r['inspectionNote'])), _fact('Replied', dateText(r['inspectedAt'], time: true))],
            ])),
            if (decide) _section('Decision', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _choice('ACCEPT', _action, 'Accept return', fixed == 'RESTOCK' ? 'Good goods: added back to godown stock.' : fixed == 'DAMAGED' ? 'Goods are disposed. Godown stock does not change.' : 'You choose below what happens to the goods.', () => _action = 'ACCEPT'),
              if (_action == 'ACCEPT' && fixed == null) ...[
                _choice('RESTOCK', _kind, 'Good: back to godown', 'Godown stock goes up.', () => _kind = 'RESTOCK'),
                _choice('DAMAGED', _kind, 'Bad: dispose', 'Godown stock does not change.', () => _kind = 'DAMAGED'),
              ],
              _choice('PENDING_INSPECTION', _action, r['inspectorId'] == null ? 'Check first' : 'Ask someone else', 'A salesman or office user sees the goods and replies here.', () => _action = 'PENDING_INSPECTION'),
              if (_action == 'PENDING_INSPECTION') Padding(padding: const EdgeInsets.only(bottom: 10), child: FutureBuilder<List<Json>>(future: _people, builder: (c, ps) => ps.hasError
                ? Row(children: [const Expanded(child: Text('The list of names could not be read.', style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600))), TextButton(onPressed: () => setState(() => _people = null), child: const Text('Try again'))])
                : !ps.hasData ? const LinearProgressIndicator()
                : DropdownButtonFormField<String>(key: const Key('inspector'), initialValue: _person, isExpanded: true, decoration: deco('Who will check?'),
                items: [for (final p in ps.data ?? const <Json>[]) DropdownMenuItem(value: '${p['id']}', child: Text('${s(p['fullName'])} · ${p['role'] == 'SALESMAN' ? 'Salesman' : 'Office'}', overflow: TextOverflow.ellipsis))], onChanged: (v) => _person = v))),
              _choice('REJECTED', _action, 'Reject', 'No stock change. A reason is needed.', () => _action = 'REJECTED'),
              if (_action != 'REJECTED') FutureBuilder<List<Json>>(future: _vehicles, builder: (c, vs) => DropdownButtonFormField<String>(initialValue: _vehicle, isExpanded: true, decoration: deco('Pickup vehicle (optional)'),
                items: [for (final v in (vs.data ?? const <Json>[]).where((v) => v['active'] == true)) DropdownMenuItem(value: '${s(v['registrationNumber'])}', child: Text('${s(v['vehicleName'])} · ${s(v['registrationNumber'])}', overflow: TextOverflow.ellipsis))], onChanged: (v) => _vehicle = v)),
              const SizedBox(height: 10),
              TextField(key: const Key('decision-note'), controller: _note, maxLength: 440, minLines: 2, maxLines: 4, decoration: deco(_action == 'REJECTED' ? 'Why is it rejected?' : _action == 'PENDING_INSPECTION' ? 'What to check (optional)' : 'Note (optional)').copyWith(counterText: '')),
              if (_action == 'ACCEPT' && needsAdmin) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Only an administrator can accept a return, because it gives the shop credit.', style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600))),
            ])),
            _section('Return note for signature', SheetButtons(fileName: 'Return-${s(r['returnNumber'])}.pdf', buildWith: (agency) => buildReturnNote(r, agency))),
          ])))),
          if (decide) Container(padding: const EdgeInsets.fromLTRB(16, 10, 16, 12), decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: InaivoColors.line))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600))),
              FilledButton(key: const Key('decision-save'), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                onPressed: _busy || (_action == 'ACCEPT' && needsAdmin) ? null : () => _save(r, todo), child: Text(_busy ? 'Saving…' : 'Save decision')),
            ])),
        ])))));
    }));
  }
}
