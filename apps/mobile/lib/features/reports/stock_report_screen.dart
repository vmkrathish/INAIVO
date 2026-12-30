import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../invoices/pdf_actions.dart';
import '../shell/app_shell.dart' show agencyProvider;
import 'report_charts.dart';
import 'report_pdf.dart';
import 'report_qty.dart';

int _i(Object? v) => num.tryParse('${v ?? ''}')?.toInt() ?? 0;

/// One product's stock, with the case size and brand it is shown with.
class StockLine {
  final String name, brand; final int? perCase; final int godown, vehicles, inward, damaged, shortage;
  const StockLine(this.name, this.brand, this.perCase, {required this.godown, required this.vehicles, this.inward = 0, this.damaged = 0, this.shortage = 0});
  int get total => godown + vehicles;
  double get cases => (perCase ?? 0) > 0 ? total / perCase! : total.toDouble();
  String text(int pieces) => reportQtyText(pieces, perCase);
}

/// Report rows joined with the product list: an older server sends no case size or brand on the report itself.
List<StockLine> stockLines(List<Json> report, List<Json> products) {
  final by = {for (final p in products) '${p['id']}': p};
  return [for (final r in report) () {
    final p = by['${r['productId']}'];
    final per = _i(r['casePieces'] ?? p?['piecesPerCase']);
    return StockLine('${r['productName']}', '${p?['brand'] ?? 'No brand'}', per > 0 ? per : null,
        godown: _i(r['godownPieces']), vehicles: _i(r['vehiclePieces']), inward: _i(r['inwardPieces']), damaged: _i(r['damagedPieces']), shortage: _i(r['shortagePieces']));
  }()];
}

/// A vehicle figure holds several products: the server's cases and loose pieces, else the pieces.
String _vehicleQty(Json r, String k) => r['${k}Cases'] == null ? reportCasesText(0, _i(r['${k}Pieces'])) : reportCasesText(_i(r['${k}Cases']), _i(r['${k}Loose']));

/// Several products added: whole cases of each, loose pieces beside them.
String stockSum(Iterable<StockLine> lines, int Function(StockLine) of) {
  var cases = 0, loose = 0;
  for (final l in lines) { final v = of(l); if ((l.perCase ?? 0) > 0) { cases += v ~/ l.perCase!; loose += v % l.perCase!; } else { loose += v; } }
  return reportCasesText(cases, loose);
}

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});
  @override ConsumerState<ReportsScreen> createState() => _ReportsState();
}

