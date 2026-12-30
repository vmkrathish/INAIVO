import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'pay_rules.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../inventory/my_stock_views.dart';

num _amt(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0; // amounts arrive as text with paise

class _Heading extends StatelessWidget {
  final String text;
  const _Heading(this.text);
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.fromLTRB(2, 0, 2, 10), child: Text(text, style: InaivoType.textHeading.copyWith(fontSize: 16)));
}

/// One day of a salesman's own collections, and (for today) the delivered bills that still have money pending.
class CollectorDay extends ConsumerStatefulWidget {
  final DateTime day;
  final bool isToday;
  const CollectorDay({super.key, required this.day, required this.isToday});
  @override
  ConsumerState<CollectorDay> createState() => _CollectorDayState();
}

class _CollectorDayState extends ConsumerState<CollectorDay> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final money = await _fetchMoney(), pending = await _fetchPending();
    if (mounted) setState(() { _money = SynchronousFuture(money); _pending = SynchronousFuture(pending); });
  }

  late Future<Json> _money = _fetchMoney();
  late Future<List<Json>> _pending = _fetchPending();

  String get _iso => '${widget.day.year}-${widget.day.month.toString().padLeft(2, '0')}-${widget.day.day.toString().padLeft(2, '0')}';
  Future<Json> _fetchMoney() => ref.read(apiProvider).map('/payments/daily', query: {'date': _iso});
  Future<List<Json>> _fetchPending() async {
    final r = await ref.read(apiProvider).map('/deliveries', query: {'stage': 'delivered', 'limit': 200});
    return [for (final d in rows(r['items'])) if (_due(d) > 0) d];
  }

  static num _due(Map d) => d['invoiceTotal'] == null ? 0 : _amt(d['invoiceTotal']) - _amt(d['paidTotal']) - _amt(d['collectedPending']);

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    FutureBuilder<Json>(future: _money, builder: (c, snap) {
      if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _money = _fetchMoney()));
      if (!snap.hasData) return const LoadingPanel();
      final r = snap.data!, t = (r['totals'] as Map?) ?? const {};
      final pays = [for (final p in rows(r['collectors'])) ...rows(p['payments'])];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LineSalesHero(
          title: widget.isToday ? 'Collected today' : 'Collected on ${dateText(_iso)}', icon: Icons.account_balance_wallet_outlined, total: money(t['total']),
          detail: '${pays.length} ${pays.length == 1 ? 'collection' : 'collections'}${_amt(t['other']) > 0 ? ' · Bank/other ${money(t['other'])}' : ''}',
          cash: money(t['cash']), upi: money(t['upi']), creditLabel: 'To check', credit: money(_amt(t['waiting']) > 0 ? t['waiting'] : '0.00')),
        const SizedBox(height: 14),
        const _Heading('Collections'),
        if (pays.isEmpty) QuietEmpty(widget.isToday ? 'No money collected today yet.' : 'No money collected on this day.'),
        for (final p in pays) Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [LineBillCard(
          shop: s(p['shopName']), number: s(p['invoiceNumber'], ''), who: p['method'] == 'CASH' ? 'Cash' : p['method'] == 'UPI' ? 'UPI' : 'Bank/other',
          icon: p['method'] == 'UPI' ? Icons.qr_code_2 : Icons.payments_outlined, total: money(p['amount']),
          status: p['status'] == 'PENDING' ? 'Not checked yet' : p['status'] == 'CONFIRMED' ? 'Verified' : titleCase('${p['status']}'),
          tone: p['status'] == 'PENDING' ? Tone.wait : p['status'] == 'CONFIRMED' ? Tone.good : Tone.bad),
          if (extraOf(p).isNotEmpty) PayNote(extraOf(p)),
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
          ? const QuietEmpty('Nothing is pending.')
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final d in list) Padding(padding: const EdgeInsets.only(bottom: 10), child: LineBillCard(
                shop: s(d['shopName']), number: s(d['invoiceNumber'], ''), who: 'Paid ${money((_amt(d['paidTotal']) + _amt(d['collectedPending'])).toStringAsFixed(2))}',
                total: money(_due(d).toStringAsFixed(2)), totalColor: InaivoColors.brick, status: 'Pending', tone: Tone.bad,
                onTap: () async { await context.push('/deliveries/${d['id']}'); if (mounted) setState(() { _money = _fetchMoney(); _pending = _fetchPending(); }); })),
            ]));
      }),
    ],
  ]);
}
