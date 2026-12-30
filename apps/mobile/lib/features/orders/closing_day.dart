import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'dart:typed_data';
import '../payments/pay_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../inventory/my_stock_views.dart';
import '../inventory/vehicle_sheets.dart';
import '../reports/report_pdf.dart';

/// Past daily closings, one block per day, each with its own printable day sheet. Every figure is the server's.

String stageWords(Object? stage) => switch ('$stage') {
      'AWAITING_REVIEW' => 'Waiting for office',
      'AWAITING_ADMIN' => 'Waiting for admin',
      'SENT_BACK' => 'Sent back',
      'CLOSED' => 'Closed',
      _ => '$stage',
    };

int? casePer(Map<String, dynamic> i) {
  final v = i['casePieces'] ?? i['piecesPerCase'];
  return v is num && v > 0 ? v.toInt() : null;
}

/// "Match", "1 case + 2 pieces short" or "3 pieces extra".
String differenceWords(int diff, int? per) => diff == 0 ? 'Match' : '${describeQty(diff.abs(), per)} ${diff < 0 ? 'short' : 'extra'}';

/// One vehicle's closing with its line sales of the same day.
typedef VehicleClosing = ({Map<String, dynamic> closing, Map<String, dynamic> sales});

/// Reads the closing(s) and that day's line sales, and prints them as one official sheet.
Future<Uint8List> closingSheetBytes(Api api, String date, List<Map<String, dynamic>> heads, Map<String, dynamic> agency) async {
  final vehicles = <VehicleClosing>[];
  for (final h in heads.where((h) => h['status'] != 'REJECTED')) {
    final closing = await api.map('/closings/${h['id']}');
    Json sales = {};
    try {
      sales = await api.map('/line-sales', query: {'date': date, 'vehicleId': h['vehicleId']});
    } catch (_) {/* a day without line sales still prints */}
    vehicles.add((closing: closing, sales: sales));
  }
  return buildClosingDaySheet(vehicles, date, agency: '${agency['displayName'] ?? agency['legalName'] ?? 'Agency'}', profile: agency);
}

Future<Uint8List> buildClosingDaySheet(List<VehicleClosing> vehicles, String date, {required String agency, Map<String, dynamic> profile = const {}}) {
  final day = DateTime.tryParse(date);
  final open = vehicles.where((v) => v.closing['stage'] != 'CLOSED').length;
  return reportDocument(agency: agency, title: 'Daily closing sheet', period: day == null ? date : DateFormat('EEEE, d MMM y').format(day), agencyLines: agencyLines(profile), build: () => [
        pw.Container(
            padding: const pw.EdgeInsets.all(5), decoration: pw.BoxDecoration(color: reportShade, border: pw.Border.all(width: .7)),
            child: pw.Text(open == 0 ? 'FINAL: every vehicle is checked and closed.' : 'NOT FINAL: $open ${open == 1 ? 'vehicle is' : 'vehicles are'} still waiting for the office or the administrator.',
                style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold))),
        for (final v in vehicles) ..._vehicleSection(v),
        pw.SizedBox(height: 34),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          for (final who in ['Salesman', 'Office', 'Administrator'])
            pw.Container(width: 140, padding: const pw.EdgeInsets.only(top: 3), decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: .6))),
                child: pw.Text(who, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8))),
        ]),
      ]);
}

