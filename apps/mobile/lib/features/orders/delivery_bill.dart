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

/// The delivery bill: what was handed over, from where, when and by whom. No money on it (that is the invoice).
/// Every value is the server's; nothing is calculated here.
Future<Uint8List> buildDeliveryBill(Map order, {Map agency = const {}}) async {
  final doc = pw.Document();
  final inv = order['invoice'] as Map?, done = rows(order['fulfilments']), lines = deliveredLines(order);
  const grey = PdfColors.grey700;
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
    pw.SizedBox(height: 48),
    pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('Delivered by: ____________________'), pw.Text('Received by: ____________________')]),
  ]));
  return doc.save();
}
