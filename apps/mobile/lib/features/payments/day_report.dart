import 'dart:typed_data';
import 'pay_rules.dart';
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../data/api_client.dart';
import '../reports/report_pdf.dart';

/// The Day sheet as a printable report: one line per bill, the shop's money beside it, and the day's totals.
/// Money is added in whole paise, so no total can drift by a rounding error.

typedef Json = Map<String, dynamic>;

int paise(Object? v) => ((num.tryParse('${v ?? ''}') ?? 0) * 100).round();
final _plain = NumberFormat.currency(locale: 'en_IN', symbol: '', decimalDigits: 2);
String amount(int p) => _plain.format(p / 100).trim();
String rupees(int p) => '₹${amount(p)}';
/// A balance below zero is money the shop has paid in advance.
String balanceText(int p) => p < 0 ? '${amount(-p)} Adv.' : amount(p);

List<Json> _list(Object? v) => [for (final x in (v as List?) ?? const []) Map<String, dynamic>.from(x as Map)];

/// Adds each shop's bills (amount, received on the bill, balance on the bill) when the server did not send them: read from the day's invoices instead.
/// Such balances are as of now, which the report says.
Future<Json> withBills(Api api, Json sheet) async {
  final shops = _list(sheet['shops']);
  if (shops.every((x) => x.containsKey('bills'))) return sheet;
  final date = '${sheet['date']}';
  final wanted = {for (final x in shops) ...'${x['invoiceNumbers'] ?? ''}'.split(', ').where((n) => n.isNotEmpty)};
  final ids = <String, String>{};
  for (var offset = 0; wanted.isNotEmpty; offset += 200) {
    final page = await api.map('/invoices', query: {'dateFrom': date, 'dateTo': date, 'limit': 200, if (offset > 0) 'offset': offset});
    final items = _list(page['items']);
    for (final i in items) { if (wanted.contains(i['invoiceNumber'])) ids['${i['invoiceNumber']}'] = '${i['id']}'; }
    if (items.length < 200) break;
  }
  final found = <String, Json>{};
  final entries = ids.entries.toList();
  for (var at = 0; at < entries.length; at += 6) {   // a few at a time: a free server is slow with many at once
    await Future.wait([for (final e in entries.skip(at).take(6)) api.map('/invoices/${e.value}').then((i) {
      found[e.key] = {'number': e.key, 'amount': i['grandTotal'], 'paid': i['paidTotal'], 'due': i['outstanding']};
    })]);
  }
  return {...sheet, 'billsAsOfNow': true, 'shops': [for (final x in shops) {...x, 'bills': [for (final n in '${x['invoiceNumbers'] ?? ''}'.split(', ')) if (found[n] != null) found[n]]}]};
}

class ReportTotals {
  int previous = 0, bill = 0, cash = 0, upi = 0, other = 0, received = 0, waiting = 0, billDue = 0, owed = 0, advance = 0;
  int get net => owed - advance;
}

ReportTotals reportTotals(Json sheet) {
  final t = ReportTotals();
  for (final x in _list(sheet['shops'])) {
    t.previous += paise(x['previous']); t.bill += paise(x['bill']); t.cash += paise(x['cash']); t.upi += paise(x['upi']);
    t.other += paise(x['other']); t.received += paise(x['received']); t.waiting += paise(x['waiting']);
    for (final b in _list(x['bills'])) { t.billDue += paise(b['due']); }
    final balance = paise(x['balance']);
    if (balance > 0) { t.owed += balance; } else { t.advance -= balance; }
  }
  return t;
}

/// How this shop's money came in that day, in words.
String modeWords(Json x) {
  final how = [if (paise(x['cash']) > 0) 'Cash', if (paise(x['upi']) > 0) 'UPI', if (paise(x['other']) > 0) 'Bank'];
  return how.isEmpty ? '-' : how.join('+');
}

