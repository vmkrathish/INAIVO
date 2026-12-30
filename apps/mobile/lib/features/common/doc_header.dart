import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The agency block on top of a printed paper: name, address, phone, email, GSTIN and FSSAI on the left, the day and date on the right.
/// Only values the agency has filled in are printed.
pw.Widget agencyHeader(Map agency, {required String title, DateTime? at}) {
  String v(String k) => '${agency[k] ?? ''}'.trim();
  const green = PdfColor.fromInt(0xFF2E6420), grey = PdfColors.grey700;
  final name = v('displayName').isNotEmpty ? v('displayName') : v('legalName');
  final address = <String>{for (final k in ['addressLine1', 'addressLine2', 'city', 'district', 'state', 'postalCode']) if (v(k).isNotEmpty) v(k)}.join(', ');
  final lines = [
    if (address.isNotEmpty) address,
    [if (v('phone').isNotEmpty) 'Phone: ${v('phone')}', if (v('email').isNotEmpty) 'Email: ${v('email')}'].join('    '),
    [if (v('gstin').isNotEmpty) 'GSTIN: ${v('gstin')}', if (v('fssaiNumber').isNotEmpty) 'FSSAI: ${v('fssaiNumber')}'].join('    '),
  ].where((x) => x.isNotEmpty);
  final now = at ?? DateTime.now();
  return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
    pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (name.isNotEmpty) pw.Text(name, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        for (final l in lines) pw.Padding(padding: const pw.EdgeInsets.only(top: 2), child: pw.Text(l, style: const pw.TextStyle(fontSize: 9, color: grey))),
      ])),
      pw.SizedBox(width: 12),
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Text(title, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: green)),
        pw.SizedBox(height: 3),
        pw.Text(DateFormat('EEEE').format(now), style: const pw.TextStyle(fontSize: 9, color: grey)),
        pw.Text(DateFormat('d MMM y').format(now), style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
      ]),
    ]),
    pw.Container(margin: const pw.EdgeInsets.only(top: 6, bottom: 12), height: 1.4, color: green),
  ]);
}
