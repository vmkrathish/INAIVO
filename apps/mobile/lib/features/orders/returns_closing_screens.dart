import 'package:flutter/material.dart';
import '../common/location_name.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

const _outcomeLabel = {'RESTOCK': 'Good: back to stock', 'DAMAGED': 'Damaged', 'REJECTED': 'Rejected', 'PENDING_INSPECTION': 'Needs inspection'};
String signed(int v) => v > 0 ? '+$v' : '$v';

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
  Future<void> _new() async { final ok = await showDialog<bool>(context: context, builder: (_) => _NewReturn(presetOrder: widget.presetOrder)); if (ok == true) setState(() => _gen++); }
  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'return:manage'), request = canDo(ref, 'return:request');
    return PageScaffold(title: 'Returns', subtitle: manage ? 'Decide what happens to returned goods. Only goods you mark as good go back on sale.' : 'Request a return for goods you received.',
      actions: [if (request) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: _new, icon: const Icon(Icons.undo), label: const Text('Request a return'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChoiceRow(options: const [(null, 'All'), ('REQUESTED', 'Requested'), ('APPROVED', 'Approved'), ('COMPLETED', 'Completed'), ('REJECTED', 'Rejected')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_gen$_status'), path: '/returns', query: {'status': _status}..removeWhere((_, v) => v == null), emptyTitle: 'No returns', 
          itemBuilder: (c, r) => RecordCard(title: s(r['returnNumber']), subtitle: '${s(r['shopName'])} · ${s(r['orderNumber'], 'no order')}', trailing: chip(r['status'] as String?),
            lines: ['${dateText(r['requestedAt'])} · ${n(r['lineCount'])} lines · ${whole(r['pieces'])} pieces${n(r['pendingInspection']) > 0 ? ' · ${r['pendingInspection']} to inspect' : ''}', if (r['reason'] != null) 'Reason: ${r['reason']}'],
            onTap: () async { final ok = await showDialog<bool>(context: context, builder: (_) => _ReturnDialog(id: '${r['id']}')); if (ok == true) setState(() => _gen++); })),
      ]));
  }
}

