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
import '../../widgets/shop_map.dart';
import 'customer_request_form.dart';

const _billTabs = <(String?, String)>[(null, 'All'), ('DRAFT', 'Draft'), ('SUBMITTED', 'Waiting'), ('APPROVED', 'Approved'), ('FULFILLED', 'Billed'), ('REJECTED', 'Rejected'), ('CANCELLED', 'Cancelled')];
const _billEvents = {'CREATED': 'Draft created', 'UPDATED': 'Draft changed', 'SUBMITTED': 'Sent to the office', 'APPROVED': 'Approved', 'REJECTED': 'Rejected', 'CANCELLED': 'Cancelled', 'POSTED': 'Billed and stock deducted'};
String _event(String? e) => _billEvents[e] ?? titleCase(e);

// ---------------------------------------------------------------- Bill requests
class BillRequestsScreen extends ConsumerStatefulWidget {
  const BillRequestsScreen({super.key});
  @override ConsumerState<BillRequestsScreen> createState() => _BillRequestsState();
}
class _BillRequestsState extends ConsumerState<BillRequestsScreen> {
  String? _status, _by, _from, _to; String _search = '';
  @override
  Widget build(BuildContext context) {
    final reviewer = canDo(ref, 'request:review'), maker = canDo(ref, 'request:bill:create');
    final people = reviewer ? (ref.watch(requestSalesmenProvider).valueOrNull ?? const <Json>[]) : const <Json>[];
    return PageScaffold(title: 'Bill requests', subtitle: reviewer ? 'Salesmen ask the office to bill a shop. Stock is deducted only when you bill it.' : 'Ask the office to bill a shop from your vehicle stock',
      actions: [if (maker) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/bill-requests/new'), icon: const Icon(Icons.add), label: const Text('New request'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(hint: reviewer ? 'Number, shop, owner, phone or salesman' : 'Request number or shop', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 10),
        ChoiceRow(options: _billTabs, value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 8),
        if (reviewer) Padding(padding: const EdgeInsets.only(bottom: 8), child: SizedBox(width: 240, child: DropdownButtonFormField<String?>(initialValue: _by, isExpanded: true, decoration: deco('Salesman'),
          items: [const DropdownMenuItem<String?>(value: null, child: Text('Everyone')), for (final p in people) DropdownMenuItem<String?>(value: '${p['id']}', child: Text(s(p['fullName']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _by = v)))),
        DateRangeRow(from: _from, to: _to, onFrom: (v) => setState(() => _from = v), onTo: (v) => setState(() => _to = v), onClear: () => setState(() { _from = null; _to = null; })), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_status-$_by-$_from-$_to-$_search'), path: '/bill-requests', query: {'status': _status, 'search': _search, 'salesmanId': _by, 'dateFrom': _from, 'dateTo': _to}..removeWhere((_, v) => v == null || v == ''), emptyTitle: 'No bill requests', emptyBody: maker ? 'Start one for a shop on your route.' : null,
          header: (raw) => Padding(padding: const EdgeInsets.only(bottom: 12), child: ResponsiveGrid(maxColumns: 4, phoneColumns: 2, children: [
            StatTile('Pending approval', n(raw['submitted']), Icons.schedule, tone: StatTone.amber), StatTile('Approved', n(raw['approved']), Icons.check_circle_outline),
            StatTile('Rejected', n(raw['rejected']), Icons.cancel_outlined, tone: StatTone.danger), StatTile('Billed', n(raw['fulfilled']), Icons.receipt_long_outlined, tone: StatTone.teal)])),
          itemBuilder: (c, r) => RecordCard(title: s(r['requestNumber']), subtitle: '${s(r['shopName'])}${reviewer ? ' · ${s(r['salesmanName'])}' : ''}${reviewer && r['createdByName'] != null && r['createdBy'] != r['salesmanId'] ? ' (raised by ${r['createdByName']})' : ''}', trailing: StatusChip(r['status'] == 'SUBMITTED' ? 'Pending approval' : titleCase(r['status'] as String?), tone: toneFor(r['status'] as String?)),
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
        if (st == 'SUBMITTED' && reviewer && r['stockOk'] == false) banner('The salesman\'s vehicle does not hold enough of at least one product. Approving is allowed, but billing will be refused until stock is loaded.', InaivoColors.brickTint, InaivoColors.brick),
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
            if (reviewer && st == 'SUBMITTED') actionButton('Approve', () async { final note = await reasonDialog(context, title: 'Approve request', label: 'Note', optional: true, confirm: 'Approve'); if (note != null) _run('approve', 'Request approved', body: {'reason': note.isEmpty ? null : note}); }, icon: Icons.check, primary: true),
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
        SectionCard(title: 'Products', child: reviewer
          ? SimpleTable(headers: const ['Product', 'Unit', 'Quantity', 'Pieces', 'On vehicle', 'Unit price', 'Line total'], numeric: const {2, 3, 4, 5, 6}, data: [for (final i in rows(r['items'])) [s(i['productName']) + (i['productCode'] == null ? '' : ' (${i['productCode']})'), s(i['unitName']), '${i['quantity']}', whole(i['pieces']), i['availablePieces'] == null ? '—' : whole(i['availablePieces']), i['unitPrice'] == null ? '—' : money(i['unitPrice']), i['lineTotal'] == null ? '—' : money(i['lineTotal'])]])
          : SimpleTable(headers: const ['Product', 'Unit', 'Quantity', 'Pieces'], numeric: const {2, 3}, data: [for (final i in rows(r['items'])) [s(i['productName']) + (i['productCode'] == null ? '' : ' (${i['productCode']})'), s(i['unitName']), '${i['quantity']}', whole(i['pieces'])]])),
        if (reviewer && r['pricing'] is Map && r['pricing']['total'] != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text('Estimated total ${money(r['pricing']['total'])}${n(r['pricing']['unpricedLines']) > 0 ? ' · ${n(r['pricing']['unpricedLines'])} line(s) have no approved price' : ''}', style: const TextStyle(fontWeight: FontWeight.w700))),
        if (r['requestedFor'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Requested for ${r['requestedFor']}', style: const TextStyle(color: InaivoColors.inkMuted))),
        if (r['deliveryNotes'] != null && '${r['deliveryNotes']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Delivery notes: ${r['deliveryNotes']}', style: const TextStyle(color: InaivoColors.inkMuted))),
        if (r['createdByName'] != null && r['createdBy'] != r['salesmanId']) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Raised on behalf by ${r['createdByName']}', style: const TextStyle(color: InaivoColors.inkMuted))),
        if (r['notes'] != null && '${r['notes']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text('Remarks: ${r['notes']}', style: const TextStyle(color: InaivoColors.inkMuted))),
        if (r['correctsRequestNumber'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Raised again after ${r['correctsRequestNumber']}.', key: const Key('raised-again'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        const SizedBox(height: 16),
        SectionCard(title: 'History', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final e in rows(r['events'])) Padding(padding: const EdgeInsets.only(bottom: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_event(e['event'] as String?), style: const TextStyle(fontWeight: FontWeight.w600)), Text('${s(e['actorName'], 'Office')} · ${dateText(e['createdAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), if (e['note'] != null) Text('${e['note']}')]))])),
      ]));
  });
}

class _BillLine { final String productId, name, code, unitId, unitName; final int unitPieces; final String? price; int qty; _BillLine(this.productId, this.name, this.code, this.unitId, this.unitName, this.qty, {this.unitPieces = 1, this.price}); }

class BillRequestEditScreen extends ConsumerStatefulWidget {
  final String? id;
  const BillRequestEditScreen({super.key, this.id});
  @override ConsumerState<BillRequestEditScreen> createState() => _BillEditState();
}
/// A salesman picks from his own vehicle and never sees a price. Office staff raise it on behalf of a chosen salesman (the goods come from
/// that salesman's vehicle) and see the approved price. Either way there is a confirmation step, and nothing creates an invoice.
class _BillEditState extends ConsumerState<BillRequestEditScreen> {
  final List<_BillLine> _lines = []; String? _customer, _salesman, _category, _when; final _notes = TextEditingController(), _delivery = TextEditingController();
  bool _busy = false, _loading = false; Object? _error; String _q = '', _shopQ = ''; late final String _key = newKey();
  Future<List<Json>>? _shops; late Future<List<Json>> _cat = _catalogue();
  bool get _onBehalf => canDo(ref, 'request:review') && canDo(ref, 'request:bill:create');
  Future<List<Json>> _shopList() => _onBehalf
      ? ref.read(apiProvider).map('/customers', query: {'status': 'ACTIVE', 'limit': '50', if (_shopQ.isNotEmpty) 'search': _shopQ}).then((d) => rows(d['items']))
      : ref.read(apiProvider).list('/sales/customers');
  Future<List<Json>> _catalogue() => ref.read(apiProvider).list('/orders/catalogue', query: {'inStockOnly': _onBehalf ? 'false' : 'true', 'search': _q});
  @override void initState() { super.initState(); if (widget.id != null) _load(); }
  @override void dispose() { _notes.dispose(); _delivery.dispose(); super.dispose(); }
  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final d = await ref.read(apiProvider).map('/bill-requests/${widget.id}');
      if (!mounted) return;
      setState(() { _customer = '${d['customerId']}'; _notes.text = s(d['notes'], ''); _delivery.text = s(d['deliveryNotes'], ''); _when = d['requestedFor'] as String?;
        for (final i in rows(d['items'])) { _lines.add(_BillLine('${i['productId']}', s(i['productName']), s(i['productCode'], ''), '${i['packagingOptionId']}', s(i['unitName']), n(i['quantity']), unitPieces: n(i['quantity']) > 0 ? (n(i['pieces']) / n(i['quantity'])).round() : 1)); } _loading = false; });
    } catch (e) { if (mounted) setState(() { _error = e; _loading = false; }); }
  }
  double get _total => _lines.fold(0.0, (t, l) => t + (double.tryParse(l.price ?? '') ?? 0) * l.qty);
  bool get _priced => _lines.isNotEmpty && _lines.every((l) => l.price != null);
  String? _problem() {
    if (_onBehalf && widget.id == null && _salesman == null) return 'Choose the salesman whose vehicle will supply this.';
    if (_customer == null) return 'Choose the shop.';
    if (_lines.isEmpty) return 'Add at least one product.';
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (_when != null && _when!.compareTo(today) < 0) return 'The requested date cannot be in the past.';
    return null;
  }
  Future<void> _save(bool submit) async {
    setState(() => _busy = true);
    final body = {'customerId': _customer, if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), if (_delivery.text.trim().isNotEmpty) 'deliveryNotes': _delivery.text.trim(), if (_when != null) 'requestedFor': _when,
      if (_onBehalf && widget.id == null) 'salesmanId': _salesman, 'items': [for (final l in _lines) {'productId': l.productId, 'packagingOptionId': l.unitId, 'quantity': l.qty}]};
    try {
      final api = ref.read(apiProvider);
      Json d = widget.id != null ? await api.put('/bill-requests/${widget.id}', body) as Json : await api.postWith('/bill-requests', body, headers: {'Idempotency-Key': _key}) as Json;
      if (submit && d['status'] == 'DRAFT') { d = await api.post('/bill-requests/${d['id']}/submit') as Json; }
      ref.invalidate(billProvider('${d['id']}'));
      if (mounted) { notify(context, submit ? '${d['requestNumber']} sent for approval' : 'Draft saved'); context.go('/bill-requests/${d['id']}'); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _review() async {
    final why = _problem();
    if (why != null) { notify(context, why, error: true); return; }
    final shops = await (_shops ?? _shopList());
    final shop = shops.where((x) => '${x['id']}' == _customer).map((x) => s(x['shopName'])).firstOrNull ?? '—';
    if (!mounted) return;
    final ok = await confirmDialog(context, title: 'Confirm bill request', confirm: 'Confirm and send', body: [
      'Shop: $shop', if (_onBehalf && _salesman != null) 'Salesman: ${(ref.read(requestSalesmenProvider).valueOrNull ?? const <Json>[]).where((p) => '${p['id']}' == _salesman).map((p) => s(p['fullName'])).firstOrNull ?? '—'}',
      for (final l in _lines) '${l.qty} × ${l.unitName} ${l.name} (${l.qty * l.unitPieces} pieces)', if (_priced) 'Estimated total ${money(_total.toStringAsFixed(2))}', if (_when != null) 'Requested for $_when',
      'Sending does not create an invoice. The office approves it first.'].join('\n'));
    if (ok) _save(true);
  }
  @override
  Widget build(BuildContext context) {
    final title = widget.id == null ? 'New bill request' : 'Edit draft';
    if (_loading) return PageScaffold(title: title, child: const LoadingPanel());
    if (_error != null) return PageScaffold(title: title, child: ErrorPanel(_error!, onRetry: _load));
    if (!canDo(ref, 'request:bill:create')) return PageScaffold(title: title, child: const EmptyState(title: 'Not allowed', body: 'Only salesmen and office staff raise bill requests.', icon: Icons.lock_outline));
    final onBehalf = _onBehalf, ok = _customer != null && _lines.isNotEmpty;
    _shops ??= _shopList();
    final people = onBehalf ? (ref.watch(requestSalesmenProvider).valueOrNull ?? const <Json>[]) : const <Json>[];
    return PageScaffold(refreshable: false, title: title, subtitle: onBehalf ? 'Raise a request for a salesman. The goods come from that salesman\'s vehicle.' : 'Only what is on your vehicle can be requested.', actions: [TextButton.icon(onPressed: () => context.go('/bill-requests'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(title: onBehalf ? 'Salesman and shop' : 'Shop', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (onBehalf && widget.id == null) ...[DropdownButtonFormField<String>(initialValue: _salesman, isExpanded: true, decoration: deco('Salesman'), items: [for (final p in people) DropdownMenuItem(value: '${p['id']}', child: Text(s(p['fullName'])))], onChanged: (v) => setState(() => _salesman = v)), const SizedBox(height: 10)],
          if (onBehalf) ...[SearchField(hint: 'Search shop, owner, phone or customer ID', onChanged: (v) => setState(() { _shopQ = v; _shops = _shopList(); })), const SizedBox(height: 10)],
          FutureBuilder<List<Json>>(future: _shops, builder: (c, snap) {
            final list = snap.data ?? const <Json>[];
            return DropdownButtonFormField<String>(initialValue: list.any((x) => '${x['id']}' == _customer) ? _customer : null, isExpanded: true, decoration: deco('Sell to', help: snap.hasError ? 'Shops could not be loaded. ${failureText(snap.error!)}' : null),
              items: [for (final x in list) DropdownMenuItem(value: '${x['id']}', child: Text('${s(x['shopName'])} · ${s(x['ownerName'], '')} · ${s(x['customerCode'] ?? x['city'], '')}', overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _customer = v));
          })])),
        const SizedBox(height: 16),
        SectionCard(title: 'Your request', child: _lines.isEmpty ? const Text('Add products below.', style: TextStyle(color: InaivoColors.inkMuted)) : Column(children: [for (var i = 0; i < _lines.length; i++) ListTile(contentPadding: EdgeInsets.zero, title: Text(_lines[i].name),
          subtitle: Text('${_lines[i].qty} × ${_lines[i].unitName}${_lines[i].price != null ? ' · ${money((double.parse(_lines[i].price!) * _lines[i].qty).toStringAsFixed(2))}' : ''}'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'Fewer ${_lines[i].name}', icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() { if (_lines[i].qty > 1) { _lines[i].qty--; } else { _lines.removeAt(i); } })),
            IconButton(tooltip: 'More ${_lines[i].name}', icon: const Icon(Icons.add_circle_outline), onPressed: () => setState(() => _lines[i].qty++))]))])),
        if (_priced) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Estimated total ${money(_total.toStringAsFixed(2))}', style: const TextStyle(fontWeight: FontWeight.w700))),
        const SizedBox(height: 16),
        SectionCard(title: onBehalf ? 'Products' : 'Products on your vehicle', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SearchField(hint: 'Search products', onChanged: (v) => setState(() { _q = v; _cat = _catalogue(); })), const SizedBox(height: 8),
          FutureBuilder<List<Json>>(future: _cat, builder: (c, snap) {
            if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _cat = _catalogue()));
            if (!snap.hasData) return const LoadingPanel();
            final cats = {for (final p in snap.data!) if (p['category'] != null) '${p['category']}'}.toList()..sort();
            final items = [for (final p in snap.data!) if (_category == null || p['category'] == _category) p];
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (cats.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: DropdownButtonFormField<String?>(initialValue: cats.contains(_category) ? _category : null, isExpanded: true, decoration: deco('Category'),
                items: [const DropdownMenuItem<String?>(value: null, child: Text('All categories')), for (final k in cats) DropdownMenuItem<String?>(value: k, child: Text(k))], onChanged: (v) => setState(() => _category = v))),
              if (items.isEmpty) const EmptyState(title: 'Nothing matches', body: 'Only approved products can be requested.')
              else for (final p in items) for (final u in rows(p['units'])) ListTile(contentPadding: EdgeInsets.zero, title: Text(s(p['name'])),
                subtitle: Text([s(p['productCode'], ''), if (p['brand'] != null) '${p['brand']}', if (p['category'] != null) '${p['category']}', s(u['displayName']), if (!onBehalf && p['onVehiclePieces'] != null) '${p['onVehiclePieces']} pcs on vehicle', if (onBehalf && u['unitPrice'] != null) money(u['unitPrice'])].where((e) => e.isNotEmpty).join(' · ')),
                trailing: OutlinedButton(onPressed: () => setState(() { final i = _lines.indexWhere((l) => l.productId == '${p['productId']}' && l.unitId == '${u['id']}');
                  if (i >= 0) { _lines[i].qty++; } else { _lines.add(_BillLine('${p['productId']}', s(p['name']), s(p['productCode'], ''), '${u['id']}', s(u['displayName']), 1, unitPieces: n(u['pieceQuantity']), price: onBehalf ? u['unitPrice'] as String? : null)); } }), child: const Text('Add')))]);
          }),
        ])),
        const SizedBox(height: 16),
        SectionCard(title: 'Delivery', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), icon: const Icon(Icons.event, size: 18), label: Text(_when == null ? 'Requested delivery date (optional)' : 'Requested for $_when'), onPressed: () async { final d = await pickIsoDate(context, initial: _when); if (d != null) setState(() => _when = d); }),
          if (_when != null) Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setState(() => _when = null), child: const Text('Clear date'))),
          const SizedBox(height: 8), TextField(controller: _delivery, maxLength: 500, maxLines: 2, decoration: deco('Delivery notes (optional)')), const SizedBox(height: 8),
          TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Remarks for the office (optional)'))])),
        const SizedBox(height: 16),
        ActionRow([if (!(onBehalf && widget.id == null)) actionButton(_busy ? 'Saving…' : 'Save draft', ok && !_busy ? () => _save(false) : null, icon: Icons.save_outlined), actionButton('Review and send', !_busy ? _review : null, icon: Icons.send_outlined, primary: true)]),
      ]));
  }
}

