import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

num _amt(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0; // amounts arrive as text with paise

/// One day of a salesman's own collections, and (for today) the delivered bills that still have money pending.
class CollectorDay extends ConsumerStatefulWidget {
  final DateTime day;
  final bool isToday;
  const CollectorDay({super.key, required this.day, required this.isToday});
  @override
  ConsumerState<CollectorDay> createState() => _CollectorDayState();
}

class _CollectorDayState extends ConsumerState<CollectorDay> {
  late Future<Json> _money = _fetchMoney();
  late Future<List<Json>> _pending = _fetchPending();

  String get _iso => '${widget.day.year}-${widget.day.month.toString().padLeft(2, '0')}-${widget.day.day.toString().padLeft(2, '0')}';
  Future<Json> _fetchMoney() => ref.read(apiProvider).map('/payments/daily', query: {'date': _iso});
  Future<List<Json>> _fetchPending() async {
    final r = await ref.read(apiProvider).map('/deliveries', query: {'stage': 'delivered', 'limit': 200});
    return [for (final d in rows(r['items'])) if (_due(d) > 0) d];
  }

  static num _due(Map d) => d['invoiceTotal'] == null ? 0 : _amt(d['invoiceTotal']) - _amt(d['paidTotal']) - _amt(d['collectedPending']);

  Widget _row(String a, String b, String c, {bool head = false, Color? last}) {
    final style = TextStyle(fontWeight: head ? FontWeight.w700 : FontWeight.w600, fontSize: head ? 12 : 13.5, color: head ? InaivoColors.inkMuted : InaivoColors.ink);
    return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(flex: 5, child: Text(a, style: style)),
      Expanded(flex: 3, child: Text(b, textAlign: TextAlign.end, style: style)),
      Expanded(flex: 3, child: Text(c, textAlign: TextAlign.end, style: style.copyWith(color: last))),
    ]));
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    FutureBuilder<Json>(future: _money, builder: (c, snap) {
      if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _money = _fetchMoney()));
      if (!snap.hasData) return const LoadingPanel();
      final r = snap.data!, t = (r['totals'] as Map?) ?? const {};
      final pays = [for (final p in rows(r['collectors'])) ...rows(p['payments'])];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(title: '${widget.isToday ? 'Collected today' : 'Collected on ${dateText(_iso)}'}: ${money(t['total'])}', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Cash ${money(t['cash'])} · UPI ${money(t['upi'])}${_amt(t['other']) > 0 ? ' · Bank/other ${money(t['other'])}' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
          if (_amt(t['waiting']) > 0) Text('Waiting for office check ${money(t['waiting'])}', style: const TextStyle(color: InaivoColors.inkMuted)),
        ])),
        const SizedBox(height: 12),
        SectionCard(title: 'Collections', child: pays.isEmpty
          ? Text(widget.isToday ? 'No money collected today yet.' : 'No money collected on this day.')
          : Column(children: [
              _row('Shop', 'Amount', 'Mode', head: true),
              for (final p in pays) _row(
                '${s(p['shopName'])}\n${s(p['invoiceNumber'], '')}${p['status'] == 'PENDING' ? ' · not checked yet' : ''}',
                money(p['amount']), p['method'] == 'CASH' ? 'Cash' : p['method'] == 'UPI' ? 'UPI' : 'Bank/other'),
            ])),
      ]);
    }),
    if (widget.isToday) ...[
      const SizedBox(height: 12),
      FutureBuilder<List<Json>>(future: _pending, builder: (c, snap) {
        if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _pending = _fetchPending()));
        if (!snap.hasData) return const LoadingPanel();
        final list = snap.data!;
        final total = list.fold<num>(0, (a, d) => a + _due(d));
        return SectionCard(key: const Key('pending-money'), title: 'Still pending: ${money(total.toStringAsFixed(2))}', subtitle: 'Delivered bills not fully paid', child: list.isEmpty
          ? const Text('Nothing is pending.')
          : Column(children: [
              _row('Shop', 'Paid', 'Pending', head: true),
              for (final d in list) InkWell(
                onTap: () async { await context.push('/deliveries/${d['id']}'); if (mounted) setState(() { _money = _fetchMoney(); _pending = _fetchPending(); }); },
                child: _row('${s(d['shopName'])}\n${s(d['invoiceNumber'], '')}', money((_amt(d['paidTotal']) + _amt(d['collectedPending'])).toStringAsFixed(2)), money(_due(d).toStringAsFixed(2)), last: InaivoColors.brick)),
            ]));
      }),
    ],
  ]);
}
