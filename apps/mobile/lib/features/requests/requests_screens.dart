import 'package:flutter/material.dart';
import '../invoices/pdf_actions.dart';
import 'bill_request_pdf.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/password_policy.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../users/user_form_screen.dart' show routeLookupProvider;

const _billTabs = <(String?, String)>[(null, 'All'), ('DRAFT', 'Draft'), ('SUBMITTED', 'Waiting'), ('APPROVED', 'Approved'), ('FULFILLED', 'Billed'), ('REJECTED', 'Rejected'), ('CANCELLED', 'Cancelled')];
const _billEvents = {'CREATED': 'Draft created', 'UPDATED': 'Draft changed', 'SUBMITTED': 'Sent to the office', 'APPROVED': 'Approved', 'REJECTED': 'Rejected', 'CANCELLED': 'Cancelled', 'POSTED': 'Billed and stock deducted'};
String _event(String? e) => _billEvents[e] ?? titleCase(e);

// ---------------------------------------------------------------- Bill requests
class BillRequestsScreen extends ConsumerStatefulWidget {
  const BillRequestsScreen({super.key});
  @override ConsumerState<BillRequestsScreen> createState() => _BillRequestsState();
}
class _BillRequestsState extends ConsumerState<BillRequestsScreen> {
  String? _status; String _search = '';
  @override
  Widget build(BuildContext context) {
    final reviewer = canDo(ref, 'request:review'), maker = canDo(ref, 'request:bill:create');
    return PageScaffold(title: 'Bill requests', subtitle: reviewer ? 'Salesmen ask the office to bill a shop. Stock is deducted only when you bill it.' : 'Ask the office to bill a shop from your vehicle stock',
      actions: [if (maker) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/bill-requests/new'), icon: const Icon(Icons.add), label: const Text('New request'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(hint: 'Request number or shop', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 10),
        ChoiceRow(options: _billTabs, value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 14),
        PagedList(path: '/bill-requests', query: {'status': _status, 'search': _search}..removeWhere((_, v) => v == null || v == ''), emptyTitle: 'No bill requests', emptyBody: maker ? 'Start one for a shop on your route.' : null,
          header: (raw) => raw['awaitingReview'] != null && reviewer ? Text('${n(raw['awaitingReview'])} waiting for review', style: const TextStyle(fontWeight: FontWeight.w600)) : const SizedBox.shrink(),
          itemBuilder: (c, r) => RecordCard(title: s(r['requestNumber']), subtitle: '${s(r['shopName'])}${reviewer ? ' · ${s(r['salesmanName'])}' : ''}', trailing: chip(r['status'] as String?),
            lines: ['${n(r['lineCount'])} lines · ${whole(r['pieces'])} pieces · ${dateText(r['updatedAt'])}${r['invoiceNumber'] != null ? ' · ${r['invoiceNumber']}' : ''}'], onTap: () => context.go('/bill-requests/${r['id']}'))),
      ]));
  }
}

final billProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) => ref.watch(apiProvider).map('/bill-requests/$id'));

class BillRequestDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const BillRequestDetailScreen({super.key, required this.id});
  @override ConsumerState<BillRequestDetailScreen> createState() => _BillDetailState();
}
class _BillDetailState extends ConsumerState<BillRequestDetailScreen> {
  String? _busy;
  Future<void> _run(String kind, String ok, {Object? body}) async {
    setState(() => _busy = kind);
    await runAction(context, () => ref.read(apiProvider).post('/bill-requests/${widget.id}/$kind', body), success: ok);
    ref.invalidate(billProvider(widget.id));
    if (mounted) setState(() => _busy = null);
  }
  Future<void> _reraise(Json r) async {
    setState(() => _busy = 'reraise');
    try {
      final d = await ref.read(apiProvider).postWith('/bill-requests', {'customerId': r['customerId'], if (r['notes'] != null) 'notes': r['notes'], 'correctsRequestId': r['id'], 'items': [for (final i in rows(r['items'])) {'productId': i['productId'], 'packagingOptionId': i['packagingOptionId'], 'quantity': i['quantity']}]}, headers: {'Idempotency-Key': newKey()}) as Json;
      if (mounted) { notify(context, '${d['requestNumber']} created as a draft. Check it and send it again.'); context.go('/bill-requests/${d['id']}/edit'); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = null); }
  }
  @override
  Widget build(BuildContext context) => AsyncView<Json>(value: ref.watch(billProvider(widget.id)), onRetry: () => ref.invalidate(billProvider(widget.id)), builder: (r) {
    final reviewer = canDo(ref, 'request:review'), maker = canDo(ref, 'request:bill:create'), st = r['status'] as String, owner = maker && !reviewer;
    Widget banner(String text, Color bg, Color fg) => InfoBanner(margin: const EdgeInsets.only(bottom: 12), text: text, tone: bg == InaivoColors.amberTint ? Tone.wait : bg == InaivoColors.brickTint ? Tone.bad : bg == InaivoColors.forestTint ? Tone.good : Tone.info);
    return PageScaffold(title: s(r['requestNumber']), subtitle: '${s(r['shopName'], 'Shop')}${reviewer && r['salesmanName'] != null ? ' · ${r['salesmanName']}' : ''}', actions: [TextButton.icon(onPressed: () => context.go('/bill-requests'), icon: const Icon(Icons.arrow_back), label: const Text('Requests'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (st == 'DRAFT') banner('This is a draft. You can still change it. It is not an invoice and no stock has moved.', InaivoColors.slateTint, InaivoColors.slate),
        if (st == 'SUBMITTED') banner('Waiting for the office. The request is locked while it is reviewed; cancel it and raise a new one to change it.', InaivoColors.amberTint, InaivoColors.amber),
        if (st == 'APPROVED') banner('Approved by ${s(r['reviewedByName'], 'the office')}. Stock is deducted from the vehicle when the office bills it, not before.', InaivoColors.slateTint, InaivoColors.slate),
        if (st == 'FULFILLED') banner('Billed${r['orderNumber'] != null ? ' as ${r['orderNumber']}' : ''}${r['invoiceNumber'] != null ? ' · invoice ${r['invoiceNumber']}' : ''}. Stock was deducted from the vehicle once.', InaivoColors.forestTint, InaivoColors.forest),
        if (st == 'REJECTED') banner('Rejected${r['reviewedByName'] != null ? ' by ${r['reviewedByName']}' : ''}. ${s(r['reviewNote'], '')}', InaivoColors.brickTint, InaivoColors.brick),
        if (st == 'CANCELLED') banner('Cancelled${r['cancelReason'] != null ? ': ${r['cancelReason']}' : '.'}', InaivoColors.amberTint, InaivoColors.amber),
        SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [chip(st), const SizedBox(width: 10), Text('${n(r['lineCount'])} lines · ${whole(r['pieces'])} pieces')]),
          const SizedBox(height: 12),
          ActionRow([
            if (owner && r['editable'] == true) actionButton('Edit draft', () => context.go('/bill-requests/${widget.id}/edit'), icon: Icons.edit_outlined),
            if (owner && st == 'DRAFT') actionButton('Send to the office', () => _run('submit', 'Sent to the office'), icon: Icons.send_outlined, primary: true, busy: _busy == 'submit'),
            if (owner && (st == 'DRAFT' || st == 'SUBMITTED')) actionButton('Cancel', () async { final why = await reasonDialog(context, title: 'Cancel this request?', optional: true, confirm: 'Cancel request', danger: true); if (why != null) _run('cancel', 'Request cancelled', body: {'reason': why.isEmpty ? null : why}); }, icon: Icons.block, danger: true),
            if (owner && (st == 'REJECTED' || st == 'CANCELLED')) actionButton('Correct and raise again', () => _reraise(r), icon: Icons.refresh, busy: _busy == 'reraise'),
            if (reviewer && st == 'SUBMITTED') actionButton('Approve', () async { final note = await reasonDialog(context, title: 'Approve request', label: 'Note', optional: true, confirm: 'Approve'); if (note != null) _run('approve', 'Request approved', body: {'note': note.isEmpty ? null : note}); }, icon: Icons.check, primary: true),
            if (reviewer && st == 'SUBMITTED') actionButton('Reject', () async { final why = await reasonDialog(context, title: 'Reject request', label: 'Reason (shown to the salesman)', min: 3, confirm: 'Reject', danger: true); if (why != null) _run('reject', 'Request rejected', body: {'reason': why}); }, icon: Icons.close, danger: true),
            if (reviewer && st == 'APPROVED') actionButton('Bill and deduct stock', () async { if (await confirmDialog(context, title: 'Bill this request?', body: 'An order is created and stock is deducted from the salesman\'s vehicle once.', confirm: 'Bill and deduct stock')) _run('post', 'Billed; stock deducted'); }, icon: Icons.currency_rupee, primary: true, busy: _busy == 'post'),
            if (reviewer && st == 'APPROVED') actionButton('Cancel', () async { final why = await reasonDialog(context, title: 'Cancel this request?', optional: true, confirm: 'Cancel request', danger: true); if (why != null) _run('cancel', 'Request cancelled', body: {'reason': why.isEmpty ? null : why}); }, icon: Icons.block, danger: true),
            if (st == 'FULFILLED' || st == 'APPROVED') actionButton('Print / save as PDF', () async {
              final messenger = context; setState(() => _busy = 'print');
              try { final bytes = await buildBillRequestPdf(r, date: (v) => dateText(v, time: true)); await ref.read(pdfActionsProvider).print(bytes, billRequestFileName(r['requestNumber'] as String?)); }
              catch (e) { if (messenger.mounted) notify(messenger, failureText(e), error: true); }
              finally { if (mounted) setState(() => _busy = null); } }, icon: Icons.description_outlined, busy: _busy == 'print'),
            if (st == 'FULFILLED' && r['invoiceNumber'] == null && canDo(ref, 'invoice:manage')) actionButton('Create invoice', () async {
              try { final d = await ref.read(apiProvider).postWith('/invoices/from-bill-request/${widget.id}', null, headers: {'Idempotency-Key': newKey()}) as Json; if (context.mounted) context.go('/invoices/${d['id']}'); }
              catch (e) { if (context.mounted) notify(context, failureText(e), error: true); } }, icon: Icons.description_outlined),
          ]),
        ])),
        const SizedBox(height: 16),
        SectionCard(title: 'Products', child: SimpleTable(headers: const ['Product', 'Unit', 'Quantity', 'Pieces'], numeric: const {2, 3}, data: [for (final i in rows(r['items'])) [s(i['productName']) + (i['productCode'] == null ? '' : ' (${i['productCode']})'), s(i['unitName']), '${i['quantity']}', whole(i['pieces'])]])),
        if (r['notes'] != null && '${r['notes']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text('Note: ${r['notes']}', style: const TextStyle(color: InaivoColors.inkMuted))),
        if (r['correctsRequestNumber'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Raised again after ${r['correctsRequestNumber']}.', key: const Key('raised-again'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        const SizedBox(height: 16),
        SectionCard(title: 'History', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final e in rows(r['events'])) Padding(padding: const EdgeInsets.only(bottom: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_event(e['event'] as String?), style: const TextStyle(fontWeight: FontWeight.w600)), Text('${s(e['actorName'], 'Office')} · ${dateText(e['createdAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), if (e['note'] != null) Text('${e['note']}')]))])),
      ]));
  });
}

