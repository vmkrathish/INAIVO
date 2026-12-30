import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../share/document_share.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../reports/report_pdf.dart';
import 'vehicle_sheets.dart';

/// The counter-style bill for a small roll printer (58 mm or 80 mm): one source of text for the on-screen preview and the printed paper.
/// Every figure is the server's. A figure the server did not send prints as "-", never as zero.
class Receipt {
  final String agency;
  final List<String> agencyLines;
  final String? number, mode, phone;
  final String date, customer;
  final List<String> who;
  final List<(String name, String detail, String amount)> items;
  final List<(String label, String value)> sums, money;
  final String total;
  final bool cancelled;
  const Receipt({required this.agency, this.agencyLines = const [], this.number, required this.date, required this.customer, this.who = const [], required this.items, this.sums = const [],
    required this.total, this.money = const [], this.mode, this.phone, this.cancelled = false});

  /// Not yet billed: shown on screen only.
  bool get preview => number == null;
  String get heading => preview ? 'PREVIEW - NOT A BILL' : cancelled ? 'CANCELLED BILL' : 'BILL';
}

const receiptThanks = 'Thank you! Purchase again.';

/// "4 cases + 9 pieces x ₹970.00/case" as its two halves, so a narrow roll breaks between them and never inside the rate.
List<String> _parts(String detail) {
  final i = detail.indexOf(' x ');
  return i < 0 ? [detail] : [detail.substring(0, i), detail.substring(i + 1)];
}

String receiptMoney(Object? v) {
  final x = double.tryParse('${v ?? ''}');
  return x == null ? '-' : rupees(x);
}

/// Name, address, phone and GSTIN from either the agency profile (camelCase) or the copy stored with a bill (snake_case).
({String name, List<String> lines}) receiptAgency(Map<String, dynamic>? a) {
  String? v(String camel, String snake) { final x = a?[camel] ?? a?[snake]; return x == null || '$x'.trim().isEmpty ? null : '$x'.trim(); }
  final place = [v('locality', 'locality'), v('city', 'city'), v('postalCode', 'postal_code')].whereType<String>().join(', ');
  final street = [v('addressLine1', 'address_line1'), v('addressLine2', 'address_line2')].whereType<String>().join(', ');
  return (name: v('displayName', 'display_name') ?? v('legalName', 'legal_name') ?? 'Bill', lines: [
    if (street.isNotEmpty) street, if (place.isNotEmpty) place,
    if (v('phone', 'phone') != null) 'Phone: ${v('phone', 'phone')}',
    if (v('gstin', 'gstin') != null) 'GSTIN: ${v('gstin', 'gstin')}',
  ]);
}

List<(String, String, String)> receiptItems(List<Json> lines) => [
  for (final l in lines) (s(l['name']), '${describeQty(n(l['pieces']), l['piecesPerCase'] == null ? null : n(l['piecesPerCase']))} x ${receiptMoney(l['casePrice'])}/case', receiptMoney(l['amount']))
];

pw.Widget _dashes() => pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 3), child: pw.Divider(height: 1, thickness: .6, borderStyle: pw.BorderStyle.dashed));

