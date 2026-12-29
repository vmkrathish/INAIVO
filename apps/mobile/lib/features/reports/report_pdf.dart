import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Shared look of every printed report: A4 portrait, black and white only, content from the top of the page and nothing pinned to the bottom,
/// so the unused part of the sheet stays clean.

const reportRule = PdfColors.grey500;
const reportShade = PdfColors.grey200;
const reportMuted = PdfColors.grey700;

Future<pw.ThemeData> reportTheme() async => pw.ThemeData.withFont(
    base: pw.Font.ttf(await rootBundle.load('assets/fonts/DejaVuSans.ttf')), bold: pw.Font.ttf(await rootBundle.load('assets/fonts/DejaVuSans-Bold.ttf')));

pw.Widget reportCell(String text, {bool right = false, bool strong = false, double size = 7.5}) => pw.Container(
    alignment: right ? pw.Alignment.centerRight : pw.Alignment.centerLeft, padding: const pw.EdgeInsets.symmetric(horizontal: 2.5, vertical: 3),
    child: pw.Text(text, textAlign: right ? pw.TextAlign.right : pw.TextAlign.left, style: pw.TextStyle(fontSize: size, fontWeight: strong ? pw.FontWeight.bold : pw.FontWeight.normal)));

/// A table with a shaded, repeating heading. The first [textColumns] columns are left aligned, the rest right aligned. [total] adds a bold last line.
pw.Widget reportTable(List<String> heads, List<List<String>> body, List<double> widths, {int textColumns = 1, List<String>? total, double size = 7.5}) {
  pw.TableRow row(List<String> values, {bool strong = false, bool fill = false, bool head = false}) => pw.TableRow(
      repeat: head, decoration: pw.BoxDecoration(color: fill ? reportShade : null),
      children: [for (var i = 0; i < values.length; i++) reportCell(values[i], right: i >= textColumns, strong: strong, size: head ? size - .4 : size)]);
  return pw.Table(
      border: const pw.TableBorder(top: pw.BorderSide(width: .9), bottom: pw.BorderSide(width: .9), horizontalInside: pw.BorderSide(color: reportRule, width: .35)),
      columnWidths: {for (var i = 0; i < widths.length; i++) i: pw.FlexColumnWidth(widths[i])},
      children: [row(heads, strong: true, fill: true, head: true), for (final r in body) row(r), if (total != null) row(total, strong: true, fill: true)]);
}

pw.Widget reportHeading(String text) => pw.Padding(padding: const pw.EdgeInsets.only(top: 10, bottom: 4), child: pw.Text(text, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)));

/// A boxed list of figures; the strong ones are the totals a reader looks for.
pw.Widget reportBox(String title, List<(String, String, bool)> lines) => pw.Container(
    padding: const pw.EdgeInsets.all(6), decoration: pw.BoxDecoration(border: pw.Border.all(width: .7)),
    child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Text(title, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)), pw.SizedBox(height: 3),
      for (final (label, value, strong) in lines) pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 1), child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text(label, style: pw.TextStyle(fontSize: strong ? 8.5 : 7.8, fontWeight: strong ? pw.FontWeight.bold : pw.FontWeight.normal)),
        pw.SizedBox(width: 4),
        pw.Flexible(child: pw.Text(value, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: strong ? 8.5 : 7.8, fontWeight: strong ? pw.FontWeight.bold : pw.FontWeight.normal)))])),
    ]));

pw.Widget reportBoxes(List<pw.Widget> boxes) => pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      for (var i = 0; i < boxes.length; i++) ...[if (i > 0) pw.SizedBox(width: 6), pw.Expanded(child: boxes[i])]]);

/// Address, phone, e-mail and tax numbers of the agency, as far as they are filled in.
List<String> agencyLines(Map profile) {
  String v(String k) => '${profile[k] ?? ''}'.trim();
  return [
    <String>{for (final k in ['addressLine1', 'addressLine2', 'city', 'district', 'state', 'postalCode']) if (v(k).isNotEmpty) v(k)}.join(', '),
    [if (v('phone').isNotEmpty) 'Phone: ${v('phone')}', if (v('email').isNotEmpty) 'Email: ${v('email')}', if (v('gstin').isNotEmpty) 'GSTIN: ${v('gstin')}'].join('    '),
  ].where((x) => x.isNotEmpty).toList();
}

Future<Uint8List> reportDocument({List<String> agencyLines = const [], required String agency, required String title, required String period, required List<pw.Widget> Function() build, DateTime? now, bool compress = true}) async {
  final theme = await reportTheme();
  final made = DateFormat('d MMM y, h:mm a').format(now ?? DateTime.now());
  final doc = pw.Document(title: '$title $period', author: agency, compress: compress);
  doc.addPage(pw.MultiPage(
    pageTheme: pw.PageTheme(pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.fromLTRB(18, 16, 18, 16), theme: theme),
    maxPages: 200,
    header: (c) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(agency, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          for (final l in agencyLines) pw.Text(l, style: const pw.TextStyle(fontSize: 7.5, color: reportMuted)),
          pw.Text(title.toUpperCase(), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold))]),
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text(period, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
          pw.Text('Printed $made${c.pagesCount > 1 ? '  ·  Page ${c.pageNumber} of ${c.pagesCount}' : ''}', style: const pw.TextStyle(fontSize: 6.5, color: reportMuted))])]),
      pw.Container(margin: const pw.EdgeInsets.only(top: 3, bottom: 6), height: 1.2, color: PdfColors.black),
    ]),
    build: (c) => build(),
  ));
  return doc.save();
}
