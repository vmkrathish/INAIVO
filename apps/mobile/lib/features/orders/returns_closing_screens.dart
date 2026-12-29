import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'assigned_returns.dart';
import 'return_detail.dart';
import 'return_request.dart';

export 'closing_screens.dart';   // daily closing lives in its own file

// ---------------------------------------------------------------- Returns
class ReturnsScreen extends ConsumerStatefulWidget {
  final String? presetOrder;
  const ReturnsScreen({super.key, this.presetOrder});
  @override ConsumerState<ReturnsScreen> createState() => _ReturnsState();
}
class _ReturnsState extends ConsumerState<ReturnsScreen> {
  String? _status; int _gen = 0; bool _opened = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_opened && widget.presetOrder != null && canDo(ref, 'return:request')) { _opened = true; WidgetsBinding.instance.addPostFrameCallback((_) => _new()); }
  }
  Future<void> _new() async { final ok = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => NewReturnPage(presetOrder: widget.presetOrder))); if (ok == true && mounted) setState(() => _gen++); }
  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'return:manage'), request = canDo(ref, 'return:request');
    if (!canDo(ref, 'return:read') && canDo(ref, 'return:inspect')) return const AssignedReturnsScreen();
    return PageScaffold(title: 'Returns', subtitle: manage ? 'Decide what happens to returned goods. Only goods you mark as good go back on sale.' : 'Request a return for goods you received.',
      actions: [if (request) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: _new, icon: const Icon(Icons.undo), label: const Text('Request a return'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChoiceRow(options: const [(null, 'All'), ('REQUESTED', 'Requested'), ('APPROVED', 'Approved'), ('COMPLETED', 'Completed'), ('REJECTED', 'Rejected')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_gen$_status'), path: '/returns', query: {'status': _status}..removeWhere((_, v) => v == null), emptyTitle: 'No returns', 
          itemBuilder: (c, r) => RecordCard(title: s(r['returnNumber']), subtitle: [if (manage) s(r['shopName']), 'Order ${s(r['orderNumber'], '-')}'].join(' · '), trailing: chip(r['status'] as String?),
            lines: ['${dateText(r['requestedAt'])} · ${n(r['lineCount'])} ${n(r['lineCount']) == 1 ? 'product' : 'products'} · ${returnQty(r)}${manage && n(r['pendingInspection']) > 0 ? ' · ${r['pendingInspection']} to inspect' : ''}', if (r['reason'] != null) 'Reason: ${r['reason']}'],
            onTap: () async { final ok = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(builder: (_) => ReturnDetailPage(id: '${r['id']}'))); if (ok == true) setState(() => _gen++); })),
      ]));
  }
}
