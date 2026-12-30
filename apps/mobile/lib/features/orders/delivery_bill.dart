import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/doc_header.dart';
import '../common/qty.dart';

/// Products that have left stock for this order, as (name, "5 cases").
List<(String, String)> deliveredLines(Map order) => [
  for (final i in rows(order['items']))
    if (n(i['fulfilledPieces']) > 0) (s(i['productName']), describeQty(n(i['fulfilledPieces']), (i['casePieces'] as num?)?.toInt())),
];

/// The money of the bill, from the server's invoice: (label, amount). Collected is what has been received against this bill, whether or not the office
/// has checked it yet; a return credit is shown apart because no money changed hands. Empty when there is no invoice to read.
List<(String, String)> billMoney(Map? bill) {
  double d(Object? v) => double.tryParse('${v ?? ''}') ?? 0;
  if (bill == null || bill['grandTotal'] == null) return const [];
  final total = d(bill['grandTotal']), credit = d(bill['returnCredit']), waiting = d(bill['pendingOnInvoice']), paid = d(bill['paidTotal']) - credit;
  final due = total - paid - credit - waiting;
  String rs(double v) => money(v.toStringAsFixed(2)).replaceAll('₹', 'Rs ');   // the sheet's font has no rupee sign
  return [
    ('Bill value', rs(total)),
    ('Collected', rs(paid + waiting)),
    if (waiting > 0) ('Of which waiting for office check', rs(waiting)),
    // a salesman is not told the amount that is still waiting, only that there is one
    if (waiting == 0 && bill['moneyWaiting'] == true) ('A payment is waiting for office check', ''),
    if (credit > 0) ('Return credit used', rs(credit)),
    ('Balance to pay', rs(due > 0 ? due : 0)),
  ];
}

/// The delivery bill: what was handed over, from where, when and by whom, and what is paid and still to pay.
/// Every value is the server's.
Future<Uint8List> buildDeliveryBill(Map order, {Map agency = const {}, Map? bill}) async {
  final doc = pw.Document();
  final inv = order['invoice'] as Map?, done = rows(order['fulfilments']), lines = deliveredLines(order);
  const grey = PdfColors.grey700;
  final amounts = billMoney(bill);
  pw.Widget fact(String label, String value) => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 4), child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.SizedBox(width: 110, child: pw.Text(label, style: const pw.TextStyle(color: grey, fontSize: 10))),
    pw.Expanded(child: pw.Text(value, style: const pw.TextStyle(fontSize: 11)))]));
  doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.all(36), build: (_) => [
    agencyHeader(agency, title: 'Delivery bill'),
    fact('Order', s(order['orderNumber'])),
    if (inv?['invoiceNumber'] != null) fact('Invoice', '${inv!['invoiceNumber']}'),
    fact('Shop', [s(order['shopName'], ''), s(order['customerPhone'], ''), s(order['routeName'], '')].where((x) => x.isNotEmpty).join(' · ')),
    if (inv != null && inv.containsKey('paidBy')) fact('Payment mode', '${inv['paidBy'] ?? 'Credit (not paid yet)'}'),
    for (final f in done) fact('Delivered', '${dateText(f['createdAt'], time: true)} from ${s(f['sourceLocation'], titleCase(f['sourceType'] as String?))}, recorded by ${s(f['createdByName'])}'),
    pw.SizedBox(height: 12),
    pw.TableHelper.fromTextArray(headers: ['No.', 'Product', 'Quantity'], data: [for (var i = 0; i < lines.length; i++) ['${i + 1}', lines[i].$1, lines[i].$2]],
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11), cellStyle: const pw.TextStyle(fontSize: 11), headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      columnWidths: {0: const pw.FixedColumnWidth(36), 1: const pw.FlexColumnWidth(3), 2: const pw.FlexColumnWidth(1.4)}, cellAlignments: {0: pw.Alignment.centerLeft, 1: pw.Alignment.centerLeft, 2: pw.Alignment.centerRight}),
    if (amounts.isNotEmpty) pw.Padding(padding: const pw.EdgeInsets.only(top: 12), child: pw.Align(alignment: pw.Alignment.centerRight, child: pw.SizedBox(width: 280,
      child: pw.Column(children: [for (final (label, value) in amounts) pw.Container(padding: const pw.EdgeInsets.symmetric(vertical: 3),
        decoration: label == 'Balance to pay' ? const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: .8))) : null,
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text(label, style: pw.TextStyle(fontSize: label == 'Balance to pay' ? 13 : 11, fontWeight: label == 'Balance to pay' || label == 'Bill value' ? pw.FontWeight.bold : null)),
          pw.Text(value, style: pw.TextStyle(fontSize: label == 'Balance to pay' ? 13 : 11, fontWeight: pw.FontWeight.bold))]))])))),
    pw.SizedBox(height: 48),
    pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('Delivered by: ____________________'), pw.Text('Received by: ____________________')]),
  ]));
  return doc.save();
}
