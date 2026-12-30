import 'package:flutter/material.dart';
import '../share/document_share.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../invoices/pdf_actions.dart';
import '../reports/report_pdf.dart';
import '../reports/report_qty.dart';
import '../shell/app_shell.dart' show agencyProvider;
import 'load_rounds.dart';
import 'vehicle_day_data.dart';

String rupees(num v) => '₹${NumberFormat.decimalPatternDigits(locale: 'en_IN', decimalDigits: 2).format(v)}';

pw.Widget _signatures() => pw.Padding(padding: const pw.EdgeInsets.only(top: 34), child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text('Salesman signature ______________________', style: const pw.TextStyle(fontSize: 8)), pw.Text('Office signature ______________________', style: const pw.TextStyle(fontSize: 8))]));

/// The sheet of one loading or unloading request, in cases.
Future<Uint8List> buildLoadSheet(Json d, Map<String, (int, double?)> prices, {required String agency}) {
  final items = rows(d['items']), unload = d['direction'] == 'UNLOAD', priced = prices.isNotEmpty;
  var cases = 0, loose = 0; var value = 0.0;
  final body = <List<String>>[];
  for (var k = 0; k < items.length; k++) {
    final i = items[k], per = n(i['piecesPerCase']), pieces = n(i['totalPieces']), price = prices['${i['productId']}']?.$2;
    final c = per > 0 ? pieces ~/ per : 0, l = per > 0 ? pieces % per : pieces;
    cases += c; loose += l;
    final v = price == null ? null : price * pieces / (per > 0 ? per : 1);
    value += v ?? 0;
    body.add(['${k + 1}. ${s(i['productName'])}', '$c', '$l', '$pieces', if (priced) price == null ? 'no price' : rupees(price), if (priced) v == null ? '—' : rupees(v)]);
  }
  return reportDocument(agency: agency, title: unload ? 'Unloading sheet' : 'Loading sheet', period: '${s(d['loadNumber'])} · ${dateText(d['loadDate'])}', build: () => [
        pw.Text('Vehicle: ${s(d['vehicleName'])} · ${s(d['registrationNumber'])}    Salesman: ${s(d['salesmanName'])}    Status: ${titleCase(d['status'] as String?)}', style: const pw.TextStyle(fontSize: 8.5)),
        reportHeading('${items.length} products · ${reportCasesText(cases, loose)}'),
        reportTable(['Product', 'Cases', 'Loose', 'Pieces', if (priced) 'Case rate', if (priced) 'Value'], body, [3.2, .8, .8, .9, if (priced) 1.2, if (priced) 1.4], total: ['Total', '$cases', '$loose', '', if (priced) '', if (priced) rupees(value)], size: 8.5),
        _signatures(),
      ]);
}

/// One loading sheet for a vehicle trip that was loaded more than once: a column per round, then the full quantity, rate and value,
/// and the history of the rounds underneath. With more than three extra rounds the extras share one column.
Future<Uint8List> buildTripSheet(List<Json> rounds, Map<String, (int, double?)> prices, {required String agency}) {
  final products = tripProducts(rounds), priced = prices.isNotEmpty, first = rounds.first;
  final merged = rounds.length > 4;
  final heads = merged ? ['First load', 'Extra'] : [for (var k = 0; k < rounds.length; k++) k == 0 ? 'First load' : 'Extra $k'];
  List<int> split(List<int> p) => merged ? [p.first, p.skip(1).fold(0, (a, b) => a + b)] : p;
  String text(Iterable<(int, int)> x) { final q = tripTotal(x); return reportCasesText(q.cases, q.loose); }
  var value = 0.0;
  final body = <List<String>>[];
  for (var k = 0; k < products.length; k++) {
    final p = products[k], price = prices[p.id]?.$2, v = price == null ? null : price * p.total / (p.per > 0 ? p.per : 1);
    value += v ?? 0;
    body.add(['${k + 1}. ${p.name}', for (final x in split(p.pieces)) x == 0 ? '-' : reportQtyText(x, p.per), reportQtyText(p.total, p.per),
      if (priced) price == null ? 'no price' : rupees(price), if (priced) v == null ? '-' : rupees(v)]);
  }
  final perRound = [for (var c = 0; c < heads.length; c++) text([for (final p in products) (split(p.pieces)[c], p.per)])];
  final all = text([for (final p in products) (p.total, p.per)]);
  return reportDocument(agency: agency, title: 'Loading sheet', period: '${rounds.map((r) => s(r['loadNumber'])).join(', ')} · ${dateText(first['loadDate'])}', build: () => [
        pw.Text('Vehicle: ${s(first['vehicleName'])} · ${s(first['registrationNumber'])}    Salesman: ${s(first['salesmanName'])}', style: const pw.TextStyle(fontSize: 8.5)),
        reportHeading('${products.length} products · $all · ${rounds.length} loadings'),
        reportTable(['Product', ...heads, 'Total', if (priced) 'Case rate', if (priced) 'Value'], body, [2.6, for (final _ in heads) 1.0, 1.1, if (priced) 1.0, if (priced) 1.2],
            total: ['Total', ...perRound, all, if (priced) '', if (priced) rupees(value)], size: 8),
        reportHeading('Loading history'),
        reportTable(['Round', 'Load number', 'Approved', 'Quantity'], [
          for (var k = 0; k < rounds.length; k++) [roundName(k), s(rounds[k]['loadNumber']), rounds[k]['approvedAt'] == null ? '-' : dateText(rounds[k]['approvedAt'], time: true),
            text([for (final i in rows(rounds[k]['items'])) (n(i['totalPieces']), n(i['piecesPerCase']))])]
        ], [1.2, 1.3, 1.6, 1.4], size: 8),
        _signatures(),
      ]);
}