class _BillLine { final String productId, name, code, unitId, unitName; int qty; _BillLine(this.productId, this.name, this.code, this.unitId, this.unitName, this.qty); }

class BillRequestEditScreen extends ConsumerStatefulWidget {
  final String? id;
  const BillRequestEditScreen({super.key, this.id});
  @override ConsumerState<BillRequestEditScreen> createState() => _BillEditState();
}
class _BillEditState extends ConsumerState<BillRequestEditScreen> {
  final List<_BillLine> _lines = []; String? _customer; final _notes = TextEditingController(); bool _busy = false, _loading = false; Object? _error; String _q = ''; late final String _key = newKey();
  late final Future<List<Json>> _shops = ref.read(apiProvider).list('/sales/customers');
  late Future<List<Json>> _cat = _catalogue();
  Future<List<Json>> _catalogue() => ref.read(apiProvider).list('/orders/catalogue', query: {'inStockOnly': 'true', 'search': _q});
  @override void initState() { super.initState(); if (widget.id != null) _load(); }
  @override void dispose() { _notes.dispose(); super.dispose(); }
  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final d = await ref.read(apiProvider).map('/bill-requests/${widget.id}');
      if (!mounted) return;
      setState(() { _customer = '${d['customerId']}'; _notes.text = s(d['notes'], ''); for (final i in rows(d['items'])) { _lines.add(_BillLine('${i['productId']}', s(i['productName']), s(i['productCode'], ''), '${i['packagingOptionId']}', s(i['unitName']), n(i['quantity']))); } _loading = false; });
    } catch (e) { if (mounted) setState(() { _error = e; _loading = false; }); }
  }
  Future<void> _save(bool submit) async {
    setState(() => _busy = true);
    final body = {'customerId': _customer, if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), 'items': [for (final l in _lines) {'productId': l.productId, 'packagingOptionId': l.unitId, 'quantity': l.qty}]};
    try {
      final api = ref.read(apiProvider);
      Json d = widget.id != null ? await api.put('/bill-requests/${widget.id}', body) as Json : await api.postWith('/bill-requests', body, headers: {'Idempotency-Key': _key}) as Json;
      if (submit) { d = await api.post('/bill-requests/${d['id']}/submit') as Json; }
      ref.invalidate(billProvider('${d['id']}'));
      if (mounted) { notify(context, submit ? 'Sent to the office' : 'Draft saved'); context.go('/bill-requests/${d['id']}'); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    final title = widget.id == null ? 'New bill request' : 'Edit draft';
    if (_loading) return PageScaffold(title: title, child: const LoadingPanel());
    if (_error != null) return PageScaffold(title: title, child: ErrorPanel(_error!, onRetry: _load));
    if (!canDo(ref, 'request:bill:create')) return PageScaffold(title: title, child: const EmptyState(title: 'Not allowed', body: 'Only salesmen raise bill requests.', icon: Icons.lock_outline));
    final ok = _customer != null && _lines.isNotEmpty;
    return PageScaffold(refreshable: false, title: title, subtitle: 'Only what is on your vehicle can be requested.', actions: [TextButton.icon(onPressed: () => context.go('/bill-requests'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(title: 'Shop', child: FutureBuilder<List<Json>>(future: _shops, builder: (c, snap) => DropdownButtonFormField<String>(initialValue: _customer, isExpanded: true, decoration: deco('Sell to', help: snap.hasError ? 'Shops could not be loaded' : null),
          items: [for (final x in snap.data ?? const <Json>[]) DropdownMenuItem(value: '${x['id']}', child: Text('${s(x['shopName'])} · ${s(x['city'], '')}', overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _customer = v)))),
        const SizedBox(height: 16),
        SectionCard(title: 'Your request', child: _lines.isEmpty ? const Text('Add products below.', style: TextStyle(color: InaivoColors.inkMuted)) : Column(children: [for (var i = 0; i < _lines.length; i++) ListTile(contentPadding: EdgeInsets.zero, title: Text(_lines[i].name), subtitle: Text('${_lines[i].qty} × ${_lines[i].unitName}'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'Fewer ${_lines[i].name}', icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() { if (_lines[i].qty > 1) { _lines[i].qty--; } else { _lines.removeAt(i); } })),
            IconButton(tooltip: 'More ${_lines[i].name}', icon: const Icon(Icons.add_circle_outline), onPressed: () => setState(() => _lines[i].qty++))]))])),
        const SizedBox(height: 16),
        SectionCard(title: 'Products on your vehicle', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SearchField(hint: 'Search products', onChanged: (v) => setState(() { _q = v; _cat = _catalogue(); })), const SizedBox(height: 8),
          FutureBuilder<List<Json>>(future: _cat, builder: (c, snap) {
            if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _cat = _catalogue()));
            if (!snap.hasData) return const LoadingPanel();
            if (snap.data!.isEmpty) return const EmptyState(title: 'Nothing matches', body: 'Only products on your vehicle can be requested.');
            return Column(children: [for (final p in snap.data!) for (final u in rows(p['units'])) ListTile(contentPadding: EdgeInsets.zero, title: Text(s(p['name'])), subtitle: Text('${s(u['displayName'])}${p['onVehiclePieces'] != null ? ' · ${p['onVehiclePieces']} pcs on vehicle' : ''}'),
              trailing: OutlinedButton(onPressed: () => setState(() { final i = _lines.indexWhere((l) => l.productId == '${p['productId']}' && l.unitId == '${u['id']}'); if (i >= 0) { _lines[i].qty++; } else { _lines.add(_BillLine('${p['productId']}', s(p['name']), s(p['productCode'], ''), '${u['id']}', s(u['displayName']), 1)); } }), child: const Text('Add')))]);
          }),
        ])),
        const SizedBox(height: 16),
        SectionCard(title: 'Note', child: TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Note for the office (optional)'))),
        const SizedBox(height: 16),
        ActionRow([actionButton(_busy ? 'Saving…' : 'Save draft', ok && !_busy ? () => _save(false) : null, icon: Icons.save_outlined), actionButton('Save and send to the office', ok && !_busy ? () => _save(true) : null, icon: Icons.send_outlined, primary: true)]),
      ]));
  }
}