class _ReturnDialog extends ConsumerStatefulWidget {
  final String id;
  const _ReturnDialog({required this.id});
  @override ConsumerState<_ReturnDialog> createState() => _ReturnDialogState();
}
class _ReturnDialogState extends ConsumerState<_ReturnDialog> {
  late final Future<Json> _f = ref.read(apiProvider).map('/returns/${widget.id}'); Future<List<Json>>? _locs;
  final Map<String, String?> _out = {}; String? _loc, _error; final _note = TextEditingController(); bool _busy = false;
  @override void dispose() { _note.dispose(); super.dispose(); }
  Future<void> _save(List<Json> todo) async {
    final decisions = [for (final i in todo) if (_out['${i['id']}'] != null) {'itemId': i['id'], 'outcome': _out['${i['id']}']}];
    if (decisions.isEmpty) { setState(() => _error = 'Choose what happens to at least one item.'); return; }
    if (decisions.any((d) => d['outcome'] == 'RESTOCK' || d['outcome'] == 'DAMAGED') && _loc == null) { setState(() => _error = 'Choose the godown or vehicle the goods go to.'); return; }
    if (decisions.every((d) => d['outcome'] == 'REJECTED') && _note.text.trim().length < 3) { setState(() => _error = 'Add a note explaining why the return is rejected.'); return; }
    setState(() { _busy = true; _error = null; });
    try { await ref.read(apiProvider).post('/returns/${widget.id}/resolve', {'decisions': decisions, if (_loc != null) 'locationId': _loc, if (_note.text.trim().isNotEmpty) 'note': _note.text.trim()}); if (mounted) { notify(context, 'Return updated.'); Navigator.pop(context, true); } }
    catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'return:manage'), admin = canDo(ref, 'user:manage') || canDo(ref, 'inventory:approve');
    if (manage) { _locs ??= ref.read(apiProvider).list('/inventory/locations'); }
    return FutureBuilder<Json>(future: _f, builder: (c, snap) {
      if (snap.hasError) return AlertDialog(content: ErrorPanel(snap.error!), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))]);
      if (!snap.hasData) return const AlertDialog(content: SizedBox(height: 120, child: LoadingPanel()));
      final r = snap.data!, items = rows(r['items']), todo = items.where((i) => i['outcome'] == null || i['outcome'] == 'PENDING_INSPECTION').toList();
      return AlertDialog(title: Text('Return ${s(r['returnNumber'])}'), scrollable: true, content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [chip(r['status'] as String?), Text('${s(r['shopName'])} · ${s(r['orderNumber'], 'no order')} · ${dateText(r['requestedAt'])}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))]),
        if (r['reason'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Reason: ${r['reason']}')),
        if (r['reviewNote'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Office note: ${r['reviewNote']}', style: const TextStyle(color: InaivoColors.slate))),
        if (manage && todo.isNotEmpty && !admin) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Damaged goods are decided by an administrator. Office staff can mark goods as good, rejected or needing inspection.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        for (final i in items) Container(margin: const EdgeInsets.only(top: 10), padding: const EdgeInsets.all(10), decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(10)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w700)), Text('${s(i['productCode'])} · ${whole(i['quantityPieces'])} pieces · ${money(i['unitValue'])} each', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          if (i['outcome'] != null && i['outcome'] != 'PENDING_INSPECTION') Text('${_outcomeLabel[i['outcome']] ?? i['outcome']}${i['location'] != null ? ' · ${locationLabel(i['location'])}' : ''}')
          else if (manage) DropdownButtonFormField<String>(initialValue: _out['${i['id']}'], isExpanded: true, decoration: deco('Decision'), items: [for (final o in _outcomeLabel.keys.where((o) => (o != 'DAMAGED' || admin) && !(o == 'PENDING_INSPECTION' && i['outcome'] == 'PENDING_INSPECTION'))) DropdownMenuItem(value: o, child: Text(_outcomeLabel[o]!))], onChanged: (v) => setState(() => _out['${i['id']}'] = v))
          else Text(i['outcome'] != null ? _outcomeLabel['${i['outcome']}']! : 'Waiting for the agency', style: const TextStyle(color: InaivoColors.inkMuted)),
        ])),
        if (manage && todo.isNotEmpty) ...[
          const SizedBox(height: 10), FutureBuilder<List<Json>>(future: _locs, builder: (c, ls) => DropdownButtonFormField<String>(initialValue: _loc, isExpanded: true, decoration: deco('Goods go to'), items: [for (final l in (ls.data ?? const <Json>[]).where((l) => l['active'] == true)) DropdownMenuItem(value: '${l['id']}', child: Text(s(l['name']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _loc = v))),
          const SizedBox(height: 10), TextField(controller: _note, maxLength: 500, maxLines: 2, decoration: deco('Note')),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      ])), actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')), if (manage && todo.isNotEmpty) FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(130, 44)), onPressed: _busy ? null : () => _save(todo), child: Text(_busy ? 'Saving…' : 'Save decision'))]);
    });
  }
}

class _NewReturn extends ConsumerStatefulWidget {
  final String? presetOrder;
  const _NewReturn({this.presetOrder});
  @override ConsumerState<_NewReturn> createState() => _NewReturnState();
}
class _NewReturnState extends ConsumerState<_NewReturn> {
  String? _order, _error; final _reason = TextEditingController(); final Map<String, TextEditingController> _qty = {}; Future<List<Json>>? _eligible; bool _busy = false;
  late final Future<Json> _orders = ref.read(apiProvider).map('/orders', query: {'limit': 100});
  @override void initState() { super.initState(); _order = widget.presetOrder; if (_order != null) _eligible = ref.read(apiProvider).list('/returns/eligible', query: {'orderId': _order}); }
  @override void dispose() { _reason.dispose(); for (final c in _qty.values) { c.dispose(); } super.dispose(); }
  Future<void> _send(List<Json> elig) async {
    final items = <Json>[];
    for (final i in elig) { final q = int.tryParse(_qty['${i['productId']}']?.text.trim() ?? '') ?? 0; if (q > 0) { if (q > n(i['eligiblePieces'])) { setState(() => _error = '${s(i['productName'])}: you can return at most ${i['eligiblePieces']} pieces.'); return; } items.add({'productId': i['productId'], 'quantityPieces': q}); } }
    if (items.isEmpty) { setState(() => _error = 'Enter the pieces you want to return.'); return; }
    if (_reason.text.trim().length < 3) { setState(() => _error = 'Tell us why you are returning these goods.'); return; }
    setState(() { _busy = true; _error = null; });
    try { final r = await ref.read(apiProvider).post('/returns', {'orderId': _order, 'reason': _reason.text.trim(), 'items': items}) as Json; if (mounted) { notify(context, 'Return ${r['returnNumber']} requested'); Navigator.pop(context, true); } }
    catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('Request a return'), scrollable: true, content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
    FutureBuilder<Json>(future: _orders, builder: (c, snap) {
      final list = rows(snap.data?['items']).where((o) => n(o['fulfilledPieces']) > 0 && o['orderType'] == 'CUSTOMER_ORDER').toList();
      return DropdownButtonFormField<String>(initialValue: list.any((o) => o['id'] == _order) ? _order : null, isExpanded: true, decoration: deco('Order', help: snap.hasError ? 'Orders could not be loaded' : null),
        items: [for (final o in list) DropdownMenuItem(value: '${o['id']}', child: Text('${s(o['orderNumber'])} · ${money(o['payableAmount'] ?? o['grandTotal'])}', overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() { _order = v; _qty.clear(); _eligible = v == null ? null : ref.read(apiProvider).list('/returns/eligible', query: {'orderId': v}); }));
    }),
    if (_eligible != null) FutureBuilder<List<Json>>(future: _eligible, builder: (c, snap) {
      if (snap.hasError) return ErrorPanel(snap.error!);
      if (!snap.hasData) return const LoadingPanel();
      final elig = snap.data!.where((i) => n(i['eligiblePieces']) > 0).toList();
      if (elig.isEmpty) return const EmptyState(title: 'Nothing to return', body: 'Everything delivered on this order has already been returned.', icon: Icons.undo);
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final i in elig) Padding(padding: const EdgeInsets.only(top: 10), child: TextField(controller: _qty.putIfAbsent('${i['productId']}', TextEditingController.new), keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: deco('${s(i['productName'])} (up to ${i['eligiblePieces']} pieces)'))),
        const SizedBox(height: 10), TextField(controller: _reason, maxLength: 500, maxLines: 2, decoration: deco('Reason')),
        if (_error != null) Text(_error!, style: const TextStyle(color: InaivoColors.brick)),
        const SizedBox(height: 8), Align(alignment: Alignment.centerRight, child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(130, 44)), onPressed: _busy ? null : () => _send(elig), child: Text(_busy ? 'Sending…' : 'Send request')))]);
    }),
    if (_error != null && _eligible == null) Text(_error!, style: const TextStyle(color: InaivoColors.brick)),
  ])), actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel'))]);
}

