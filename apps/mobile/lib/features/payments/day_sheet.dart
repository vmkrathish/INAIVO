import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'pay_rules.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../invoices/pdf_actions.dart';
import '../shell/app_shell.dart' show agencyProvider;
import 'day_report.dart' hide Json;

num _n(Object? v) => num.tryParse('${v ?? ''}') ?? 0;

/// The office's sheet for one day: each shop's previous outstanding, today's bill, what was received and the balance, then the bills not yet sent on a vehicle.
class DaySheet extends ConsumerStatefulWidget {
  const DaySheet({super.key});
  @override
  ConsumerState<DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends ConsumerState<DaySheet> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await _fetch();
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  DateTime _day = DateTime.now();
  late Future<Json> _f = _fetch();
  String get _iso => '${_day.year}-${_day.month.toString().padLeft(2, '0')}-${_day.day.toString().padLeft(2, '0')}';
  Future<Json> _fetch() => ref.read(apiProvider).map('/payments/day-sheet', query: {'date': _iso});
  Future<void> _pick() async {
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2026), lastDate: DateTime.now());
    if (d != null && mounted) setState(() { _day = d; _f = _fetch(); });
  }

  bool _making = false;
  Future<void> _report(Json sheet) async {
    setState(() => _making = true);
    try {
      final full = await withBills(ref.read(apiProvider), sheet);
      String agency = 'Daily report';
      try { final a = await ref.read(agencyProvider.future); agency = '${a['displayName'] ?? a['legalName'] ?? agency}'; } catch (_) {/* the report still prints */}
      final bytes = await buildDayReport(full, agency: agency);
      if (mounted) await ref.read(pdfActionsProvider).view(context, bytes, 'Day-report-$_iso.pdf');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The report could not be made. Check your connection and try again.')));
    } finally {
      if (mounted) setState(() => _making = false);
    }
  }

  Widget _cell(String label, Object? value, {Color? color, bool big = false}) => Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 11, color: InaivoColors.inkMuted)),
        FittedBox(fit: BoxFit.scaleDown, child: Text(money(value), style: TextStyle(fontWeight: FontWeight.w800, fontSize: big ? 18 : 14, color: color))),
      ]));

  Widget _figures(Map r, {bool big = false}) => Row(children: [
        _cell('Previous', r['previous'], big: big), const SizedBox(width: 6),
        _cell('Today bill', r['bill'], big: big), const SizedBox(width: 6),
        _cell('Received', r['received'], color: InaivoColors.forest, big: big), const SizedBox(width: 6),
        _cell('Balance', r['balance'], color: _n(r['balance']) > 0 ? InaivoColors.brick : null, big: big),
      ]);

  String _modes(Map r) => [
        if (_n(r['cash']) > 0) 'Cash ${money(r['cash'])}', if (_n(r['upi']) > 0) 'UPI ${money(r['upi'])}', if (_n(r['other']) > 0) 'Bank ${money(r['other'])}',
        if (_n(r['waiting']) > 0) 'To check ${money(r['waiting'])}',
      ].join(' · ');

  Widget _box(Widget child, {Key? key}) => Card(key: key, margin: const EdgeInsets.only(bottom: 8), child: Padding(padding: const EdgeInsets.all(12), child: child));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Day sheet · ${dateText(_iso)}'), actions: [IconButton(tooltip: 'Choose date', onPressed: _pick, icon: const Icon(Icons.calendar_today_outlined))]),
        body: PullToRefresh(child: FutureBuilder<Json>(future: _f, builder: (c, snap) {
          if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _fetch(); }));
          if (!snap.hasData) return const LoadingPanel();
          final r = snap.data!, t = (r['totals'] as Map?) ?? const {}, shops = rows(r['shops']), notSent = rows(r['notSent']);
          return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(12), children: [
            Padding(padding: const EdgeInsets.only(bottom: 8), child: FilledButton.icon(key: const Key('sheet-report'), style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
              onPressed: _making ? null : () => _report(r), icon: const Icon(Icons.picture_as_pdf_outlined), label: Text(_making ? 'Preparing report…' : 'View report (PDF)'))),
            _box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('All shops (${shops.length})', style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8), _figures(t, big: true),
              if (_modes(t).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_modes(t), style: const TextStyle(fontWeight: FontWeight.w700))),
              if (extraOf(t).isNotEmpty) PayNote(extraOf(t)),
            ]), key: const Key('sheet-total')),
            if (shops.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No bills or money on this day.'))),
            for (final x in shops) _box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s(x['shopName']), style: const TextStyle(fontWeight: FontWeight.w800)),
              if (x['invoiceNumbers'] != null) Text('${x['invoiceNumbers']}', style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)),
              const SizedBox(height: 6), _figures(x),
              if (_modes(x).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_modes(x), style: const TextStyle(fontSize: 12.5))),
              if (extraOf(x).isNotEmpty) PayNote(extraOf(x)),
            ])),
            if (notSent.isNotEmpty) ...[
              Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 8), child: Text('Bills not sent on a vehicle (${notSent.length})', style: const TextStyle(fontWeight: FontWeight.w800, color: InaivoColors.brick))),
              _box(Column(children: [for (final x in notSent) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
                    Expanded(child: Text('${s(x['shopName'])}\n${s(x['invoiceNumber'])} · ${dateText(x['date'])}', style: const TextStyle(fontSize: 12.5))),
                    Text(money(x['amount']), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]))])),
            ],
          ]);
        })),
      );
}
