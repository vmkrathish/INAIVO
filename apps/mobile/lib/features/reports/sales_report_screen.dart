import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'report_qty.dart';
import '../invoices/pdf_actions.dart';
import '../shell/app_shell.dart' show agencyProvider;
import 'report_charts.dart';
import 'report_pdf.dart';
import 'sales_data.dart';

/// Cases of several products added: whole cases of each product, loose pieces beside them.
String mixedSales(Iterable<ProductSales> list) {
  var cases = 0, loose = 0;
  for (final p in list) { if (p.perCase > 0) { cases += p.pieces ~/ p.perCase; loose += p.pieces % p.perCase; } else { loose += p.pieces; } }
  return reportCasesText(cases, loose);
}

/// What was sold: a line over days, weeks or months, or across products, with every product listed under it.
class SalesReportScreen extends ConsumerStatefulWidget {
  const SalesReportScreen({super.key});
  @override ConsumerState<SalesReportScreen> createState() => _SalesReportState();
}

class _SalesReportState extends ConsumerState<SalesReportScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    _cache.clear();
    final data = await _go();
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  Period _period = Period.day; DateTime _anchor = DateTime.now(); String? _brand, _product; bool _cases = false, _acrossProducts = false, _printing = false;
  final _cache = <String, Map<String, dynamic>>{};
  late Future<SalesData> _f = _go();
  List<Bucket> get _buckets => buckets(_period, _anchor);
  Future<SalesData> _go() { final b = _buckets; return loadSales(ref.read(apiProvider), b.first.start, b.last.end, _cache); }
  void _reload() => setState(() { _f = _go(); });

  void _move(int dir) {
    final b = _buckets;
    _anchor = switch (_period) {
      Period.day => DateTime(_anchor.year, _anchor.month, _anchor.day + 14 * dir),
      Period.week => DateTime(_anchor.year, _anchor.month, _anchor.day + 56 * dir),
      Period.month => DateTime(b.last.start.year, b.last.start.month + 6 * dir),
    };
    if (_anchor.isAfter(DateTime.now())) _anchor = DateTime.now();
    _reload();
  }

  bool get _latest => _buckets.last.has(DateTime.now());
  String get _range => '${DateFormat('d MMM y').format(_buckets.first.start)} - ${DateFormat('d MMM y').format(_latest ? DateTime.now() : _buckets.last.end)}';

  @override
  Widget build(BuildContext context) => PageScaffold(title: 'Sales Report', subtitle: 'What was billed, by day, week or month and by product.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentedButton<Period>(key: const Key('sales-grain'), showSelectedIcon: false,
          segments: const [ButtonSegment(value: Period.day, label: Text('Daily')), ButtonSegment(value: Period.week, label: Text('Weekly')), ButtonSegment(value: Period.month, label: Text('Monthly'))],
          selected: {_period}, onSelectionChanged: (v) { _period = v.first; _anchor = DateTime.now(); _reload(); }),
        const SizedBox(height: 4),
        Row(children: [
          IconButton(key: const Key('sales-earlier'), tooltip: 'Earlier', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
          Expanded(child: Text(_range, key: const Key('sales-range'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
          IconButton(key: const Key('sales-later'), tooltip: 'Later', onPressed: _latest ? null : () => _move(1), icon: const Icon(Icons.chevron_right)),
        ]),
        FutureBuilder<SalesData>(future: _f, builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const LoadingPanel();
          if (snap.hasError) {
            if (snap.error is StateError) return const Text('There are too many bills in this period to add up on the phone. Choose Daily, or update the server.', style: TextStyle(color: InaivoColors.brick));
            return ErrorPanel(snap.error!, onRetry: _reload);
          }
          return _body(snap.data!);
        }),
      ]));

  Widget _body(SalesData data) {
    final b = _buckets;
    final inRange = [for (final r in data.rows) if (b.any((x) => x.has(r.day))) r];
    final brands = {for (final r in inRange) r.brand}.toList()..sort();
    final brand = brands.contains(_brand) ? _brand : null;
    final rows = [for (final r in inRange) if (brand == null || r.brand == brand) r];
    final products = byProduct(rows);
    final picked = products.where((p) => p.id == _product).firstOrNull;
    double amountOf(ProductSales p) => _cases ? p.cases : p.value / 100;
    double measure(Iterable<SaleRow> list) => _cases ? list.fold(0.0, (a, r) => a + (r.perCase > 0 ? r.pieces / r.perCase : r.pieces)) : list.fold(0, (a, r) => a + r.value) / 100;
    String show(double v) => _cases ? '${v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)} cs' : money(v);
    final bills = data.bills.entries.where((e) => b.any((x) => x.has(e.key))).fold(0, (a, e) => a + e.value);
    final top = [...products]..sort((x, y) => amountOf(y).compareTo(amountOf(x)));
    final labels = _acrossProducts ? [for (final p in top) p.name] : [for (final x in b) x.label];
    final values = _acrossProducts ? [for (final p in top) amountOf(p)] : [for (final x in b) measure(rows.where((r) => x.has(r.day) && (picked == null || r.productId == picked.id)))];
    final maxValue = top.isEmpty ? 0.0 : math.max(0.0, amountOf(top.first));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (brands.length > 1) Padding(padding: const EdgeInsets.only(bottom: 10), child: FilterChips([
        ('All brands', brand == null, () => setState(() { _brand = null; _product = null; })),
        for (final x in brands) (x, brand == x, () => setState(() { _brand = x; _product = null; })),
      ])),
      ReportStats([
        ReportStat('Sales value', money(rows.fold(0, (a, r) => a + r.value) / 100), Icons.currency_rupee),
        ReportStat('Quantity sold', mixedSales(products), Icons.inventory_2_outlined),
        // bills are counted whole, so under a brand filter the brand is shown instead
        brand == null ? ReportStat('Bills', '$bills', Icons.description_outlined) : ReportStat('Brand', brand, Icons.workspace_premium_outlined),
        ReportStat('Products sold', '${products.length}', Icons.category_outlined),
      ]),
      const SizedBox(height: 12),
      if (rows.isEmpty) const EmptyState(title: 'Nothing was billed in this period', icon: Icons.show_chart)
      else ...[
        SectionCard(title: _acrossProducts ? 'Sales by product' : picked == null ? 'Sales over time' : picked.name, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilterChips([('Over time', !_acrossProducts, () => setState(() => _acrossProducts = false)), ('By product', _acrossProducts, () => setState(() => _acrossProducts = true))]),
          FilterChips([('Amount ₹', !_cases, () => setState(() => _cases = false)), ('Cases', _cases, () => setState(() => _cases = true))]),
          const SizedBox(height: 6),
          LineGraph(key: ValueKey('graph-$_acrossProducts-$_cases-${picked?.id}-$brand-${_period.name}'), labels: labels, values: values, format: show, slanted: _acrossProducts),
          if (picked != null && !_acrossProducts) Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setState(() => _product = null), child: const Text('Show all products'))),
        ])),
        const SizedBox(height: 12),
        SectionCard(title: 'Products', subtitle: 'Best seller first. Tap a product to see its own line.', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < top.length; i++) BarRow(key: ValueKey('sold-${top[i].id}'), name: '${i + 1}. ${top[i].name}', value: money(top[i].value / 100),
            first: amountOf(top[i]), max: maxValue, picked: top[i].id == picked?.id,
            note: '${reportQtyText(top[i].pieces, top[i].perCase)}${top[i].free > 0 ? ' · ${reportQtyText(top[i].free, top[i].perCase)} free' : ''} · ${top[i].brand}',
            onTap: () => setState(() { _product = _product == top[i].id ? null : top[i].id; _acrossProducts = false; })),
        ])),
        const SizedBox(height: 12),
        FilledButton.icon(key: const Key('sales-pdf'), style: FilledButton.styleFrom(minimumSize: const Size(0, 46)), onPressed: _printing ? null : () => _print(rows, bills, brand),
          icon: const Icon(Icons.picture_as_pdf_outlined), label: Text(_printing ? 'Preparing report…' : 'View report (PDF)')),
      ],
    ]);
  }

  Future<void> _print(List<SaleRow> rows, int bills, String? brand) async {
    setState(() => _printing = true);
    try {
      var agency = 'Sales report';
      try { final a = await ref.read(agencyProvider.future); agency = '${a['displayName'] ?? a['legalName'] ?? agency}'; } catch (_) {/* prints without the name */}
      final bytes = await buildSalesReport(rows, _buckets, agency: agency, period: _range, brand: brand, bills: brand == null ? bills : null);
      if (mounted) await ref.read(pdfActionsProvider).view(context, bytes, 'Sales-report-${isoDate(_buckets.first.start)}.pdf');
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The report could not be made. Please try again.')));
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }
}