// ---------------------------------------------------------------- Daily closing
class ClosingScreen extends ConsumerStatefulWidget {
  const ClosingScreen({super.key});
  @override ConsumerState<ClosingScreen> createState() => _ClosingState();
}
class _ClosingState extends ConsumerState<ClosingScreen> {
  String _tab = 'OPEN'; int _gen = 0;
  @override
  Widget build(BuildContext context) {
    final submit = canDo(ref, 'closing:submit'), review = canDo(ref, 'closing:review');
    final status = _tab == 'OPEN' ? 'SUBMITTED' : _tab == 'ALL' ? null : _tab;
    return PageScaffold(title: review ? 'Vehicle closings' : 'Daily closing', subtitle: review ? "Compare each vehicle's count with the books. A difference becomes an adjustment that an administrator approves; stock never changes here." : 'Count what is left on your vehicle at the end of the day.',
      actions: [if (submit) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () async { final ok = await showDialog<bool>(context: context, builder: (_) => const _CountDialog()); if (ok == true) setState(() => _gen++); }, icon: const Icon(Icons.check), label: const Text("Start today's count"))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChoiceRow(options: review ? const [('OPEN', 'To review'), ('REVIEWED', 'Reviewed'), ('REJECTED', 'Sent back'), ('ALL', 'All')] : const [('ALL', 'All'), ('REJECTED', 'Sent back')], value: review || _tab != 'OPEN' ? _tab : 'ALL', onChanged: (v) => setState(() => _tab = v ?? 'ALL')), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_gen$_tab'), path: '/closings', query: {'status': status}..removeWhere((_, v) => v == null), emptyTitle: 'No closings here',
          itemBuilder: (c, r) => RecordCard(title: s(r['closingNumber']), subtitle: '${dateText(r['closingDate'])} · ${s(r['vehicleName'])} (${s(r['registrationNumber'])})', trailing: chip(r['stage'] as String?),
            lines: [if (review) s(r['salesmanName']), if (review) n(r['varianceLines']) == 0 ? 'Differences: none' : 'Differences: ${r['varianceLines']} lines · ${signed(n(r['variancePieces']))} pcs'].where((e) => e.isNotEmpty).toList(),
            chips: [if (review && r['status'] == 'SUBMITTED') const StatusChip('Needs review', tone: Tone.wait)],
            onTap: () async { final ok = await showDialog<bool>(context: context, builder: (_) => _ClosingDialog(id: '${r['id']}')); if (ok == true) setState(() => _gen++); })),
      ]));
  }
}