// ---------------------------------------------------------------- Customer requests
const _custEvents = {'CREATED': 'Request sent', 'APPROVED': 'Approved', 'REJECTED': 'Rejected'};
const _custType = {'NEW_CUSTOMER': 'New customer', 'LOCATION_UPDATE': 'Location update'};

class CustomerRequestsScreen extends ConsumerStatefulWidget {
  const CustomerRequestsScreen({super.key});
  @override ConsumerState<CustomerRequestsScreen> createState() => _CustReqState();
}
class _CustReqState extends ConsumerState<CustomerRequestsScreen> {
  String? _status = 'PENDING', _type; String _search = ''; int _gen = 0;
  @override
  Widget build(BuildContext context) {
    final reviewer = canDo(ref, 'request:review'), maker = canDo(ref, 'request:customer:create');
    return PageScaffold(title: 'Customer requests', subtitle: reviewer ? 'Review new shops and location changes sent by salesmen' : 'Ask the office to add a shop or update its location',
      actions: [if (maker) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () async { final ok = await showDialog<bool>(context: context, builder: (_) => const _CustomerRequestForm()); if (ok == true) setState(() => _gen++); }, icon: const Icon(Icons.add), label: const Text('New request'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(hint: 'Request number or shop', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 10),
        ChoiceRow(options: const [('PENDING', 'Pending'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected'), (null, 'All')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 8),
        ChoiceRow(options: const [(null, 'Any type'), ('NEW_CUSTOMER', 'New customer'), ('LOCATION_UPDATE', 'Location update')], value: _type, onChanged: (v) => setState(() => _type = v)), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_gen'), path: '/customer-requests', query: {'status': _status, 'requestType': _type, 'search': _search}..removeWhere((_, v) => v == null || v == ''), emptyTitle: 'No requests here',
          itemBuilder: (c, r) => RecordCard(title: s(r['requestNumber']), subtitle: '${_custType[r['requestType']] ?? ''} · ${s(r['shopName'] ?? r['customerShopName'])}', trailing: chip(r['status'] as String?),
            lines: ['${s(r['requestedByName'])} · ${dateText(r['requestedAt'])}'], onTap: () async { final changed = await showDialog<bool>(context: context, builder: (_) => _CustomerRequestDialog(id: '${r['id']}', reviewer: reviewer)); if (changed == true) setState(() => _gen++); })),
      ]));
  }
}

class _CustomerRequestDialog extends ConsumerStatefulWidget {
  final String id; final bool reviewer;
  const _CustomerRequestDialog({required this.id, required this.reviewer});
  @override ConsumerState<_CustomerRequestDialog> createState() => _CustomerRequestDialogState();
}
class _CustomerRequestDialogState extends ConsumerState<_CustomerRequestDialog> {
  late final Future<Json> _f = ref.read(apiProvider).map('/customer-requests/${widget.id}'); String? _mode, _route, _error; final _pw = TextEditingController(text: defaultTemporaryPassword), _note = TextEditingController(), _reason = TextEditingController(); bool _busy = false;
  @override void dispose() { _pw.dispose(); _note.dispose(); _reason.dispose(); super.dispose(); }
  Future<void> _go(Json r, bool approve) async {
    if (approve && r['requestType'] == 'NEW_CUSTOMER' && (_route == null || _pw.text.length < minPasswordLength)) { setState(() => _error = 'Choose a route and set a temporary password of at least $minPasswordLength characters.'); return; }
    if (!approve && _reason.text.trim().length < 3) { setState(() => _error = 'Give the salesman a reason (at least 3 characters).'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).post('/customer-requests/${widget.id}/${approve ? 'approve' : 'reject'}', approve ? {if (r['requestType'] == 'NEW_CUSTOMER') ...{'temporaryPassword': _pw.text, if (_route != null) 'routeId': _route}, if (_note.text.trim().isNotEmpty) 'note': _note.text.trim()} : {'reason': _reason.text.trim()});
      if (mounted) { notify(context, approve ? 'Request approved' : 'Request rejected'); Navigator.pop(context, true); }
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(future: _f, builder: (c, snap) {
    if (snap.hasError) return AlertDialog(content: ErrorPanel(snap.error!), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))]);
    if (!snap.hasData) return const AlertDialog(content: SizedBox(height: 120, child: LoadingPanel()));
    final r = snap.data!, isNew = r['requestType'] == 'NEW_CUSTOMER', pending = r['status'] == 'PENDING';
    final facts = <(String, Widget)>[('Type', txt(_custType[r['requestType']])), ('Requested by', txt(r['requestedByName'])), ('Requested', txt(dateText(r['requestedAt'], time: true))),
      if (isNew) ...[('Shop', txt(r['shopName'])), ('Owner', txt(r['ownerName'])), ('Phone', txt(r['phone'])), ('Address', txt([r['address'], r['city'], r['postalCode']].where((e) => e != null && '$e'.isNotEmpty).join(', '))), ('GSTIN', txt(r['gstin']))]
      else ...[('Shop', txt(r['customerShopName'])), ('Current location', txt(r['currentLatitude'] != null ? '${r['currentLatitude']}, ${r['currentLongitude']}' : 'Not recorded'))],
      if (r['latitude'] != null) ('Requested location', txt('${r['latitude']}, ${r['longitude']}')), if (r['notes'] != null) ('Note', txt(r['notes']))];
    return AlertDialog(title: Text(s(r['requestNumber'])), scrollable: true, content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      chip(r['status'] as String?), const SizedBox(height: 8), FactList(facts),
      if (r['status'] == 'REJECTED') Text('Rejected${r['reviewedByName'] != null ? ' by ${r['reviewedByName']}' : ''}. ${s(r['reviewNote'], '')}', style: const TextStyle(color: InaivoColors.brick)),
      if (r['status'] == 'APPROVED') Text('Approved by ${s(r['reviewedByName'], 'the office')}${r['reviewNote'] != null ? ': ${r['reviewNote']}' : '.'}', style: const TextStyle(color: InaivoColors.forest)),
      if (_mode == 'approve') ...[
        if (isNew) ...[const SizedBox(height: 8), ref.watch(routeLookupProvider).when(data: (routes) => DropdownButtonFormField<String>(initialValue: _route, isExpanded: true, decoration: deco('Route'), items: [for (final x in routes) DropdownMenuItem(value: '${x['id']}', child: Text(s(x['name'])))], onChanged: (v) => setState(() => _route = v)),
          loading: () => const LinearProgressIndicator(), error: (e, _) => Text(failureText(e))), const SizedBox(height: 8),
          TextField(controller: _pw, decoration: deco('Temporary password', help: 'The standard temporary password is filled in. Share it with the shop owner; they must change it at first sign-in.'))],
        const SizedBox(height: 8), TextField(controller: _note, maxLength: 300, decoration: deco('Note (optional)'))],
      if (_mode == 'reject') Padding(padding: const EdgeInsets.only(top: 8), child: TextField(controller: _reason, maxLength: 300, maxLines: 2, decoration: deco('Reason (shown to the salesman)'))),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      const SizedBox(height: 10), Text('History', style: InaivoType.textHeading.copyWith(fontSize: 14)),
      for (final e in rows(r['events'])) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${_custEvents[e['event']] ?? titleCase(e['event'] as String?)} · ${s(e['actorName'], 'Office')} · ${dateText(e['createdAt'], time: true)}${e['note'] != null ? ' — ${e['note']}' : ''}', style: const TextStyle(fontSize: 13))),
    ])), actions: [
      if (widget.reviewer && pending && _mode == null) ...[TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')), OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: InaivoColors.brick), onPressed: () => setState(() { _mode = 'reject'; _error = null; }), child: const Text('Reject')), FilledButton(onPressed: () => setState(() { _mode = 'approve'; _error = null; }), child: const Text('Approve'))]
      else if (_mode != null) ...[TextButton(onPressed: _busy ? null : () => setState(() { _mode = null; _error = null; }), child: const Text('Back')), FilledButton(style: FilledButton.styleFrom(backgroundColor: _mode == 'reject' ? InaivoColors.brick : InaivoColors.forest), onPressed: _busy ? null : () => _go(r, _mode == 'approve'), child: Text(_busy ? 'Saving…' : _mode == 'approve' ? 'Confirm approval' : 'Confirm rejection'))]
      else TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')),
    ]);
  });
}