/// The receipt as a roll page of the chosen paper width; the length follows the content.
Future<Uint8List> buildReceiptPdf(Receipt r, {int widthMm = 80, bool compress = true}) async {
  final small = widthMm < 70, base = small ? 7.0 : 8.5;
  final doc = pw.Document(title: r.number ?? 'Preview', compress: compress);
  pw.Widget line(String a, String b, {bool bold = false, double? size}) => pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.Expanded(child: pw.Text(a, style: pw.TextStyle(fontSize: size ?? base, fontWeight: bold ? pw.FontWeight.bold : null))), pw.SizedBox(width: 4),
    pw.Text(b, style: pw.TextStyle(fontSize: size ?? base, fontWeight: bold ? pw.FontWeight.bold : null)),
  ]);
  pw.Widget centre(String t, {bool bold = false, double? size}) => pw.Text(t, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: size ?? base, fontWeight: bold ? pw.FontWeight.bold : null));
  doc.addPage(pw.Page(
    pageTheme: pw.PageTheme(pageFormat: PdfPageFormat(widthMm * PdfPageFormat.mm, double.infinity, marginAll: (small ? 2.5 : 4) * PdfPageFormat.mm), theme: await reportTheme()),
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, mainAxisSize: pw.MainAxisSize.min, children: [
      centre(r.agency, bold: true, size: base + 4),
      for (final a in r.agencyLines) centre(a, size: base - .5),
      _dashes(),
      centre(r.heading, bold: true, size: base + 1),
      if (r.number != null) line('No: ${r.number}', ''),
      line('Date: ${r.date}', ''),
      line('To: ${r.customer}', ''),
      if (r.phone != null) line('Phone: ${r.phone}', ''),
      for (final w in r.who) line(w, ''),
      _dashes(),
      line('Item', 'Amount', bold: true),
      _dashes(),
      for (var k = 0; k < r.items.length; k++) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 2), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Text('${k + 1}. ${r.items[k].$1}', style: pw.TextStyle(fontSize: base, fontWeight: pw.FontWeight.bold)),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: 8),
          pw.Expanded(child: pw.Wrap(spacing: 2.5, children: [for (final t in _parts(r.items[k].$2)) pw.Text(t, style: pw.TextStyle(fontSize: base - .3))])),
          pw.SizedBox(width: 4),
          pw.Text(r.items[k].$3, style: pw.TextStyle(fontSize: base - .3)),
        ]),
      ])),
      _dashes(),
      for (final (a, b) in r.sums) line(a, b),
      pw.SizedBox(height: 2),
      line('TOTAL', r.total, bold: true, size: base + 4),
      if (r.money.isNotEmpty) ...[_dashes(), for (final (a, b) in r.money) line(a, b), if (r.mode != null) line('Payment', r.mode!)],
      _dashes(),
      centre(receiptThanks, size: base),
      pw.SizedBox(height: 14), // room to tear the paper
    ])));
  return doc.save();
}

/// The same bill drawn as a strip of paper on screen.
class ReceiptPaper extends StatelessWidget {
  final Receipt r; final int widthMm;
  const ReceiptPaper(this.r, {super.key, this.widthMm = 80});

  static const _ink = Color(0xFF1B1B1B);
  TextStyle _t({double size = 13, bool bold = false}) => TextStyle(fontSize: size, fontWeight: bold ? FontWeight.w800 : FontWeight.w500, color: _ink, height: 1.3);
  Widget _line(String a, String b, {bool bold = false, double size = 13}) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Expanded(child: Text(a, style: _t(size: size, bold: bold))), const SizedBox(width: 8), Text(b, textAlign: TextAlign.right, style: _t(size: size, bold: bold))]);
  /// One product: quantity and rate on the left, the amount in its own column against the right edge.
  Widget _item(String detail, String amount) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Expanded(child: Padding(padding: const EdgeInsets.only(left: 14), child: Wrap(spacing: 4, children: [for (final t in _parts(detail)) Text(t, style: _t(size: 12))]))),
    const SizedBox(width: 8), Text(amount, textAlign: TextAlign.right, style: _t(size: 12))]);
  Widget _dash() => Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: LayoutBuilder(builder: (_, c) => Text('-' * (c.maxWidth ~/ 5), maxLines: 1, softWrap: false, overflow: TextOverflow.clip, style: const TextStyle(color: Color(0xFF9A9A9A), height: 1, letterSpacing: 1, fontSize: 10))));

  @override
  Widget build(BuildContext context) => Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: widthMm < 70 ? 260 : 340), child: Container(
    key: const Key('receipt-paper'), width: double.infinity, padding: const EdgeInsets.fromLTRB(16, 18, 16, 26),
    decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 14, offset: Offset(0, 5))]),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(r.agency, textAlign: TextAlign.center, style: _t(size: 19, bold: true)),
      for (final a in r.agencyLines) Text(a, textAlign: TextAlign.center, style: _t(size: 11.5)),
      _dash(),
      Text(r.heading, textAlign: TextAlign.center, style: _t(size: 14, bold: true).copyWith(color: r.preview || r.cancelled ? InaivoColors.brick : _ink, letterSpacing: 1.2)),
      const SizedBox(height: 4),
      if (r.number != null) Text('No: ${r.number}', style: _t()),
      Text('Date: ${r.date}', style: _t()),
      Text('To: ${r.customer}', style: _t(bold: true)),
      if (r.phone != null) Text('Phone: ${r.phone}', style: _t()),
      for (final w in r.who) Text(w, style: _t()),
      _dash(),
      _line('Item', 'Amount', bold: true),
      _dash(),
      for (var k = 0; k < r.items.length; k++) Padding(padding: const EdgeInsets.only(bottom: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${k + 1}. ${r.items[k].$1}', style: _t(bold: true)),
        _item(r.items[k].$2, r.items[k].$3),
      ])),
      _dash(),
      for (final (a, b) in r.sums) _line(a, b),
      const SizedBox(height: 4),
      _line('TOTAL', r.total, bold: true, size: 19),
      if (r.money.isNotEmpty) ...[_dash(), for (final (a, b) in r.money) _line(a, b), if (r.mode != null) _line('Payment', r.mode!)],
      _dash(),
      Text(receiptThanks, textAlign: TextAlign.center, style: _t(size: 12)),
    ]))));
}