class _ClosingDialog extends ConsumerStatefulWidget {
  final String id;
  const _ClosingDialog({required this.id});
  @override ConsumerState<_ClosingDialog> createState() => _ClosingDialogState();
}
class _ClosingDialogState extends ConsumerState<_ClosingDialog> {
  late final Future<Json> _f = ref.read(apiProvider).map('/closings/${widget.id}'); bool _busy = false;
  Future<void> _decide(bool approve) async {
    String? note;
    if (!approve) { note = await reasonDialog(context, title: 'Send back for a recount?', label: 'Reason', min: 3, confirm: 'Send back', danger: true, body: 'The salesman will be asked to count again.'); if (note == null) return; }
    setState(() => _busy = true);
    try { final r = await ref.read(apiProvider).post('/closings/${widget.id}/review', {'approve': approve, if (note != null) 'note': note}) as Json;
      if (mounted) { notify(context, approve ? (n(r['varianceLines']) > 0 ? 'Reviewed. Adjustments were sent for administrator approval.' : 'Reviewed. No differences.') : 'Sent back for a recount.'); Navigator.pop(context, true); } }
    catch (e) { if (mounted) { notify(context, failureText(e), error: true); setState(() => _busy = false); } }
  }
  @override
  Widget build(BuildContext context) {
    final review = canDo(ref, 'closing:review');
    return FutureBuilder<Json>(future: _f, builder: (c, snap) {
      if (snap.hasError) return AlertDialog(content: ErrorPanel(snap.error!), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))]);
      if (!snap.hasData) return const AlertDialog(content: SizedBox(height: 120, child: LoadingPanel()));
      final d = snap.data!;
      return AlertDialog(title: Text('Closing ${s(d['closingNumber'])}'), scrollable: true, content: SizedBox(width: 480, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [chip(d['stage'] as String?), Text('${s(d['vehicleName'])} · ${s(d['salesmanName'])} · ${dateText(d['submittedAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))]),
        if (d['reviewNote'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Note: ${d['reviewNote']}', style: const TextStyle(color: InaivoColors.slate))), const SizedBox(height: 10),
        if (review) SimpleTable(headers: const ['Product', 'Books say', 'Counted', 'Difference', 'Adjustment'], numeric: const {1, 2, 3}, data: [for (final i in rows(d['items'])) [s(i['productName']), whole(i['expectedPieces']), whole(i['actualPieces']), signed(n(i['variancePieces'])), s(i['adjustmentNumber'])]])
        else Text('Your count was submitted. ${d['stage'] == 'SENT_BACK' ? 'The office asked for a recount.' : d['stage'] == 'CLOSED' ? 'The office has accepted it.' : 'The office will review it.'}', style: const TextStyle(color: InaivoColors.inkMuted)),
      ])), actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')),
        if (review && d['status'] == 'SUBMITTED') ...[OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: InaivoColors.brick), onPressed: _busy ? null : () => _decide(false), child: const Text('Send back')), FilledButton(onPressed: _busy ? null : () => _decide(true), child: const Text('Accept count'))]]);
    });
  }
}