// ---------------------------------------------------------------- Customer requests
const _custEvents = {'CREATED': 'Request sent', 'SUBMITTED': 'Submitted', 'EDITED': 'Edited', 'RETURNED': 'Returned for correction', 'RESUBMITTED': 'Corrected and sent again', 'APPROVED': 'Approved', 'REJECTED': 'Rejected'};
const _custType = {'NEW_CUSTOMER': 'New customer', 'LOCATION_UPDATE': 'Location update'};
String _custStatus(String? v) => v == 'PENDING' ? 'Pending approval' : v == 'RETURNED' ? 'Returned for correction' : titleCase(v);

class CustomerRequestsScreen extends ConsumerStatefulWidget {
  const CustomerRequestsScreen({super.key});
  @override ConsumerState<CustomerRequestsScreen> createState() => _CustReqState();
}
class _CustReqState extends ConsumerState<CustomerRequestsScreen> {
  String? _status = 'PENDING', _type, _route, _by, _from, _to; String _search = ''; int _gen = 0;
  @override
  Widget build(BuildContext context) {
    final reviewer = canDo(ref, 'request:review'), maker = canDo(ref, 'request:customer:create'), admin = canDo(ref, 'request:customer:approve');
    final routes = ref.watch(requestRoutesProvider).valueOrNull ?? const <Json>[];
    final people = reviewer ? (ref.watch(requestSalesmenProvider).valueOrNull ?? const <Json>[]) : const <Json>[];
    final query = {'status': _status, 'requestType': _type, 'search': _search, 'routeId': _route, 'requestedBy': _by, 'dateFrom': _from, 'dateTo': _to}..removeWhere((_, v) => v == null || v == '');
    return PageScaffold(title: 'Customer requests', subtitle: admin ? 'Salesmen and office staff ask for new shops. Approving registers the customer.' : 'Register a new shop, or correct a shop\'s location. An administrator approves.',
      actions: [if (maker) ...[
        FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/customer-requests/new'), icon: const Icon(Icons.add), label: const Text('New customer request')),
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () async { final ok = await showDialog<bool>(context: context, builder: (_) => const _CustomerRequestForm()); if (ok == true) setState(() => _gen++); }, icon: const Icon(Icons.pin_drop_outlined), label: const Text('Update shop location'))]],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(hint: 'Search shop, owner, phone or number', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 10),
        ChoiceRow(options: const [('PENDING', 'Pending approval'), ('RETURNED', 'Returned'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected'), (null, 'All')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          SizedBox(width: 220, child: DropdownButtonFormField<String?>(initialValue: _route, isExpanded: true, decoration: deco('Route'), items: [const DropdownMenuItem<String?>(value: null, child: Text('All routes')), for (final r in routes) DropdownMenuItem<String?>(value: '${r['id']}', child: Text(s(r['name']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _route = v))),
          if (reviewer) SizedBox(width: 220, child: DropdownButtonFormField<String?>(initialValue: _by, isExpanded: true, decoration: deco('Requested by'), items: [const DropdownMenuItem<String?>(value: null, child: Text('Everyone')), for (final p in people) DropdownMenuItem<String?>(value: '${p['id']}', child: Text(s(p['fullName']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _by = v))),
        ]), const SizedBox(height: 8),
        DateRangeRow(from: _from, to: _to, onFrom: (v) => setState(() => _from = v), onTo: (v) => setState(() => _to = v), onClear: () => setState(() { _from = null; _to = null; })), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_gen-$_status-$_route-$_by-$_from-$_to-$_search'), path: '/customer-requests', query: query, emptyTitle: 'No requests here', emptyBody: maker ? 'Start one for a new shop.' : null,
          header: (raw) => Padding(padding: const EdgeInsets.only(bottom: 12), child: ResponsiveGrid(maxColumns: 4, phoneColumns: 2, children: [
            StatTile('Pending approval', n(raw['pending']), Icons.schedule, tone: StatTone.amber), StatTile('Approved', n(raw['approved']), Icons.check_circle_outline),
            StatTile('Returned', n(raw['returned']), Icons.undo, tone: StatTone.info), StatTile('Rejected', n(raw['rejected']), Icons.cancel_outlined, tone: StatTone.danger)])),
          itemBuilder: (c, r) => RecordCard(title: s(r['requestNumber']), subtitle: '${_custType[r['requestType']] ?? ''} · ${s(r['shopName'] ?? r['customerShopName'])}', trailing: StatusChip(_custStatus(r['status'] as String?), tone: toneFor(r['status'] as String?)),
            lines: ['${s(r['requestedByName'])} · ${dateText(r['requestedAt'])}${r['routeName'] != null ? ' · ${r['routeName']}' : ''}${r['latitude'] != null ? ' · pinned' : ''}'], onTap: () => context.go('/customer-requests/${r['id']}'))),
      ]));
  }
}

