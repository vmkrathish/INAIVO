import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../inventory/stock_card.dart' show StockProductImage;

/// A salesman's returns: only the ones assigned to him, with no prices.
class AssignedReturnsScreen extends ConsumerStatefulWidget {
  const AssignedReturnsScreen({super.key});
  @override ConsumerState<AssignedReturnsScreen> createState() => _AssignedState();
}

class _AssignedState extends ConsumerState<AssignedReturnsScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await _load();
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  late Future<List<Json>> _f = _load();
  Future<List<Json>> _load() => ref.read(apiProvider).list('/returns/assigned');

  @override
  Widget build(BuildContext context) => PageScaffold(title: 'Returns to check', subtitle: 'Returns given to you. See the goods and reply.', child: FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
    if (snap.hasError) return ErrorPanel(snap.error!);
    final list = snap.data;
    if (list == null) return const LoadingPanel();
    if (list.isEmpty) return const Padding(padding: EdgeInsets.all(24), child: Text('No returns are assigned to you.', textAlign: TextAlign.center, style: TextStyle(color: InaivoColors.inkMuted)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final r in list) RecordCard(title: s(r['shopName']), subtitle: '${s(r['returnNumber'])} · ${s(r['reason'], '')}',
        trailing: StatusChip(r['status'] != 'APPROVED' ? 'Closed' : r['inspectedAt'] == null ? 'To check' : 'Replied', tone: Tone.neutral),
        lines: [for (final i in rows(r['items'])) '${s(i['productName'])} · ${describeQty(n(i['quantityPieces']), (i['casePieces'] as num?)?.toInt())}'],
        onTap: () async {
          await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => InspectReturnPage(r: r)));
          if (mounted) setState(() => _f = _load());
        }),
    ]);
  }));
}

class InspectReturnPage extends ConsumerStatefulWidget {
  final Json r;
  const InspectReturnPage({super.key, required this.r});
  @override ConsumerState<InspectReturnPage> createState() => _InspectState();
}

class _InspectState extends ConsumerState<InspectReturnPage> {
  String? _result, _error; late final _note = TextEditingController(text: s(widget.r['inspectionNote'], '')); bool _busy = false;
  @override void initState() { super.initState(); _result = widget.r['inspectionResult'] as String?; }
  @override void dispose() { _note.dispose(); super.dispose(); }

  Future<void> _send() async {
    if (_result == null) { setState(() => _error = 'Choose Good or Bad.'); return; }
    if (_note.text.trim().length < 3) { setState(() => _error = 'Write what you found.'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).post('/returns/assigned/${widget.r['id']}/reply', {'result': _result, 'note': _note.text.trim()});
      if (!mounted) return;
      notify(context, 'Reply sent to the office.');
      Navigator.pop(context);
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.r, open = r['status'] == 'APPROVED';
    Widget option(String key, String title) => Expanded(child: Semantics(selected: _result == key, child: OutlinedButton.icon(key: Key('result-$key'),
      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), backgroundColor: _result == key ? const Color(0xFFEDF4E8) : Colors.white, side: BorderSide(color: _result == key ? InaivoColors.forest : InaivoColors.line, width: _result == key ? 2 : 1)),
      onPressed: open && !_busy ? () => setState(() { _result = key; _error = null; }) : null, icon: Icon(_result == key ? Icons.check_circle : Icons.circle_outlined, size: 18), label: Text(title))));
    return Scaffold(
      appBar: AppBar(centerTitle: false, titleSpacing: 0, title: Text(s(r['returnNumber']), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620), child: ListView(padding: const EdgeInsets.all(16), children: [
        Text(s(r['shopName']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        Text([s(r['city'], ''), s(r['phone'], '')].where((x) => x.isNotEmpty).join(' · '), style: const TextStyle(color: InaivoColors.inkMuted)),
        const SizedBox(height: 6),
        Text('Order ${s(r['orderNumber'], '-')} · Reason: ${s(r['reason'], '-')}'),
        if (r['reviewNote'] != null) Text('Office note: ${r['reviewNote']}', style: const TextStyle(fontWeight: FontWeight.w700)),
        const Divider(height: 28),
        for (final i in rows(r['items'])) Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(children: [
          StockProductImage(productId: '${i['productId']}', name: s(i['productName']), size: 52), const SizedBox(width: 12),
          Expanded(child: Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w700))),
          Text(describeQty(n(i['quantityPieces']), (i['casePieces'] as num?)?.toInt()), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        ])),
        const Divider(height: 28),
        const Text('What did you find?', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 10),
        Row(children: [option('GOOD', 'Goods are good'), const SizedBox(width: 10), option('BAD', 'Goods are bad')]),
        const SizedBox(height: 12),
        TextField(key: const Key('inspect-note'), controller: _note, enabled: open, maxLength: 500, minLines: 3, maxLines: 5, decoration: deco('What you saw').copyWith(counterText: '')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600))),
        const SizedBox(height: 14),
        if (open) FilledButton(key: const Key('inspect-send'), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)), onPressed: _busy ? null : _send, child: Text(_busy ? 'Sending…' : r['inspectedAt'] == null ? 'Send reply' : 'Send again'))
        else const Text('The office has closed this return.', style: TextStyle(color: InaivoColors.inkMuted)),
      ])))),
    );
  }
}