class _ReportsState extends ConsumerState<ReportsScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await _go();
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  String _tab = 'products'; String? _from, _to, _brand; int _top = 0; bool _printing = false;
  late Future<(List<Json>, List<Json>)> _f = _go();

  Future<(List<Json>, List<Json>)> _go() async {
    final api = ref.read(apiProvider), tab = _tab;
    final report = await api.list('/inventory/reports/$tab', query: {'from': _from, 'to': _to}..removeWhere((_, v) => v == null));
    final products = <Json>[];
    if (tab == 'products') {
      try {
        for (var offset = 0; ; offset += 500) {
          final page = await api.list('/products', query: {'status': 'APPROVED', 'limit': 500, if (offset > 0) 'offset': offset});
          products.addAll(page);
          if (page.length < 500) break;
        }
      } catch (_) {/* quantities then show as the report sends them */}
    }
    return (report, products);
  }

  void _reload() => setState(() { _f = _go(); });
  bool get _badDates => _from != null && _to != null && _from!.compareTo(_to!) > 0;

  @override
  Widget build(BuildContext context) {
    final approve = canDo(ref, 'inventory:approve');
    return PageScaffold(title: 'Stock Reports', subtitle: 'Where the stock is now, and what moved in the dates you choose.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (approve) const StockIntegrity(),
        ChoiceRow(options: const [('products', 'By product'), ('salesmen', 'By salesman / vehicle')], value: _tab, onChanged: (v) { _tab = v ?? 'products'; _reload(); }), const SizedBox(height: 10),
        DateRangeRow(from: _from, to: _to, onFrom: (d) { _from = d; _reload(); }, onTo: (d) { _to = d; _reload(); }, onClear: () { _from = null; _to = null; _reload(); }),
        if (_badDates) const Padding(padding: EdgeInsets.only(top: 8), child: Text('The start date must be on or before the end date.', style: TextStyle(color: InaivoColors.brick))),
        const SizedBox(height: 14),
        if (!_badDates) FutureBuilder<(List<Json>, List<Json>)>(future: _f, builder: (c, snap) {
          if (snap.connectionState != ConnectionState.done) return const LoadingPanel();
          if (snap.hasError) return ErrorPanel(snap.error!, onRetry: _reload);
          final (report, products) = snap.data!;
          if (report.isEmpty) return const EmptyState(title: 'No data for this period');
          return _tab == 'products' ? _products(stockLines(report, products)) : _vehicles(report);
        }),
      ]));
  }

  Widget _products(List<StockLine> all) {
    final brands = {for (final l in all) l.brand}.toList()..sort();
    final brand = brands.contains(_brand) ? _brand : null;
    final lines = [for (final l in all) if (brand == null || l.brand == brand) l]..sort((a, b) => b.cases.compareTo(a.cases));
    final shown = _top == 0 ? lines : lines.take(_top).toList();
    final most = lines.isEmpty ? 0.0 : lines.first.cases;
    double part(StockLine l, int pieces) => (l.perCase ?? 0) > 0 ? pieces / l.perCase! : pieces.toDouble();
    Widget legend(Color color, String label) => Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))), const SizedBox(width: 5), Text(label, style: const TextStyle(fontSize: 12))]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (brands.length > 1) Padding(padding: const EdgeInsets.only(bottom: 10), child: FilterChips([
        ('All brands', brand == null, () => setState(() => _brand = null)), for (final b in brands) (b, brand == b, () => setState(() => _brand = b))])),
      ReportStats([
        ReportStat('In godown', stockSum(lines, (l) => l.godown), Icons.warehouse_outlined),
        ReportStat('On vehicles', stockSum(lines, (l) => l.vehicles), Icons.local_shipping_outlined),
        ReportStat('Total stock', stockSum(lines, (l) => l.total), Icons.inventory_2_outlined),
        ReportStat('Products', '${lines.length}', Icons.category_outlined),
      ]),
      const SizedBox(height: 12),
      SectionCard(title: _top == 0 ? 'All products' : 'Top $_top products', subtitle: 'Most stock first, compared in cases', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentedButton<int>(key: const Key('stock-top'), showSelectedIcon: false, segments: const [ButtonSegment(value: 3, label: Text('Top 3')), ButtonSegment(value: 5, label: Text('Top 5')), ButtonSegment(value: 0, label: Text('All'))],
          selected: {_top}, onSelectionChanged: (v) => setState(() => _top = v.first)),
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 4, children: [legend(InaivoColors.forest, 'Godown'), legend(chartSoft, 'Vehicles')]),
        const SizedBox(height: 4),
        for (final l in shown) BarRow(name: l.name, value: l.text(l.total), first: part(l, l.godown), second: part(l, l.vehicles), max: most,
          note: ['Godown ${l.text(l.godown)}', 'Vehicles ${l.text(l.vehicles)}', if (l.inward > 0) 'Inward ${l.text(l.inward)}', if (l.damaged > 0) 'Damaged ${l.text(l.damaged)}', if (l.shortage > 0) 'Shortage ${l.text(l.shortage)}'].join(' · ')),
      ])),
      const SizedBox(height: 12),
      _pdfButton(() async => buildStockReport(lines, agency: await _agency(), period: _periodText, brand: brand)),
    ]);
  }

  static const _flows = [('held', 'Held now'), ('loaded', 'Loaded'), ('unloaded', 'Unloaded'), ('sold', 'Sold'), ('returned', 'Returned'), ('damaged', 'Damaged')];

  Widget _vehicles(List<Json> list) {
    final most = list.fold(0, (a, r) => _flows.fold(a, (m, f) => math.max(m, _i(r['${f.$1}Pieces']))));
    String text(Json r, String k) => _vehicleQty(r, k);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final r in list) Padding(padding: const EdgeInsets.only(bottom: 12), child: SectionCard(title: '${s(r['vehicleName'])} · ${s(r['salesmanName'], 'Unassigned')}', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_flows.every((f) => _i(r['${f.$1}Pieces']) == 0)) const Text('Nothing on board and nothing moved in these dates.', style: TextStyle(color: InaivoColors.inkMuted))
        else for (final (k, label) in _flows) BarRow(name: label, value: text(r, k), first: _i(r['${k}Pieces']).toDouble(), max: most.toDouble()),
      ]))),
      _pdfButton(() async => buildVehicleReport(list, agency: await _agency(), period: _periodText)),
    ]);
  }

  String get _periodText {
    String d(String v) => DateFormat('d MMM y').format(DateTime.parse(v));
    return _from == null && _to == null ? 'Stock on ${DateFormat('d MMM y').format(DateTime.now())}' : '${_from == null ? 'Start' : d(_from!)} - ${_to == null ? 'today' : d(_to!)}';
  }

  Future<String> _agency() async {
    try { final a = await ref.read(agencyProvider.future); return '${a['displayName'] ?? a['legalName'] ?? 'Stock report'}'; } catch (_) { return 'Stock report'; }
  }

  Widget _pdfButton(Future<Uint8List> Function() make) => FilledButton.icon(key: const Key('stock-pdf'), style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
      onPressed: _printing ? null : () async {
        setState(() => _printing = true);
        try {
          final bytes = await make();
          if (mounted) await ref.read(pdfActionsProvider).view(context, bytes, 'Stock-report-${DateFormat('yyyy-MM-dd').format(DateTime.now())}.pdf');
        } catch (_) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The report could not be made. Please try again.')));
        } finally {
          if (mounted) setState(() => _printing = false);
        }
      }, icon: const Icon(Icons.picture_as_pdf_outlined), label: Text(_printing ? 'Preparing report…' : 'View report (PDF)'));
}