class _CustomerRequestForm extends ConsumerStatefulWidget {
  const _CustomerRequestForm();
  @override ConsumerState<_CustomerRequestForm> createState() => _CustomerRequestFormState();
}
class _CustomerRequestFormState extends ConsumerState<_CustomerRequestForm> {
  String _type = 'NEW_CUSTOMER'; String? _customer, _error; bool _busy = false;
  final _c = {for (final k in ['shopName', 'ownerName', 'phone', 'address', 'city', 'postalCode', 'gstin', 'latitude', 'longitude', 'notes']) k: TextEditingController()};
  late final Future<List<Json>> _shops = ref.read(apiProvider).list('/sales/customers');
  @override void dispose() { for (final c in _c.values) { c.dispose(); } super.dispose(); }
  String _v(String k) => _c[k]!.text.trim();
  Future<void> _send() async {
    final isNew = _type == 'NEW_CUSTOMER';
    if (isNew && (_v('shopName').isEmpty || _v('ownerName').isEmpty || !RegExp(r'^[0-9]{10}$').hasMatch(_v('phone')) || _v('address').isEmpty || _v('city').isEmpty || !RegExp(r'^[0-9]{6}$').hasMatch(_v('postalCode')))) { setState(() => _error = 'Fill the shop, owner, 10-digit phone, address, city and 6-digit PIN.'); return; }
    if (!isNew && (_customer == null || _v('latitude').isEmpty || _v('longitude').isEmpty)) { setState(() => _error = 'Choose the shop and give its location.'); return; }
    setState(() { _busy = true; _error = null; });
    final body = isNew ? {'requestType': _type, 'shopName': _v('shopName'), 'ownerName': _v('ownerName'), 'phone': _v('phone'), 'address': _v('address'), 'city': _v('city'), 'postalCode': _v('postalCode'), if (_v('gstin').isNotEmpty) 'gstin': _v('gstin').toUpperCase(), if (_v('latitude').isNotEmpty && _v('longitude').isNotEmpty) ...{'latitude': _v('latitude'), 'longitude': _v('longitude')}, if (_v('notes').isNotEmpty) 'notes': _v('notes')}
        : {'requestType': _type, 'customerId': _customer, 'latitude': _v('latitude'), 'longitude': _v('longitude'), if (_v('notes').isNotEmpty) 'notes': _v('notes')};
    try { final r = await ref.read(apiProvider).post('/customer-requests', body) as Json; if (mounted) { notify(context, '${r['requestNumber']} sent for review'); Navigator.pop(context, true); } }
    catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) {
    final isNew = _type == 'NEW_CUSTOMER';
    Widget f(String k, String label, {TextInputType? kb, int? max, List<TextInputFormatter>? fmt, String? help}) => Padding(padding: const EdgeInsets.only(top: 10), child: TextField(controller: _c[k], keyboardType: kb, maxLength: max, inputFormatters: fmt, decoration: deco(label, help: help)));
    return AlertDialog(title: const Text('Customer request'), scrollable: true, content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('This only sends a request. The office checks it and the customer record changes only when they approve.', style: TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 10),
      ChoiceRow(options: const [('NEW_CUSTOMER', 'New customer'), ('LOCATION_UPDATE', 'Location update')], value: _type, onChanged: (v) => setState(() { _type = v ?? 'NEW_CUSTOMER'; _error = null; })),
      if (isNew) ...[f('shopName', 'Shop name', max: 200), f('ownerName', 'Owner name', max: 150), f('phone', 'Phone', kb: TextInputType.number, max: 10, fmt: [FilteringTextInputFormatter.digitsOnly], help: '10 digits. Becomes the sign-in number if approved.'),
        f('address', 'Address', max: 500), f('city', 'City', max: 100), f('postalCode', 'PIN code', kb: TextInputType.number, max: 6, fmt: [FilteringTextInputFormatter.digitsOnly]), f('gstin', 'GSTIN (optional)', max: 15)]
      else Padding(padding: const EdgeInsets.only(top: 10), child: FutureBuilder<List<Json>>(future: _shops, builder: (c, snap) => DropdownButtonFormField<String>(initialValue: _customer, isExpanded: true, decoration: deco('Shop', help: snap.hasError ? 'Shops could not be loaded' : null),
        items: [for (final x in snap.data ?? const <Json>[]) DropdownMenuItem(value: '${x['id']}', child: Text('${s(x['shopName'])} · ${s(x['city'], '')}', overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _customer = v)))),
      f('latitude', isNew ? 'Latitude (optional)' : 'New latitude', kb: const TextInputType.numberWithOptions(decimal: true, signed: true)), f('longitude', isNew ? 'Longitude (optional)' : 'New longitude', kb: const TextInputType.numberWithOptions(decimal: true, signed: true)),
      f('notes', 'Note for the office (optional)', max: 500),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
    ])), actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Close')), FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(140, 44)), onPressed: _busy ? null : _send, child: Text(_busy ? 'Sending…' : 'Send for review'))]);
  }
}
