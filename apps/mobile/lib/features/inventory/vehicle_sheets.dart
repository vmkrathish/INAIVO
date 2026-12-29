import 'package:flutter/material.dart';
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
    body.add(['${k + 1}. ${s(i['productName'])}', '$c', '$l', '$pieces', if (priced) v == null ? 'no price' : rupees(v)]);
  }
  return reportDocument(agency: agency, title: unload ? 'Unloading sheet' : 'Loading sheet', period: '${s(d['loadNumber'])} · ${dateText(d['loadDate'])}', build: () => [
        pw.Text('Vehicle: ${s(d['vehicleName'])} · ${s(d['registrationNumber'])}    Salesman: ${s(d['salesmanName'])}    Status: ${titleCase(d['status'] as String?)}', style: const pw.TextStyle(fontSize: 8.5)),
        reportHeading('${items.length} products · ${reportCasesText(cases, loose)}'),
        reportTable(['Product', 'Cases', 'Loose', 'Pieces', if (priced) 'Value'], body, [3.2, .8, .8, .9, if (priced) 1.4], total: ['Total', '$cases', '$loose', '', if (priced) rupees(value)], size: 8.5),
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
  final String fileName; final Future<Uint8List> Function(String agency) build;
  const SheetButtons({super.key, required this.fileName, required this.build});
  @override ConsumerState<SheetButtons> createState() => _SheetButtonsState();
}

class _SheetButtonsState extends ConsumerState<SheetButtons> {
  bool _busy = false;
  Future<void> _go(bool download) async {
    setState(() => _busy = true);
    try {
      var agency = 'Vehicle sheet';
      try { final a = await ref.read(agencyProvider.future); agency = '${a['displayName'] ?? a['legalName'] ?? agency}'; } catch (_) {/* the sheet still prints */}
      final bytes = await widget.build(agency), actions = ref.read(pdfActionsProvider);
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

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: OutlinedButton.icon(key: const Key('sheet-view'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)), onPressed: _busy ? null : () => _go(false), icon: const Icon(Icons.visibility_outlined), label: const Text('View sheet'))),
        const SizedBox(width: 10),
        Expanded(child: OutlinedButton.icon(key: const Key('sheet-download'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)), onPressed: _busy ? null : () => _go(true), icon: const Icon(Icons.download_outlined), label: const Text('Download'))),
      ]);
}
