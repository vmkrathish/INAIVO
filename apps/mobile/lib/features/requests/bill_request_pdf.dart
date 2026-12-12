import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../common/common.dart' show Json;

String billRequestFileName(String? number) => 'Bill-request-${(number ?? 'draft').replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-')}.pdf';

/// A printable A4 copy of one bill request, built only from what the API returned for it (nothing is invented or recalculated).
/// The web prints the request page itself (window.print); there is no server PDF for bill requests, so the app lays the same facts out locally.
Future<Uint8List> buildBillRequestPdf(Json r, {String Function(Object?)? date}) async {
  String t(Object? v, [String d = '']) => v == null || '$v'.trim().isEmpty ? d : '$v';
  final items = ((r['items'] as List?) ?? const []).cast<Map>();
  final doc = pw.Document(title: 'Bill request ${t(r['requestNumber'])}', author: 'INAIVO');
  const head = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
  pw.Widget cell(String s, {bool right = false, pw.TextStyle? style}) => pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5), child: pw.Text(s, textAlign: right ? pw.TextAlign.right : pw.TextAlign.left, style: style ?? const pw.TextStyle(fontSize: 10)));
  doc.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.all(32), build: (_) => [
    pw.Text('Bill request ${t(r['requestNumber'])}', style: const pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
    pw.SizedBox(height: 4),
    pw.Text('Status: ${t(r['status']).replaceAll('_', ' ')}', style: const pw.TextStyle(fontSize: 10)),
    pw.SizedBox(height: 10),
    for (final e in <(String, String)>[
      ('Shop', t(r['shopName'])), ('Salesman', t(r['salesmanName'])), if (r['createdAt'] != null && date != null) ('Raised', date(r['createdAt'])),
      if (r['reviewedByName'] != null) ('Reviewed by', t(r['reviewedByName'])), if (r['orderNumber'] != null) ('Order', t(r['orderNumber'])), if (r['invoiceNumber'] != null) ('Invoice', t(r['invoiceNumber'])),
    ]) if (e.$2.isNotEmpty) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 2), child: pw.Row(children: [pw.SizedBox(width: 80, child: pw.Text(e.$1, style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700))), pw.Expanded(child: pw.Text(e.$2, style: const pw.TextStyle(fontSize: 10)))])),
    pw.SizedBox(height: 12),
    pw.Text('Products · ${items.length} ${items.length == 1 ? 'line' : 'lines'} · ${t(r['pieces'], '0')} pieces', style: const pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
    pw.SizedBox(height: 6),
    pw.Table(border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColors.grey400, width: .5), bottom: pw.BorderSide(color: PdfColors.grey400, width: .5)),
      columnWidths: const {0: pw.FlexColumnWidth(5), 1: pw.FlexColumnWidth(2.5), 2: pw.FlexColumnWidth(2), 3: pw.FlexColumnWidth(2)},
      children: [
        pw.TableRow(decoration: const pw.BoxDecoration(color: PdfColors.grey200), children: [cell('Product', style: head), cell('Unit', style: head), cell('Quantity', right: true, style: head), cell('Pieces', right: true, style: head)]),
        for (final i in items) pw.TableRow(children: [cell('${t(i['productName'])}${t(i['productCode']).isEmpty ? '' : '  (${t(i['productCode'])})'}'), cell(t(i['unitName'])), cell(t(i['quantity']), right: true), cell(t(i['pieces']), right: true)]),
      ]),
    if (t(r['notes']).isNotEmpty) ...[pw.SizedBox(height: 12), pw.Text('Note', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)), pw.Text(t(r['notes']), style: const pw.TextStyle(fontSize: 10))],
    if (t(r['correctsRequestNumber']).isNotEmpty) ...[pw.SizedBox(height: 8), pw.Text('Raised again after ${t(r['correctsRequestNumber'])}.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))],
  ]));
  return doc.save();
}