Future<Uint8List> buildDayReport(Json sheet, {required String agency, DateTime? now, bool compress = true}) {
  final shops = _list(sheet['shops']), notSent = _list(sheet['notSent']), t = reportTotals(sheet);
  final day = DateFormat('d MMM y').format(DateTime.parse('${sheet['date']}'));
  final bank = t.other != 0;
  final heads = ['#', 'Shop', 'Bill No.', 'Bill value', 'Paid on bill', 'Bill balance', 'Previous', 'Mode', 'Cash', 'UPI', if (bank) 'Bank', 'Received', 'Shop balance'];
  final widths = <double>[16, 84, 74, 44, 42, 42, 40, 34, 44, 42, if (bank) 36, 46, 54];
  final body = <List<String>>[];
  var paidOnBills = 0;
  for (var n = 0; n < shops.length; n++) {
    final x = shops[n], bills = _list(x['bills']);
    final numbers = '${x['invoiceNumbers'] ?? ''}';
    for (var k = 0; k < (bills.isEmpty ? 1 : bills.length); k++) {
      final b = bills.isEmpty ? null : bills[k], first = k == 0;
      String once(Object? v) => first ? amount(paise(v)) : '';
      if (b != null) paidOnBills += paise(b['paid']);
      body.add([
        first ? '${n + 1}' : '', first ? '${x['shopName']}' : '',
        b != null ? '${b['number']}' : numbers.isEmpty ? 'No bill today' : numbers,
        b != null ? amount(paise(b['amount'])) : amount(paise(x['bill'])),
        b != null ? amount(paise(b['paid'])) : '-', b != null ? amount(paise(b['due'])) : '-',
        once(x['previous']), first ? modeWords(x) : '', once(x['cash']), once(x['upi']), if (bank) once(x['other']), once(x['received']),
        first ? balanceText(paise(x['balance'])) : '',
      ]);
    }
  }
  return reportDocument(agency: agency, title: 'Daily collection report', period: 'Date: $day', now: now, compress: compress, build: () => [
    if (shops.isEmpty) pw.Text('No bills or money on this day.', style: const pw.TextStyle(fontSize: 10))
    else reportTable(heads, body, widths, textColumns: 3, size: 6.8, total: [
      '', 'TOTAL (${shops.length} ${shops.length == 1 ? 'shop' : 'shops'})', '', amount(t.bill), amount(paidOnBills), amount(t.billDue),
      amount(t.previous), '', amount(t.cash), amount(t.upi), if (bank) amount(t.other), amount(t.received), balanceText(t.net)]),
    if (shops.any((x) => extraOf(x).isNotEmpty)) pw.Padding(padding: const pw.EdgeInsets.only(top: 3),
      child: pw.Text('Paid over the bill - ${[for (var n = 0; n < shops.length; n++) if (extraOf(shops[n]).isNotEmpty) '${n + 1}. ${shops[n]['shopName']}: ${extraOf(shops[n])}'].join(';  ')}',
          style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold))),
    pw.SizedBox(height: 8),
    reportBoxes([
      reportBox('COLLECTION TODAY', [('Cash', rupees(t.cash), false), ('UPI', rupees(t.upi), false), if (bank) ('Bank', rupees(t.other), false), ('Total collection', rupees(t.received), true),
        if (t.waiting > 0) ('Waiting for office check', rupees(t.waiting), false)]),
      reportBox('BILLS OF TODAY', [('Total bill value', rupees(t.bill), false), ('Balance on these bills', rupees(t.billDue), true)]),
      reportBox('OVERALL BALANCE (shops listed)', [('Shops have to pay', rupees(t.owed), false), ('Paid in advance', rupees(t.advance), false),
        (t.net < 0 ? 'Net advance' : 'Net to be collected', rupees(t.net.abs()), true)]),
    ]),
    pw.SizedBox(height: 4),
    pw.Text('All amounts in ₹. Shop balance = previous + bills of the day - money received. "Adv." means the shop has paid more than it was billed.'
        '${sheet['billsAsOfNow'] == true ? ' Paid and balance on each bill are as on the time of printing.' : ''}', style: const pw.TextStyle(fontSize: 6.5, color: reportMuted)),
    if (notSent.isNotEmpty) ...[
      reportHeading('Bills not sent on a vehicle (${notSent.length})'),
      reportTable(const ['Shop', 'Bill No.', 'Date', 'Amount'], [for (final x in notSent) ['${x['shopName']}', '${x['invoiceNumber']}', DateFormat('d MMM y').format(DateTime.parse('${x['date']}')), amount(paise(x['amount']))]], const [3, 2, 1, 1], textColumns: 3),
    ],
    pw.SizedBox(height: 26),
    pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [for (final who in const ['Prepared by', 'Checked by', 'Received by']) pw.Container(width: 140,
      padding: const pw.EdgeInsets.only(top: 2), decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: .6))), child: pw.Text(who, style: const pw.TextStyle(fontSize: 7.5)))]),
  ]);
}