/// The day of one vehicle: taken, returned, went out and its value.
Future<Uint8List> buildVehicleDaySheet(VehicleDay day, Json vehicle, DateTime date, {required String agency}) {
  String q(int pieces, DayRow r) => reportQtyText(pieces, r.per);
  String t((int, int) x) => reportCasesText(x.$1, x.$2);
  return reportDocument(agency: agency, title: 'Vehicle taken and returned', period: DateFormat('d MMM y').format(date), build: () => [
        pw.Text('Vehicle: ${s(vehicle['vehicleName'])} · ${s(vehicle['registrationNumber'])}    Salesman: ${s(vehicle['salesmanName'])}', style: const pw.TextStyle(fontSize: 8.5)),
        pw.SizedBox(height: 6),
        reportBoxes([
          reportBox('Stock', [('Taken', t(day.cases((r) => r.taken)), false), ('Returned', t(day.cases((r) => r.returned)), false), ('Went out', t(day.cases((r) => r.wentOut)), true)]),
          reportBox('Value (retailer price)', [('Went out', rupees(day.value((r) => r.wentOut)), true), ('Delivery recorded', rupees(day.value((r) => r.delivered)), false), ('Not recorded', rupees(day.value((r) => r.notRecorded)), false),
              if (day.collected != null) ('Money received that day', rupees(day.collected!), false)]),
        ]),
        reportHeading('Product wise'),
        reportTable(['Product', 'Taken', 'Returned', 'Went out', 'Delivered', 'Not recorded', 'Value'], [
          for (final r in day.rows) [r.name, q(r.taken, r), q(r.returned, r), q(r.wentOut, r), q(r.delivered, r), q(r.notRecorded, r), r.value(r.wentOut) == null ? 'no price' : rupees(r.value(r.wentOut)!)]
        ], [2.2, 1.2, 1.2, 1.2, 1.2, 1.2, 1.3], total: ['Total', t(day.cases((r) => r.taken)), t(day.cases((r) => r.returned)), t(day.cases((r) => r.wentOut)), t(day.cases((r) => r.delivered)), t(day.cases((r) => r.notRecorded)), rupees(day.value((r) => r.wentOut))]),
        _signatures(),
      ]);
}

/// View and download buttons for a sheet.
class SheetButtons extends ConsumerStatefulWidget {
  final String fileName; final Future<Uint8List> Function(String agency)? build; final Future<Uint8List> Function(Map<String, dynamic> agency)? buildWith;
  final ShareTarget? Function(String company)? customer;   // only for a customer's own document
  const SheetButtons({super.key, required this.fileName, this.build, this.buildWith, this.customer});
  @override ConsumerState<SheetButtons> createState() => _SheetButtonsState();
}

class _SheetButtonsState extends ConsumerState<SheetButtons> {
  bool _busy = false;
  Future<void> _go(bool download) async {
    setState(() => _busy = true);
    try {
      var agency = 'Vehicle sheet';
      var profile = <String, dynamic>{};
      try { profile = await ref.read(agencyProvider.future); agency = '${profile['displayName'] ?? profile['legalName'] ?? agency}'; } catch (_) {/* the sheet still prints */}
      final bytes = widget.buildWith != null ? await widget.buildWith!(profile) : await widget.build!(agency), actions = ref.read(pdfActionsProvider);
      if (!mounted) return;
      if (download) {
        final path = await actions.save(bytes, widget.fileName);
        if (mounted && path != null) notify(context, 'Saved ${widget.fileName}');
      } else {
        await actions.view(context, bytes, widget.fileName);
      }
    } catch (_) {
      if (mounted) notify(context, 'The sheet could not be made. Check your connection and try again.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    var company = 'Agency';
    var profile = <String, dynamic>{};
    try { profile = await ref.read(agencyProvider.future); company = '${profile['displayName'] ?? profile['legalName'] ?? company}'; } catch (_) {/* the file still goes */}
    final to = widget.customer!(company);
    if (to != null && mounted) {
      await shareToCustomer(context, ref.read(documentShareProvider), () => widget.buildWith != null ? widget.buildWith!(profile) : widget.build!(company), widget.fileName, to);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => widget.customer == null ? _buttons() : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _buttons(), const SizedBox(height: 8),
        FilledButton.icon(key: const Key('sheet-whatsapp'), style: FilledButton.styleFrom(minimumSize: const Size(0, 46)), onPressed: _busy ? null : _share, icon: const Icon(Icons.send_outlined), label: const Text('Share on WhatsApp')),
      ]);

  Widget _buttons() => Row(children: [
        Expanded(child: OutlinedButton.icon(key: const Key('sheet-view'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)), onPressed: _busy ? null : () => _go(false), icon: const Icon(Icons.visibility_outlined), label: const Text('View sheet'))),
        const SizedBox(width: 10),
        Expanded(child: OutlinedButton.icon(key: const Key('sheet-download'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)), onPressed: _busy ? null : () => _go(true), icon: const Icon(Icons.download_outlined), label: const Text('Download'))),
      ]);
}