List<pw.Widget> _vehicleSection(VehicleClosing v) {
  final c = v.closing, items = rows(c['items']);
  final short = items.where((i) => n(i['variancePieces']) < 0).length, extra = items.where((i) => n(i['variancePieces']) > 0).length;
  final totals = (v.sales['totals'] as Map?)?.cast<String, dynamic>() ?? {};
  String money(Object? x) {
    final d = double.tryParse('${x ?? ''}');
    return d == null ? '-' : rupees(d);
  }

  final bills = rows(v.sales['sales']).where((x) => x['cancelled'] != true).toList();
  String paidBy(Map x) => (double.tryParse('${x['paid']}') ?? 0) <= 0 ? 'Credit' : x['method'] == 'UPI' ? 'UPI' : 'Cash';
  String check(Map x) => (double.tryParse('${x['paid']}') ?? 0) <= 0 ? '-' : x['paymentStatus'] == 'REJECTED' ? 'Not received' : x['method'] != 'UPI' ? 'In cash total' : x['paymentStatus'] == 'CONFIRMED' ? 'Acknowledged' : 'TO CHECK';
  final money_ = (c['money'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
  final taken = rows(money_['payments']);

  return [
    reportHeading('${s(c['vehicleName'])}  ·  ${s(c['registrationNumber'])}  ·  ${s(c['salesmanName'])}  ·  ${s(c['closingNumber'])}  ·  ${stageWords(c['stage'])}'),
    reportTable(['No.', 'Product', 'Pieces per case', 'Should be', 'Counted', 'Difference'], [
      for (var k = 0; k < items.length; k++)
        ['${k + 1}', s(items[k]['productName']), casePer(items[k])?.toString() ?? '-', describeQty(n(items[k]['expectedPieces']), casePer(items[k])),
          describeQty(n(items[k]['actualPieces']), casePer(items[k])), differenceWords(n(items[k]['variancePieces']), casePer(items[k]))]
    ], [.5, 2.6, 1, 1.6, 1.6, 1.8], textColumns: 2, size: 8.5),
    if (bills.isNotEmpty) ...[
      reportHeading('Bills and payments'),
      reportTable(['Bill', 'Shop', 'Bill total', 'Received', 'Mode', 'Office check'], [
        for (final x in bills) [s(x['saleNumber']), s(x['buyerName'] ?? x['shopName']), money(x['total']), money(x['paid']), paidBy(x), check(x)]
      ], [1.6, 2.4, 1.2, 1.2, .9, 1.4], textColumns: 2, size: 8.5),
    ],
    if (taken.isNotEmpty) ...[
      reportHeading('All money received that day'),
      reportTable(['No.', 'Shop', 'Invoice', 'Amount', 'Mode', 'Office check'], [
        for (var k = 0; k < taken.length; k++)
          ['${k + 1}', s(taken[k]['shopName']), s(taken[k]['invoiceNumber'], 'Line sale'), money(taken[k]['amount']), taken[k]['method'] == 'UPI' ? 'UPI' : taken[k]['method'] == 'CASH' ? 'Cash' : 'Bank',
            taken[k]['method'] == 'CASH' ? 'In cash total' : taken[k]['status'] == 'CONFIRMED' ? 'Acknowledged' : 'TO CHECK']
      ], [.5, 2.4, 1.6, 1.2, .8, 1.4], textColumns: 3, size: 8.5),
      pw.SizedBox(height: 4),
      pw.Text('CASH TO COUNT: ${money(money_['cash'])}      UPI: ${money(money_['upi'])}', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
      if (taken.any((x) => extraOf(x).isNotEmpty))
        pw.Text('Paid over the bill - ${[for (final x in taken) if (extraOf(x).isNotEmpty) '${s(x['shopName'])}: ${extraOf(x)}'].join(';  ')}', style: const pw.TextStyle(fontSize: 8)),
    ],
    pw.SizedBox(height: 6),
    reportBoxes([
      reportBox('Stock check', [('Products counted', '${items.length}', false), ('Matching', '${items.length - short - extra}', false), ('Short', '$short', short > 0), ('Extra', '$extra', extra > 0)]),
      reportBox('Line sales of the day', [('Bills', '${n(totals['bills'])}', false), ('Cash', money(totals['cash']), false), ('UPI', money(totals['upi']), false), ('Credit', money(totals['credit']), false), ('Total', money(totals['total']), true)]),
      reportBox('Checked', [('Office', s(c['reviewedByName'], 'Not yet'), false), ('Status', stageWords(c['stage']), true), if (s(c['notes'], '').isNotEmpty) ('Salesman note', s(c['notes']), false)]),
    ]),
  ];
}

class ClosingHistoryScreen extends ConsumerStatefulWidget {
  /// Opens one closing; true when something was changed in it.
  final Future<bool> Function(BuildContext context, String id) open;
  const ClosingHistoryScreen({super.key, required this.open});
  @override
  ConsumerState<ClosingHistoryScreen> createState() => _ClosingHistoryState();
}

class _ClosingHistoryState extends ConsumerState<ClosingHistoryScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await ref.read(apiProvider).map('/closings', query: {'limit': 200});
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  Future<Json>? _f;
  String? _date;

  Future<void> _pick() async {
    final picked = await showDatePicker(context: context, initialDate: DateTime.tryParse(_date ?? '') ?? DateTime.now(), firstDate: DateTime(2026), lastDate: DateTime.now());
    if (picked != null && mounted) setState(() => _date = DateFormat('yyyy-MM-dd').format(picked));
  }

  Widget _dayCard(String date, List<Map<String, dynamic>> heads) {
    final day = DateTime.tryParse(date);
    final live = heads.where((h) => h['status'] != 'REJECTED').toList();
    final open = live.where((h) => h['stage'] != 'CLOSED').length;
    return Padding(key: ValueKey('day-$date'), padding: const EdgeInsets.only(bottom: 14), child: Material(
        color: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: InaivoColors.line)),
        child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(day == null ? date : DateFormat('EEE, d MMM y').format(day), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17))),
            chip(open == 0 ? 'CLOSED' : 'PENDING'),
          ]),
          Text('${live.length} ${live.length == 1 ? 'vehicle' : 'vehicles'} counted${open > 0 ? ' · $open not final' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
          const SizedBox(height: 8),
          for (final h in heads)
            ListTile(
                key: ValueKey('past-${h['id']}'), contentPadding: EdgeInsets.zero, dense: true,
                leading: const Icon(Icons.local_shipping_outlined, color: InaivoColors.forest),
                title: Text(s(h['vehicleName']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                subtitle: Text('${s(h['salesmanName'])} · ${n(h['varianceLines']) == 0 ? 'all match' : '${n(h['varianceLines'])} do not match'} · ${stageWords(h['stage'])}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  if (await widget.open(context, '${h['id']}') && mounted) setState(() => _f = null);
                }),
          if (live.isNotEmpty) ...[const SizedBox(height: 6), SheetButtons(fileName: 'Daily-closing-$date.pdf', buildWith: (agency) => closingSheetBytes(ref.read(apiProvider), date, heads, agency))],
        ]))));
  }

  @override
  Widget build(BuildContext context) {
    _f ??= ref.read(apiProvider).map('/closings', query: {'limit': 200});
    return Scaffold(
      appBar: AppBar(title: const Text('Past daily closings'), actions: [IconButton(key: const Key('history-date'), tooltip: 'Pick a date', icon: const Icon(Icons.calendar_month_outlined), onPressed: _pick)]),
      body: SafeArea(child: PullToRefresh(child: FutureBuilder<Json>(future: _f, builder: (c, snap) {
        if (snap.connectionState != ConnectionState.done) return const LoadingPanel();
        if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _f = null));
        final days = <String, List<Map<String, dynamic>>>{};
        for (final r in rows(snap.data!['items'])) {
          days.putIfAbsent('${r['closingDate']}'.split('T').first, () => []).add(r);
        }
        final shown = days.entries.where((e) => _date == null || e.key == _date).toList();
        return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(14), children: [
          Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_date != null) Align(alignment: Alignment.centerLeft, child: InputChip(label: Text(_date!), onDeleted: () => setState(() => _date = null))),
            if (shown.isEmpty) const QuietEmpty('No daily closing for this day.'),
            for (final e in shown) _dayCard(e.key, e.value),
          ]))),
        ]);
      }))),
    );
  }
}
