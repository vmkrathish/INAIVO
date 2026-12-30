import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/hero.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'order_prep.dart';
import 'orders_screens.dart' show orderProvider;

/// The administrator's queue of office discount requests: the same API the order screen uses (GET /orders/discount-requests, POST .../decide). Nothing is calculated here.
final discountRequestsProvider = FutureProvider.autoDispose.family<List<Json>, String>((ref, status) => ref.watch(apiProvider).list('/orders/discount-requests', query: {'status': status}));

const _tabs = [('PENDING', 'Waiting'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected'), ('SUPERSEDED', 'Closed')];

class DiscountRequestsScreen extends ConsumerStatefulWidget {
  const DiscountRequestsScreen({super.key});
  @override ConsumerState<DiscountRequestsScreen> createState() => _DiscountRequestsState();
}
class _DiscountRequestsState extends ConsumerState<DiscountRequestsScreen> {
  String _tab = 'PENDING';
  @override
  Widget build(BuildContext context) {
    const title = 'Discount Requests';
    if (!canDo(ref, 'discount:approve')) return const PageScaffold(title: title, child: EmptyState(title: 'Not allowed', body: 'Only an administrator decides discount requests.', icon: Icons.lock_outline));
    final flow = ref.watch(orderFlowProvider);
    if (flow.isLoading) return const PageScaffold(title: title, child: LoadingPanel());
    if (flow.valueOrNull != true) return const PageScaffold(title: title, child: EmptyState(title: 'Not switched on yet', body: 'Order preparation is off, so there are no discount requests to review.', icon: Icons.toggle_off_outlined));
    const subtitle = 'Office staff ask for a discount on an order. Nothing changes on the bill until you decide.';
    return PageScaffold(title: title, header: const HeroBand(title: title, subtitle: subtitle, icon: Icons.sell_outlined, tone: HeroTone.amber),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FilterPills<String>(options: _tabs, value: _tab, tone: HeroTone.amber, onChanged: (v) => setState(() => _tab = v)),
        const SizedBox(height: 12),
        AsyncView<List<Json>>(value: ref.watch(discountRequestsProvider(_tab)), onRetry: () => ref.invalidate(discountRequestsProvider(_tab)), builder: (rows) {
          if (rows.isEmpty) return CalmEmpty(title: _tab == 'PENDING' ? 'Nothing is waiting' : 'Nothing here', body: _tab == 'PENDING' ? 'New requests from office staff appear here.' : 'Requests with this outcome appear here.', icon: Icons.sell_outlined, tone: HeroTone.amber);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_tab == 'PENDING') Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('${rows.length} waiting for your decision.', key: const Key('queue-count'), style: const TextStyle(fontWeight: FontWeight.w600))),
            for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 12), child: _RequestCard(key: ValueKey('${r['id']}:${r['status']}'), request: r, onDecided: () { ref.invalidate(discountRequestsProvider(_tab)); ref.invalidate(orderProvider('${r['orderId']}')); })),
          ]);
        }),
      ]));
  }
}

class _RequestCard extends ConsumerStatefulWidget {
  final Json request; final VoidCallback onDecided;
  const _RequestCard({super.key, required this.request, required this.onDecided});
  @override ConsumerState<_RequestCard> createState() => _RequestCardState();
}
class _RequestCardState extends ConsumerState<_RequestCard> {
  final _note = TextEditingController(); bool _busy = false; String? _error;
  @override void dispose() { _note.dispose(); super.dispose(); }
  Future<void> _decide(bool approve) async {
    setState(() { _busy = true; _error = null; });
    try {
      final r = await ref.read(apiProvider).post('/orders/discount-requests/${widget.request['id']}/decide', {'approve': approve, if (_note.text.trim().isNotEmpty) 'note': _note.text.trim()}) as Json;
      if (mounted) { r['result'] == 'STALE' ? notify(context, 'The order changed after this request, so it was closed. Ask for the discount again.', error: true) : notify(context, approve ? 'Discount approved.' : 'Discount request rejected.'); }
      widget.onDecided();
    } catch (e) { if (mounted) setState(() => _error = failureText(e)); widget.onDecided(); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    final r = widget.request, pending = r['status'] == 'PENDING';
    final what = r['discountType'] == 'PERCENT' ? '${double.tryParse('${r['discountValue']}')?.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}%' : 'Fixed amount';
    return AccentCard(accent: r['status'] == 'APPROVED' ? InaivoColors.forest : r['status'] == 'REJECTED' ? InaivoColors.brick : pending ? HeroTone.amber.bright : InaivoColors.lineStrong, child: Column(key: Key('request-${r['id']}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        InkWell(onTap: () => context.go('/orders/${r['orderId']}'), child: Text(s(r['orderNumber']), style: const TextStyle(fontWeight: FontWeight.w700, color: InaivoColors.forest))), chip('${r['status']}'),
        Text(dateText(r['createdAt'], time: true), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))]),
      const SizedBox(height: 10),
      Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: HeroTone.amber.tint, borderRadius: BorderRadius.circular(12)),
        child: Text('$what · ${money(r['requestedAmount'])} off the bill${r['requestedByName'] != null ? ' · asked by ${r['requestedByName']}' : ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5))),
      if (r['reason'] != null && '${r['reason']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('“${r['reason']}”', style: const TextStyle(color: InaivoColors.inkMuted))),
      if (!pending && (r['decisionNote'] != null || r['decidedAt'] != null)) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${r['decisionNote'] != null ? 'Note: ${r['decisionNote']}' : 'No note.'}${r['decidedAt'] != null ? ' · ${dateText(r['decidedAt'], time: true)}' : ''}${r['status'] == 'APPROVED' && r['appliedAmount'] != null ? ' · applied ${money(r['appliedAmount'])}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
      if (pending) ...[
        const SizedBox(height: 8), TextField(controller: _note, maxLength: 300, maxLines: 2, onChanged: (_) => setState(() {}), decoration: deco('Note (required to reject)', optional: true)),
        ActionRow([actionButton('Approve discount', _busy ? null : () => _decide(true), icon: Icons.check, primary: true, busy: _busy), actionButton('Reject discount', (_busy || _note.text.trim().length < 3) ? null : () => _decide(false), icon: Icons.block, danger: true)]),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      ],
    ]));
  }
}