/// Full-screen look at the receipt before anything goes to paper. A bill that is not made yet can be looked at but not printed.
class ReceiptPreviewScreen extends StatefulWidget {
  final Receipt receipt;
  const ReceiptPreviewScreen(this.receipt, {super.key});
  @override State<ReceiptPreviewScreen> createState() => _ReceiptPreviewState();
}

class _ReceiptPreviewState extends State<ReceiptPreviewScreen> {
  static int _width = 80; // remembered while the app is open: a salesman keeps the same printer
  bool _busy = false;

  Future<void> _send(bool share) async {
    setState(() => _busy = true);
    try {
      final r = widget.receipt, bytes = await buildReceiptPdf(r, widthMm: _width), name = '${r.number}.pdf';
      if (share) {
        if (!mounted) return;
        await shareToCustomer(context, ProviderScope.containerOf(context).read(documentShareProvider), () async => bytes, name, ShareTarget(phone: r.phone, kind: 'bill', company: r.agency));
      } else {
        await Printing.layoutPdf(onLayout: (_) async => bytes, name: name, format: PdfPageFormat(_width * PdfPageFormat.mm, 297 * PdfPageFormat.mm, marginAll: 0), usePrinterSettings: false);
      }
    } catch (e) {
      if (mounted) notify(context, 'Could not print: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.receipt;
    return Scaffold(
      backgroundColor: const Color(0xFFE9ECEA),
      appBar: AppBar(title: Text(r.preview ? 'Bill preview' : 'Print receipt')),
      body: SafeArea(child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 2), child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.center, children: [
          const Text('Paper size'),
          for (final w in [58, 80]) ChoiceChip(key: Key('paper-$w'), label: Text('$w mm'), selected: _width == w, onSelected: (_) => setState(() => _width = w)),
        ])),
        Expanded(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: ReceiptPaper(r, widthMm: _width))),
        Container(width: double.infinity, color: Colors.white, padding: const EdgeInsets.fromLTRB(16, 10, 16, 12), child: r.preview
          ? Column(children: [
              const Text('Printing opens after you confirm the bill.', textAlign: TextAlign.center, style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
              const SizedBox(height: 8),
              OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)), icon: const Icon(Icons.arrow_back), label: const Text('Back to bill'), onPressed: () => Navigator.pop(context)),
            ])
          : Row(children: [
              Expanded(flex: 2, child: FilledButton.icon(key: const Key('receipt-print'), style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), icon: const Icon(Icons.print), label: Text(_busy ? 'Please wait…' : 'Print'), onPressed: _busy ? null : () => _send(false))),
              const SizedBox(width: 10),
              Expanded(child: OutlinedButton.icon(key: const Key('receipt-share'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)), icon: const Icon(Icons.ios_share), label: const Text('Share'), onPressed: _busy ? null : () => _send(true))),
            ])),
      ])),
    );
  }
}