final requestSalesmenProvider = FutureProvider.autoDispose<List<Json>>((ref) => ref.watch(apiProvider).list('/requests/salesmen'));
final customerRequestProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) => ref.watch(apiProvider).map('/customer-requests/$id'));

/// The request, its map and history. Only an administrator is offered Approve / Return / Reject (the server enforces the same rule).
class CustomerRequestDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const CustomerRequestDetailScreen({super.key, required this.id});
  @override ConsumerState<CustomerRequestDetailScreen> createState() => _CustReqDetailState();
}
class _CustReqDetailState extends ConsumerState<CustomerRequestDetailScreen> {
  String? _mode, _route, _error; final _pw = TextEditingController(text: defaultTemporaryPassword), _note = TextEditingController(), _reason = TextEditingController(); bool _busy = false;
  @override void dispose() { _pw.dispose(); _note.dispose(); _reason.dispose(); super.dispose(); }
  Future<void> _go(Json r, String kind) async {
    final isNew = r['requestType'] == 'NEW_CUSTOMER';
    if (kind == 'approve' && isNew && (_route == null || _pw.text.length < minPasswordLength)) { setState(() => _error = 'Choose a route and set a temporary password of at least $minPasswordLength characters.'); return; }
    if (kind != 'approve' && _reason.text.trim().length < 3) { setState(() => _error = 'Give the reason (at least 3 characters). The salesman sees it.'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).post('/customer-requests/${widget.id}/$kind', kind == 'approve' ? {if (isNew) ...{'temporaryPassword': _pw.text, if (_route != null) 'routeId': _route}, if (_note.text.trim().isNotEmpty) 'note': _note.text.trim()} : {'reason': _reason.text.trim()});
      ref.invalidate(customerRequestProvider(widget.id));
      if (mounted) { notify(context, {'approve': 'Request approved. The customer is registered.', 'reject': 'Request rejected', 'return': 'Returned for correction'}[kind]!); setState(() { _mode = null; _busy = false; _reason.clear(); }); }
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) => AsyncView<Json>(value: ref.watch(customerRequestProvider(widget.id)), onRetry: () => ref.invalidate(customerRequestProvider(widget.id)), builder: (r) {
    final isNew = r['requestType'] == 'NEW_CUSTOMER', st = r['status'] as String, decidable = r['decidable'] == true && canDo(ref, 'request:customer:approve'), editable = r['editable'] == true && canDo(ref, 'request:customer:create');
    final hasPin = r['latitude'] != null && r['longitude'] != null && locationError('${r['latitude']}', '${r['longitude']}') == null;
    final facts = <(String, Widget)>[('Type', txt(_custType[r['requestType']])), ('Requested by', txt('${s(r['requestedByName'])}${r['requestedByRole'] != null ? ' (${titleCase(r['requestedByRole'] as String?)})' : ''}')), ('Requested', txt(dateText(r['requestedAt'], time: true))),
      if (isNew) ...[('Shop', txt(r['shopName'])), ('Owner', txt(r['ownerName'])), ('Phone', txt(r['phone'])), ('Alternate phone', txt(r['altPhone'])),
        ('Address', txt([r['address'], r['city'], r['district'], r['state'], r['postalCode']].where((e) => e != null && '$e'.isNotEmpty).join(', '))), ('Route', txt(r['routeName'])), ('GSTIN', txt(r['gstin']))]
      else ...[('Shop', txt(r['customerShopName'])), ('Current location', txt(r['currentLatitude'] != null ? '${r['currentLatitude']}, ${r['currentLongitude']}' : 'Not recorded'))],
      ('Location', txt(hasPin ? '${r['latitude']}, ${r['longitude']}' : 'Not set')), ('Note', txt(r['notes']))];
    return PageScaffold(title: s(r['requestNumber']), subtitle: s(r['shopName'] ?? r['customerShopName'], 'Customer request'), actions: [TextButton.icon(onPressed: () => context.go('/customer-requests'), icon: const Icon(Icons.arrow_back), label: const Text('Requests'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (st == 'PENDING' && !decidable) const InfoBanner(margin: EdgeInsets.only(bottom: 12), text: 'Waiting for an administrator to approve, return or reject it.', tone: Tone.wait),
        if (st == 'RETURNED') InfoBanner(margin: const EdgeInsets.only(bottom: 12), text: 'Returned for correction${r['reviewedByName'] != null ? ' by ${r['reviewedByName']}' : ''}. ${s(r['reviewNote'], '')}', tone: Tone.wait),
        if (st == 'REJECTED') InfoBanner(margin: const EdgeInsets.only(bottom: 12), text: 'Rejected${r['reviewedByName'] != null ? ' by ${r['reviewedByName']}' : ''}. ${s(r['reviewNote'], '')} No customer was created.', tone: Tone.bad),
        if (st == 'APPROVED') InfoBanner(margin: const EdgeInsets.only(bottom: 12), text: 'Approved by ${s(r['reviewedByName'], 'an administrator')}. The customer is registered.', tone: Tone.good),
        SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          StatusChip(_custStatus(st), tone: toneFor(st)), const SizedBox(height: 10), FactList(facts), const SizedBox(height: 10),
          ActionRow([if (editable) actionButton(st == 'RETURNED' ? 'Correct and resend' : 'Edit request', () => context.go('/customer-requests/${widget.id}/edit'), icon: Icons.edit_outlined, primary: st == 'RETURNED'),
            if (decidable && _mode == null) ...[actionButton('Approve', () => setState(() { _mode = 'approve'; _error = null; }), icon: Icons.check, primary: true), actionButton('Return for correction', () => setState(() { _mode = 'return'; _error = null; }), icon: Icons.undo),
              actionButton('Reject', () => setState(() { _mode = 'reject'; _error = null; }), icon: Icons.close, danger: true)]]),
          if (decidable && _mode != null) ...[const Divider(height: 24),
            if (_mode == 'approve') ...[
              if (isNew) ...[ref.watch(requestRoutesProvider).when(data: (routes) => DropdownButtonFormField<String>(initialValue: routes.any((x) => '${x['id']}' == _route) ? _route : (routes.any((x) => '${x['id']}' == '${r['routeId']}') ? '${r['routeId']}' : null), isExpanded: true, decoration: deco('Route'),
                  items: [for (final x in routes) DropdownMenuItem(value: '${x['id']}', child: Text(s(x['name'])))], onChanged: (v) => setState(() => _route = v)), loading: () => const LinearProgressIndicator(), error: (e, _) => Text(failureText(e))), const SizedBox(height: 8),
                TextField(controller: _pw, decoration: deco('Temporary password', help: 'Share it with the shop owner; they must change it at first sign-in.'))],
              const SizedBox(height: 8), TextField(controller: _note, maxLength: 300, decoration: deco('Note (optional)'))]
            else TextField(controller: _reason, maxLength: 300, maxLines: 2, decoration: deco(_mode == 'reject' ? 'Reason (shown to the requester)' : 'What needs correcting?')),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
            const SizedBox(height: 8), Row(children: [TextButton(onPressed: _busy ? null : () => setState(() { _mode = null; _error = null; }), child: const Text('Back')), const Spacer(),
              FilledButton(style: FilledButton.styleFrom(backgroundColor: _mode == 'reject' ? InaivoColors.brick : InaivoColors.forest, minimumSize: const Size(160, 46)), onPressed: _busy ? null : () => _go(r, _mode!),
                child: Text(_busy ? 'Saving…' : _mode == 'approve' ? (isNew ? 'Approve and register customer' : 'Approve and update location') : _mode == 'reject' ? 'Confirm rejection' : 'Return for correction'))])]])),
        if (hasPin) ...[const SizedBox(height: 16), SectionCard(title: 'Shop location', child: ShopLocationMap(latitude: double.parse('${r['latitude']}'), longitude: double.parse('${r['longitude']}')))],
        const SizedBox(height: 16),
        SectionCard(title: 'History', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final e in rows(r['events'])) Padding(padding: const EdgeInsets.only(bottom: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_custEvents[e['event']] ?? titleCase(e['event'] as String?), style: const TextStyle(fontWeight: FontWeight.w600)), Text('${s(e['actorName'], 'Office')} · ${dateText(e['createdAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), if (e['note'] != null) Text('${e['note']}')]))])),
      ]));
  });
}

class _CustomerRequestForm extends ConsumerStatefulWidget {
  const _CustomerRequestForm();
  @override ConsumerState<_CustomerRequestForm> createState() => _CustomerRequestFormState();
}
class _CustomerRequestFormState extends ConsumerState<_CustomerRequestForm> {
  final String _type = 'LOCATION_UPDATE'; String? _customer, _error; bool _busy = false;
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
    return AlertDialog(title: const Text('Update shop location'), scrollable: true, content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('This only sends a request. The office checks it and the customer record changes only when they approve.', style: TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 10),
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