Future<Uint8List> buildSalesReport(List<SaleRow> rows, List<Bucket> columns, {required String agency, required String period, String? brand, int? bills, DateTime? now, bool compress = true}) {
  final products = byProduct(rows);
  final total = rows.fold(0, (a, r) => a + r.value);
  final values = [for (final b in columns) rows.where((r) => b.has(r.day)).fold(0, (a, r) => a + r.value)];
  final peak = values.fold(0, math.max) / 100, step = peak <= 0 ? 1.0 : peak / 4;
  String amount(int p) => money(p / 100).replaceAll('₹', '');
  return reportDocument(agency: agency, title: 'Sales report${brand == null ? '' : ' - $brand'}', period: period, now: now, compress: compress, build: () => [
    reportBoxes([
      reportBox('SALES', [('Value', money(total / 100), true), if (bills != null) ('Bills', '$bills', false)]),
      reportBox('QUANTITY', [('Sold', mixedSales(products), true), ('Products', '${products.length}', false)]),
    ]),
    reportHeading('Sales value over time (₹)'),
    pw.SizedBox(height: 130, child: pw.Chart(
      grid: pw.CartesianGrid(
        xAxis: pw.FixedAxis.fromStrings([for (final b in columns) b.label], marginStart: 14, marginEnd: 14, textStyle: const pw.TextStyle(fontSize: 6)),
        yAxis: pw.FixedAxis([for (var i = 0; i <= 4; i++) step * i], divisions: true, textStyle: const pw.TextStyle(fontSize: 6), format: (v) => v >= 100000 ? '${(v / 100000).toStringAsFixed(1)}L' : v >= 1000 ? '${(v / 1000).toStringAsFixed(1)}k' : '${v.round()}')),
      datasets: [pw.LineDataSet(data: [for (var i = 0; i < values.length; i++) pw.PointChartValue(i.toDouble(), values[i] / 100)], color: PdfColors.black, lineWidth: 1.2, pointSize: 2, drawSurface: false, isCurved: false)],
    )),
    reportHeading('By period'),
    reportTable(const ['Period', 'Quantity', 'Value (₹)'], [for (var i = 0; i < columns.length; i++) if (values[i] != 0)
      [columns[i].label, mixedSales(byProduct(rows.where((r) => columns[i].has(r.day)))), amount(values[i])]], const [2, 3, 2], total: ['TOTAL', mixedSales(products), amount(total)]),
    reportHeading('By product'),
    reportTable(const ['#', 'Product', 'Brand', 'Quantity', 'Free', 'Value (₹)', 'Share'], [for (var i = 0; i < products.length; i++)
      ['${i + 1}', products[i].name, products[i].brand, reportQtyText(products[i].pieces, products[i].perCase), products[i].free > 0 ? reportQtyText(products[i].free, products[i].perCase) : '-',
       amount(products[i].value), total > 0 ? '${(products[i].value * 100 / total).toStringAsFixed(1)}%' : '-']], const [18, 150, 70, 110, 70, 60, 36], textColumns: 3,
      total: ['', 'TOTAL', '', mixedSales(products), '', amount(total), total > 0 ? '100%' : '-']),
  ]);
}