Future<Uint8List> buildStockReport(List<StockLine> lines, {required String agency, required String period, String? brand, DateTime? now, bool compress = true}) =>
    reportDocument(agency: agency, title: 'Stock report${brand == null ? '' : ' - $brand'}', period: period, now: now, compress: compress, build: () => [
      reportBoxes([
        reportBox('GODOWN', [('Stock', stockSum(lines, (l) => l.godown), true)]),
        reportBox('VEHICLES', [('Stock', stockSum(lines, (l) => l.vehicles), true)]),
        reportBox('TOTAL', [('Stock', stockSum(lines, (l) => l.total), true)]),
      ]),
      reportHeading('By product'),
      reportTable(const ['#', 'Product', 'Brand', 'Godown', 'Vehicles', 'Total', 'Inward', 'Damaged', 'Shortage'], [for (var i = 0; i < lines.length; i++) () {
        final l = lines[i];
        String q(int v) => v == 0 ? '-' : l.text(v);
        return ['${i + 1}', l.name, l.brand, q(l.godown), q(l.vehicles), q(l.total), q(l.inward), q(l.damaged), q(l.shortage)];
      }()], const [16, 100, 58, 70, 62, 70, 56, 46, 46], textColumns: 3,
        total: ['', 'TOTAL (${lines.length})', '', stockSum(lines, (l) => l.godown), stockSum(lines, (l) => l.vehicles), stockSum(lines, (l) => l.total), stockSum(lines, (l) => l.inward), stockSum(lines, (l) => l.damaged), stockSum(lines, (l) => l.shortage)]),
    ]);

Future<Uint8List> buildVehicleReport(List<Json> list, {required String agency, required String period, DateTime? now, bool compress = true}) =>
    reportDocument(agency: agency, title: 'Vehicle stock report', period: period, now: now, compress: compress, build: () => [
      reportTable(const ['Vehicle', 'Salesman', 'Held now', 'Loaded', 'Unloaded', 'Sold', 'Returned', 'Damaged'], [for (final r in list)
        ['${s(r['vehicleName'])}', s(r['salesmanName'], 'Unassigned'), for (final k in const ['held', 'loaded', 'unloaded', 'sold', 'returned', 'damaged']) _vehicleQty(r, k)]],
        const [90, 70, 66, 66, 66, 66, 66, 56], textColumns: 2),
    ]);

final _reconciliationProvider = FutureProvider.autoDispose<Json>((ref) => ref.watch(apiProvider).map('/inventory/reconciliation'));

class StockIntegrity extends ConsumerWidget {
  const StockIntegrity();
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(_reconciliationProvider).when(
    loading: () => const SizedBox.shrink(),
    error: (e, _) => Padding(padding: const EdgeInsets.only(bottom: 14), child: ErrorPanel(e, onRetry: () => ref.invalidate(_reconciliationProvider))),
    data: (r) {
    final ok = r['ok'] == true, bad = rows(r['mismatches']);
    return InfoBanner(tone: ok ? Tone.good : Tone.bad, margin: const EdgeInsets.only(bottom: 14), text: ok ? 'Ledger check passed: ${n(r['checked'])} balances match the ledger.' : '${bad.length} balances do not match the ledger. Contact support before approving more stock changes.');
  });
}