class _CountDialog extends ConsumerStatefulWidget {
  const _CountDialog();
  @override ConsumerState<_CountDialog> createState() => _CountDialogState();
}
class _CountDialogState extends ConsumerState<_CountDialog> {
  late Future<Json> _f = ref.read(apiProvider).map('/closings/preview'); late final Future<List<Json>> _mine = ref.read(apiProvider).list('/inventory/my-vehicles').catchError((_) => <Json>[]); final Map<String, TextEditingController> _qty = {}; final _notes = TextEditingController(); String? _error; bool _busy = false;
  @override void dispose() { _notes.dispose(); for (final c in _qty.values) { c.dispose(); } super.dispose(); }
  Future<void> _submit(Json pv, List<Json> products) async {
    if (products.any((p) => (_qty['${p['productId']}']?.text.trim() ?? '').isEmpty)) { setState(() => _error = 'Enter a count for every product. Enter 0 if none are left.'); return; }
    setState(() { _busy = true; _error = null; });
    try { final r = await ref.read(apiProvider).post('/closings', {'vehicleId': (pv['vehicle'] as Map)['id'], if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), 'lines': [for (final p in products) {'productId': p['productId'], 'actualPieces': int.parse(_qty['${p['productId']}']!.text.trim())}]}) as Json;
      if (mounted) { notify(context, 'Closing ${r['closingNumber']} submitted'); Navigator.pop(context, true); } }
    catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(future: _f, builder: (c, snap) {
    if (snap.hasError) return AlertDialog(content: ErrorPanel(snap.error!), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))]);
    if (!snap.hasData) return const AlertDialog(content: SizedBox(height: 120, child: LoadingPanel()));
    final pv = snap.data!, products = rows(pv['products']), today = (pv['today'] as Map?)?.cast<String, dynamic>();
    Widget body;
    if (pv['vehicle'] == null) { body = const Text('No vehicle is assigned to you.'); }
    else if (today != null) { body = Text("Today's closing (${today['closingNumber']}) is already ${'${today['status']}'.toLowerCase()}."); }
    else { body = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Count the pieces physically on ${s((pv['vehicle'] as Map)['vehicleName'])}. The office compares your count with the books.', style: const TextStyle(color: InaivoColors.inkMuted)),
      for (final p in products) Padding(padding: const EdgeInsets.only(top: 10), child: TextField(controller: _qty.putIfAbsent('${p['productId']}', TextEditingController.new), keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(7)], decoration: deco('${s(p['productName'])} (pieces)'))),
      const SizedBox(height: 10), TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Note (optional)')),
      if (_error != null) Text(_error!, style: const TextStyle(color: InaivoColors.brick))]); }
    final picker = FutureBuilder<List<Json>>(future: _mine, builder: (c, m) {
      final mine = m.data ?? const <Json>[];
      if (mine.length < 2 || pv['vehicle'] == null) return const SizedBox.shrink();
      return Padding(padding: const EdgeInsets.only(bottom: 10), child: ChoiceRow(options: [for (final x in mine) ('${x['id']}', s(x['vehicleName']))], value: '${(pv['vehicle'] as Map)['id']}',
        onChanged: (id) => setState(() { _qty.clear(); _error = null; _f = ref.read(apiProvider).map('/closings/preview', query: {'vehicleId': id}); })));
    });
    return AlertDialog(title: const Text('Count your vehicle'), scrollable: true, content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [picker, body])), actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
      if (pv['vehicle'] != null && today == null) FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(130, 44)), onPressed: _busy ? null : () => _submit(pv, products), child: Text(_busy ? 'Submitting…' : 'Submit count'))]);
  });
}
