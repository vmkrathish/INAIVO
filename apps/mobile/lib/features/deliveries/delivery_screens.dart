import 'package:flutter/material.dart';
import '../shell/app_shell.dart' show agencyProvider;
import '../invoices/pdf_actions.dart';
import '../share/document_share.dart';
import '../payments/confirm_money.dart';
import '../payments/payment_rules.dart';
import '../payments/pay_rules.dart';
import '../payments/payment_screens.dart' show validUpiRef;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

const deliveryStatusLabel = {
  'PENDING': 'Pending', 'SCHEDULED': 'Scheduled', 'OUT_FOR_DELIVERY': 'Out for delivery', 'DELIVERED': 'Delivered',
  'PARTIALLY_DELIVERED': 'Partly delivered', 'FAILED': 'Failed attempt', 'CANCELLED': 'Cancelled',
};
const outcomeLabel = {'DELIVERED': 'Delivered in full', 'PARTIAL': 'Partly delivered', 'FAILED': 'Not delivered'};
const deliveryEventLabel = {
  'CREATED': 'Created', 'ASSIGNED': 'Assigned to the dispatch', 'REASSIGNED': 'Put on a new dispatch', 'ATTEMPT': 'Attempt recorded', 'REVIEW_REQUIRED': 'Needs office review',
  'REVIEW_RETRY': 'Review: another attempt allowed', 'REVIEW_CLOSED': 'Review: closed', 'DISPATCH_RELEASED': 'Taken off the dispatch', 'CANCELLED': 'Cancelled', 'REMINDER_ACK': 'Reminder acknowledged', 'REDELIVERY_CREATED': 'New delivery after the earlier one was closed',
};
const collectionStatusLabel = {'PENDING': 'Awaiting verification', 'CONFIRMED': 'Verified', 'REJECTED': 'Rejected', 'REVERSED': 'Reversed', 'CANCELLED': 'Cancelled', 'FAILED': 'Failed'};
const payMethodLabel = {'RETURN_CREDIT': 'Return credit', 'CASH': 'Cash', 'UPI': 'UPI', 'BANK_TRANSFER': 'Bank transfer', 'OTHER': 'Other'};
const paymentStatusLabel = {'UNPAID': 'Unpaid', 'PARTIALLY_PAID': 'Partially paid', 'PAID': 'Paid'};
/// Rupees as whole paise, so a typed amount is compared exactly. Null when the text is not an amount with at most two decimals.
int? paise(String? t) {
  final m = RegExp(r'^(\d{1,8})(?:\.(\d{1,2}))?$').firstMatch((t ?? '').trim());
  return m == null ? null : int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}
const reminderLabel = {'SENT': 'Reminder sent', 'ACKNOWLEDGED': 'Acknowledged', 'STOPPED': 'Stopped', 'SCHEDULED': 'Scheduled'};
Tone deliveryTone(String? k) => switch (k) {
  'DELIVERED' => Tone.good, 'OUT_FOR_DELIVERY' || 'SCHEDULED' => Tone.info, 'PENDING' || 'PARTIALLY_DELIVERED' => Tone.wait, 'FAILED' => Tone.bad, _ => Tone.neutral,
};
/// The state is always written out; review is a separate chip so it is never confused with failed or delivered.
Widget deliveryState(Json d) => Wrap(spacing: 6, runSpacing: 4, children: [
  StatusChip(deliveryStatusLabel['${d['status']}'] ?? titleCase('${d['status']}'), tone: deliveryTone('${d['status']}')),
  if (d['reviewRequired'] == true) const StatusChip('Needs review', tone: Tone.bad),
  if (d['closedAt'] != null && d['closureKind'] == 'CLOSED_UNDELIVERED') const StatusChip('Closed - not delivered', tone: Tone.neutral),
  if (d['closedAt'] != null && d['closureKind'] == 'RETURNED_AT_DOOR') const StatusChip('Returned at the door', tone: Tone.neutral),
]);

class _Note extends StatelessWidget {
  final Tone tone; final String text;
  const _Note(this.tone, this.text);
  @override
  Widget build(BuildContext context) {
    final c = switch (tone) { Tone.bad => InaivoColors.brick, Tone.wait => InaivoColors.inkMuted, _ => InaivoColors.forest };
    return Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: c), borderRadius: BorderRadius.circular(10)), child: Text(text, style: TextStyle(color: c, fontWeight: FontWeight.w600)));
  }
}

// ---------------------------------------------------------------- list
/// Payment state of the delivery's invoice, as the ledger reports it. Money the salesman reported but the office has not verified is named as such and is never counted as paid.
String _payText(Map d) {
  final pending = double.tryParse('${d['collectedPending'] ?? 0}') ?? 0;
  final base = paymentStatusLabel['${d['paymentStatus']}'] ?? '—';
  return pending > 0 ? '$base · ${money(d['collectedPending'])} awaiting verification' : base;
}

/// Bumped whenever a delivery changes (recorded, reviewed, reminder acknowledged). The list listens, so it refreshes however the person got back to it (the app bar, the phone's Back button or the browser's Back button)
/// instead of showing a delivery that was just recorded as still "Out for delivery".
final deliveriesRevProvider = StateProvider<int>((_) => 0);

class DeliveriesScreen extends ConsumerStatefulWidget {
  const DeliveriesScreen({super.key});
  @override ConsumerState<DeliveriesScreen> createState() => _DeliveriesState();
}
class _DeliveriesState extends ConsumerState<DeliveriesScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async => _loadCounts();

  String _tab = 'active'; String _search = ''; int _rev = 0; Json _counts = const {}; bool _running = false; List<Json> _orderRem = const []; String? _ackingOrder;
  bool get _staff => canDo(ref, 'delivery:review');
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _loadCounts(); }); }
  bool get _moduleEmpty => _search.isEmpty && (_counts.containsKey('total') ? n(_counts['total']) == 0 : _tab == 'all');
  Future<void> _loadCounts() async {
    try { final c = await ref.read(apiProvider).map('/deliveries/counts'); if (mounted) setState(() => _counts = c); } catch (_) {}
    if (_staff) { try { final r = await ref.read(apiProvider).map('/deliveries/order-reminders'); if (mounted) setState(() => _orderRem = rows(r['items'])); } catch (_) {} }
  }
  Future<void> _ackOrder(String orderId) async {
    setState(() => _ackingOrder = orderId);
    final ok = await runAction(context, () => ref.read(apiProvider).post('/deliveries/order-reminders/$orderId/acknowledge', null), success: 'Reminder acknowledged. The order is still waiting for a dispatch.');
    if (!mounted) return;
    setState(() => _ackingOrder = null);
    if (ok) _loadCounts();
  }
  Future<void> _runReminders() async {
    setState(() => _running = true);
    final ok = await runAction(context, () => ref.read(apiProvider).post('/deliveries/reminders/run', null), success: 'Reminder check done');
    if (!mounted) return;
    setState(() { _running = false; if (ok) _rev++; });
    if (ok) _loadCounts();
  }
  @override
  Widget build(BuildContext context) {
    ref.listen<int>(deliveriesRevProvider, (_, __) { if (mounted) { setState(() => _rev++); _loadCounts(); } });
    final staff = _staff, review = n(_counts['review']), active = n(_counts['active']);
    final query = <String, dynamic>{if (_tab != 'all') 'stage': _tab, if (_search.isNotEmpty) 'search': _search};
    return PageScaffold(title: staff ? 'Deliveries' : 'My deliveries',
      actions: [if (staff) actionButton('Run reminder check', _running ? null : _runReminders, icon: Icons.notifications_active_outlined, busy: _running)],
      subtitle: staff ? 'Every invoice stop on a dispatch, its attempts and what still needs the office' : 'The deliveries assigned to you. Record what happened at each shop.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PickBoxes(value: _tab, onChanged: (v) => setState(() => _tab = v), options: [
          ('all', 'All', Icons.list_alt_outlined, const Color(0xFF4A5548), _counts.containsKey('total') ? n(_counts['total']).toInt() : null),
          ('active', 'Active', Icons.local_shipping_outlined, const Color(0xFF3C5A78), _counts.containsKey('active') ? active.toInt() : null),
          ('delivered', 'Delivered', Icons.task_alt, InaivoColors.forest, _counts.containsKey('delivered') ? n(_counts['delivered']).toInt() : null),
          if (staff) ('review', 'Needs review', Icons.error_outline, InaivoColors.brick, _counts.containsKey('review') ? review.toInt() : null),
        ]),
        const SizedBox(height: 12),
        if (staff && review > 0) _Note(Tone.bad, '$review deliver${review == 1 ? 'y has' : 'ies have'} used every attempt. Open ${review == 1 ? 'it' : 'each'} to allow another attempt or close it.'),
        if (staff && n(_counts['remindersOpen']) > 0) _Note(Tone.info, '${_counts['remindersOpen']} pending deliver${n(_counts['remindersOpen']) == 1 ? 'y has' : 'ies have'} a reminder waiting. Acknowledging a reminder does not complete the delivery.'),
        if (staff && _orderRem.isNotEmpty) SectionCard(title: 'Confirmed orders waiting for a dispatch (${_orderRem.length})', subtitle: 'Placed on an earlier day and not on a dispatch yet. They stop here once the order is dispatched, delivered or cancelled.', child: Column(children: [
          for (final o in _orderRem) Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${s(o['orderNumber'])} · ${s(o['shopName'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('Reminder #${n(o['sequence'])} · ${o['status'] == 'ACKNOWLEDGED' ? 'Acknowledged' : 'Waiting for you'}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
            ])),
            if (o['status'] == 'SENT') actionButton('Acknowledge', _ackingOrder == null ? () => _ackOrder('${o['orderId']}') : null, busy: _ackingOrder == '${o['orderId']}'),
          ])),
        ])),
        if (staff && _orderRem.isNotEmpty) const SizedBox(height: 12),
        SearchField(hint: 'Delivery, invoice, shop or dispatch', onChanged: (v) => setState(() => _search = v)),
        const SizedBox(height: 12),
        PagedList(key: ValueKey('dl${_tab}_${_search}_$_rev'), path: '/deliveries', query: query,
          emptyTitle: _search.isNotEmpty ? 'No deliveries match your search.' : _moduleEmpty ? 'No deliveries yet.' : 'No deliveries match the selected filters.',
          emptyBody: _search.isNotEmpty ? 'Try a different delivery number, invoice, shop or dispatch.' : _moduleEmpty ? 'Deliveries are created when invoices are put out for delivery on a route dispatch.' : _tab == 'review' ? 'Deliveries that used all their attempts appear here.' : 'Try another tab to see the rest.',
          itemBuilder: (c, d) {
            void open() async { await context.push('/deliveries/${d['id']}'); if (mounted) { setState(() => _rev++); _loadCounts(); } }
            final waiting = d['dispatchNumber'] == null;
            final state = '${d['status']}', flagged = d['reviewRequired'] == true, done = state == 'DELIVERED';
            final color = flagged || state == 'FAILED' ? InaivoColors.brick : done ? InaivoColors.forest : state == 'PARTIALLY_DELIVERED' ? const Color(0xFFB45309) : const Color(0xFF3C5A78);
            return StripCard(color: color, onTap: open, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s(d['shopName']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                  Text([s(d['deliveryNumber']), s(d['invoiceNumber'], '—'), if (d['phone'] != null && '${d['phone']}'.isNotEmpty) 'Phone ${d['phone']}'].join(' · '), style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
                ])),
                const SizedBox(width: 8),
                Flexible(child: Align(alignment: Alignment.topRight, child: deliveryState(d))),
              ]),
              const SizedBox(height: 8), const Divider(height: 1, color: InaivoColors.line), const SizedBox(height: 8),
              FactGrid(maxColumns: 6, [
                ('Dispatch', waiting ? 'Waiting for a dispatch' : '${d['dispatchNumber']}${d['dispatchDate'] != null ? ' · ${dateText(d['dispatchDate'])}' : ''}', waiting ? const Color(0xFFB45309) : null),
                if (staff) ('Salesman', s(d['salesmanName'], '—'), null),
                ('Delivered', '${mixedText(d['deliveredCases'], d['deliveredLoosePieces'], d['deliveredPieces'])} of ${mixedText(d['totalCases'], d['totalLoosePieces'], d['totalPieces'])}', done ? InaivoColors.forest : null),
                ('Attempts', '${n(d['attemptsUsed'])} of ${n(d['attemptLimit'])}', flagged ? InaivoColors.brick : null),
                ('Invoice amount', d['invoiceTotal'] == null ? '—' : money(d['invoiceTotal']), null),
                ('Payment', _payText(d), d['paymentStatus'] == 'PAID' ? InaivoColors.forest : d['paymentStatus'] == null ? null : InaivoColors.brick),
              ]),
            ]));
          }),
      ]));
  }
}

// ---------------------------------------------------------------- detail
class DeliveryDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const DeliveryDetailScreen({super.key, required this.id});
  @override ConsumerState<DeliveryDetailScreen> createState() => _DeliveryDetailState();
}
class _DeliveryDetailState extends ConsumerState<DeliveryDetailScreen> with PullRefresh {
  @override Future<void> onPullRefresh() => _load();
  Json? _d; Object? _error; bool _loading = true, _busy = false;
  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try { final d = await ref.read(apiProvider).map('/deliveries/${widget.id}'); if (mounted) setState(() { _d = d; _loading = false; _error = null; }); }
    catch (e) { if (mounted) setState(() { _error = e; _loading = false; }); }
  }
  Future<void> _review(String decision, String title, String label, String confirm, String body, {bool danger = false}) async {
    final note = await reasonDialog(context, title: title, label: label, confirm: confirm, danger: danger, body: body);
    if (note == null || !mounted) return;
    setState(() => _busy = true);
    final ok = await runAction(context, () => ref.read(apiProvider).post('/deliveries/${widget.id}/review', {'decision': decision, 'note': note}), success: decision == 'RETRY' ? 'Another attempt allowed.' : 'Delivery closed.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) { ref.read(deliveriesRevProvider.notifier).state++; await _load(); }
  }
  Future<void> _ack() async {
    setState(() => _busy = true);
    final ok = await runAction(context, () => ref.read(apiProvider).post('/deliveries/${widget.id}/reminders/acknowledge', null), success: 'Reminder acknowledged. The delivery is still pending.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) { ref.read(deliveriesRevProvider.notifier).state++; await _load(); }
  }
  Future<void> _record(Json d) async {
    final done = await showDialog<bool>(context: context, builder: (_) => RecordOutcomeDialog(delivery: d));
    if (done == true) ref.read(deliveriesRevProvider.notifier).state++;
    if (done == true && mounted) await _load();
  }
  @override
  Widget build(BuildContext context) {
    if (_loading) return const PageScaffold(title: 'Delivery', child: LoadingPanel());
    if (_error != null || _d == null) return PageScaffold(title: 'Delivery', child: ErrorPanel(_error ?? 'Not found', onRetry: () { setState(() => _loading = true); _load(); }));
    final d = _d!, status = '${d['status']}', open = d['closedAt'] == null && status != 'DELIVERED' && status != 'CANCELLED';
    final review = d['reviewRequired'] == true, onDispatch = d['dispatchInvoiceId'] != null && status != 'CANCELLED';
    final canRecord = canDo(ref, 'delivery:record') && open && !review && n(d['attemptsUsed']) < n(d['attemptLimit']) && n(d['outstandingPieces']) > 0 && onDispatch;
    final staff = canDo(ref, 'delivery:review'), items = rows(d['items']), attempts = rows(d['attempts']), reminders = rows(d['reminders']);
    final openReminder = reminders.any((r) => r['status'] == 'SENT');
    return PageScaffold(title: s(d['deliveryNumber']), subtitle: '${s(d['shopName'])} · ${s(d['invoiceNumber'], 'no invoice')} · attempt ${(n(d['attemptsUsed']) + (open ? 1 : 0)).clamp(0, n(d['attemptLimit']))} of ${n(d['attemptLimit'])}', actions: [deliveryState(d)],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (review) _Note(Tone.bad, 'All ${n(d['attemptLimit'])} attempts were used. The office must allow another attempt or close this delivery. Nothing more can be recorded until then.'),
        if (open && !review && !onDispatch) const _Note(Tone.info, 'This delivery is waiting for its next dispatch. It can be attempted again once the office puts the invoice on a dispatch.'),
        if (d['closureKind'] == 'CLOSED_UNDELIVERED') _Note(Tone.info, 'Closed by the office as not delivered: ${s(d['reviewNote'])}. ${n(d['closedUndeliveredPieces'])} pcs were never delivered. Nothing is recorded as returned; the goods stay with the agency.'),
        if (open && d['fulfilmentBlocked'] == true) const _Note(Tone.wait, "The office has not released this order's stock yet. Delivered quantities can be recorded only after the order is fulfilled. You can still record a failed attempt."),
        if (status == 'CANCELLED') const _Note(Tone.info, 'Cancelled. The record is kept for history.'),
        if (d['previousDeliveryId'] != null) _Note(Tone.info, 'This is a new delivery for what was not delivered earlier. The earlier record, ${s(d['previousDeliveryNumber'], 'closed')}, was closed and is kept unchanged.'),
        if (d['previousDeliveryId'] != null) Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(bottom: 12), child: actionButton('Open earlier delivery', () => context.push('/deliveries/${d['previousDeliveryId']}'), icon: Icons.history))),
        if (d['nextDeliveryId'] != null) const _Note(Tone.info, 'A new delivery was created after this one was closed. This record stays as it was.'),
        if (d['nextDeliveryId'] != null) Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(bottom: 12), child: actionButton('Open the new delivery', () => context.push('/deliveries/${d['nextDeliveryId']}'), icon: Icons.arrow_forward))),
        ActionRow([
          if (canRecord) actionButton('Record outcome', () => _record(d), icon: Icons.check, primary: true),
          if (staff && review) actionButton('Allow another attempt', _busy ? null : () => _review('RETRY', 'Allow another attempt?', 'Note for the record', 'Allow another attempt', 'The salesman can try once more. Put the invoice on a dispatch to continue.'), icon: Icons.undo, primary: true),
          if (staff && review) actionButton('Close delivery', _busy ? null : () => _review('CLOSE', 'Close this delivery?', 'Why is it being closed?', 'Close delivery', 'Whatever was not delivered is recorded as closed, not delivered. It is not counted as returned and no stock moves. The invoice and its history are kept.', danger: true), icon: Icons.close, danger: true),
          if (staff && openReminder) actionButton('Acknowledge reminder', _busy ? null : _ack, icon: Icons.notifications_none, busy: _busy),
        ]),
        const SizedBox(height: 12),
        SectionCard(title: 'Delivery', child: Column(children: [
          _kv('Shop', s(d['shopName'])), _kv('Address', s(d['address'])), _kv('Phone', s(d['phone'])),
          if (d['invoiceId'] != null && canDo(ref, 'invoice:read') && ref.read(authUserProvider)?.role != 'CUSTOMER') Padding(padding: const EdgeInsets.symmetric(vertical: 6),
            child: SizedBox(width: double.infinity, child: FilledButton.icon(key: const Key('delivery-whatsapp'), style: FilledButton.styleFrom(minimumSize: const Size(0, 46)), icon: const Icon(Icons.send_outlined), label: const Text('Share invoice on WhatsApp'),
              onPressed: () async {
                var company = 'Agency';
                try { final p = await ref.read(agencyProvider.future); company = '${p['displayName'] ?? p['legalName'] ?? company}'; } catch (_) {/* the file still goes */}
                if (!mounted) return;
                await shareToCustomer(context, ref.read(documentShareProvider), () => ref.read(pdfActionsProvider).fetch(ref.read(apiProvider), '${d['invoiceId']}'),
                    invoiceFileName(d['invoiceNumber'] as String?), ShareTarget(phone: d['phone'] as String?, kind: 'invoice', company: company));
              }))),
          _kv('Invoice', s(d['invoiceNumber'])), if (d['invoiceDate'] != null) _kv('Invoice date', dateText(d['invoiceDate'])),
          _kv('Dispatch', s(d['dispatchNumber'], 'Waiting for a dispatch'), onTap: d['dispatchId'] != null && canDo(ref, 'dispatch:read') ? () => context.push('/dispatches/${d['dispatchId']}') : null),
          _kv('Vehicle', s(d['registrationNumber'])), _kv('Salesman', s(d['salesmanName'])),
        ])),
        const SizedBox(height: 12),
        SectionCard(title: 'Progress', child: Column(children: [
          _kv('Ordered', mixedText(d['totalCases'], d['totalLoosePieces'], d['totalPieces'])), _kv('Delivered', mixedText(d['deliveredCases'], d['deliveredLoosePieces'], d['deliveredPieces'])), _kv('Returned at the door', _ofItems(d, 'returnedQuantityPieces', 'returnedPieces')),
          if (n(d['closedUndeliveredPieces']) > 0) _kv('Closed, not delivered', _ofItems(d, 'closedUndeliveredQuantityPieces', 'closedUndeliveredPieces')),
          _kv('Still to deliver', _ofItems(d, 'outstandingPieces', 'outstandingPieces')), _kv('Attempts', '${n(d['attemptsUsed'])} of ${n(d['attemptLimit'])}'),
          if (staff) _kv('Reminders', reminders.isEmpty ? 'None yet' : reminders.map((r) => '#${r['sequence']} ${reminderLabel['${r['status']}'] ?? r['status']}').join(' · ')),
        ])),
        if (d['collection'] is Map) ...[const SizedBox(height: 12), _MoneyCard(Map<String, dynamic>.from(d['collection'] as Map))],
        const SizedBox(height: 12),
        SectionCard(title: 'Items', child: Column(children: [
          for (final i in items) Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(i['name']), style: const TextStyle(fontWeight: FontWeight.w700)),
            if (i['unitPrice'] != null) Text('${describeQty(n(i['quantityPieces']), (i['piecesPerCase'] as num?)?.toInt())} × ${money(i['unitPrice'])}${i['lineTotal'] != null ? ' = ${money(i['lineTotal'])}' : ''}', key: Key('line-${i['id']}')),
            Text('Ordered ${describeQty(n(i['quantityPieces']), (i['piecesPerCase'] as num?)?.toInt())} · delivered ${describeQty(n(i['deliveredQuantityPieces']), (i['piecesPerCase'] as num?)?.toInt())} · returned ${describeQty(n(i['returnedQuantityPieces']), (i['piecesPerCase'] as num?)?.toInt())}${n(i['closedUndeliveredQuantityPieces']) > 0 ? ' · closed ${n(i['closedUndeliveredQuantityPieces'])}' : ''} · outstanding ${n(i['outstandingPieces'])}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          ])),
          if (d['invoiceTotal'] != null) _kv('Invoice total', money(d['invoiceTotal'])),
        ])),
        const SizedBox(height: 12),
        SectionCard(title: 'Attempt history', subtitle: 'Earlier attempts are never changed', child: attempts.isEmpty
          ? const Text('No attempt recorded yet.', style: TextStyle(color: InaivoColors.inkMuted))
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final a in attempts) Padding(padding: const EdgeInsets.only(bottom: 12), child: Column(key: Key('attempt-${a['attemptNo']}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Attempt ${a['attemptNo']} · ${outcomeLabel['${a['outcome']}'] ?? a['outcome']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('${s(a['recordedByName'], '')}${a['dispatchNumber'] != null ? ' · ${a['dispatchNumber']}' : ''} · ${dateText(a['recordedAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
                if (a['reason'] != null) Text('${a['reason']}'),
                for (final l in rows(a['lines'])) Text('${_itemName(items, l['itemId'])}: ${n(l['deliveredPieces'])} delivered${n(l['returnedPieces']) > 0 ? ', ${n(l['returnedPieces'])} returned' : ''}', style: const TextStyle(fontSize: 12.5)),
              ])),
            ])),
        if (staff) ...[
          const SizedBox(height: 12),
          SectionCard(title: 'History', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final e in rows(d['events'])) Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(deliveryEventLabel['${e['event']}'] ?? titleCase('${e['event']}'), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${s(e['byName'], 'System')} · ${dateText(e['createdAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
              if (e['note'] != null) Text('${e['note']}'),
            ])),
          ])),
        ],
      ]));
  }
  String _itemName(List<Json> items, Object? id) { for (final i in items) { if (i['id'] == id) return s(i['name']); } return 'Item'; }
  Widget _kv(String k, String v, {VoidCallback? onTap}) => InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
    Flexible(child: Text(k, style: const TextStyle(color: InaivoColors.inkMuted))), const SizedBox(width: 12), Flexible(child: Text(v, textAlign: TextAlign.end, style: TextStyle(fontWeight: FontWeight.w600, color: onTap == null ? null : InaivoColors.forest)))])));
}

// ---------------------------------------------------------------- outcome dialog
/// Delivered takes everything outstanding; partly delivered needs a quantity per line and a reason; not delivered needs only a reason.
class RecordOutcomeDialog extends ConsumerStatefulWidget {
  final Json delivery;
  const RecordOutcomeDialog({super.key, required this.delivery});
  @override ConsumerState<RecordOutcomeDialog> createState() => _RecordOutcomeState();
}
class _RecordOutcomeState extends ConsumerState<RecordOutcomeDialog> {
  final _key = newKey(); String _outcome = 'DELIVERED'; String _method = 'CASH'; final _amount = TextEditingController(), _ref = TextEditingController(); final _reason = TextEditingController(); final _delivered = <String, TextEditingController>{}, _returned = <String, TextEditingController>{}; bool _busy = false;
  List<Json> get _lines => rows(widget.delivery['items']).where((i) => n(i['outstandingPieces']) > 0).toList();
  @override void dispose() { _amount.dispose(); _ref.dispose(); _reason.dispose(); for (final c in [..._delivered.values, ..._returned.values]) { c.dispose(); } super.dispose(); }
  TextEditingController _c(Map<String, TextEditingController> m, String id) => m.putIfAbsent(id, () => TextEditingController());
  int _num(TextEditingController? c) => int.tryParse(c?.text.trim() ?? '') ?? 0;
  int _cap(Json i) => i['deliverablePieces'] == null ? n(i['outstandingPieces']) : (n(i['deliverablePieces']) < n(i['outstandingPieces']) ? n(i['deliverablePieces']) : n(i['outstandingPieces']));
  bool get _blocked => widget.delivery['fulfilmentBlocked'] == true;
  bool get _overDelivered => _lines.any((i) => _num(_delivered['${i['id']}']) > _cap(i));
  bool get _over => _outcome == 'PARTIAL' && (_overDelivered || _lines.any((i) => _num(_delivered['${i['id']}']) + _num(_returned['${i['id']}']) > n(i['outstandingPieces'])));
  bool get _any => _lines.any((i) => _num(_delivered['${i['id']}']) > 0);
  /// Only the salesman records money, and only when the whole delivery is handed over: the amount he collected goes in the same action as the delivery.
  bool get _collects => _outcome == 'DELIVERED' && ref.read(authUserProvider)?.can('payment:collect') == true && widget.delivery['collection'] is Map && (paise('${(widget.delivery['collection'] as Map)['pendingTotal']}') ?? 0) <= 0;   // already entered: not asked again
  Map get _col => widget.delivery['collection'] as Map;
  int get _paid => paise(_amount.text.isEmpty ? '0' : _amount.text) ?? -1;
  int get _owed => paise('${_col['customerOutstanding']}') ?? 0;
  String? get _amountError => !_collects || _paid >= 0 ? null : 'Enter the amount as rupees with at most 2 decimals, or 0';
  String _rs(int v) => money('${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}');
  Payable get _take {
    final pos = _col['position'] as Map?;
    if (pos != null) return Payable(thisDue: paise('${pos['thisBillDue']}') ?? 0, older: paise('${pos['olderDue']}') ?? 0, waiting: paise('${pos['awaitingOffice']}') ?? 0);
    final bill = paise('${_col['invoiceRemaining'] ?? _col['invoiceTotal']}') ?? 0, due = _owed < bill ? _owed : bill;
    return Payable(thisDue: due, older: _owed - due);
  }
  String? _capped;
  void _check() => _capped = capNonCash(_amount, _method, _take);
  /// How the money will be used once the office confirms: this bill, then old bills, then credit for the next bill.
  String get _split {
    final pos = _col['position'] as Map?;
    final billDue = paise('${pos?['thisBillDue'] ?? _col['invoiceRemaining'] ?? _col['invoiceTotal']}') ?? 0, thisDue = pos == null && _owed < billDue ? _owed : billDue;
    final older = pos == null ? (_owed > thisDue ? _owed - thisDue : 0) : (paise('${pos['olderDue']}') ?? 0);
    final a = _paid < thisDue ? _paid : thisDue, b = _paid - a < older ? _paid - a : older, extra = _paid - a - b;
    return ['${_rs(a)} to this bill', if (b > 0) '${_rs(b)} to old bills', if (extra > 0) '${_rs(extra)} extra: kept as credit for the next bill'].join(' · ');
  }
  String get _position {
    final pos = _col['position'] as Map?;
    if (pos == null) return '';
    final older = paise('${pos['olderDue']}') ?? 0, waiting = paise('${pos['awaitingOffice']}') ?? 0, credit = paise('${pos['credit']}') ?? 0;
    return [if (older > 0) 'Old bills pending ${_rs(older)}', if (waiting > 0) '${_rs(waiting)} already waiting for the office', if (credit > 0) 'Shop has ${_rs(credit)} credit'].join(' · ');
  }
  PaymentRules get _rules => ref.watch(paymentRulesProvider).value ?? defaultPaymentRules;
  bool get _upiMissing => _rules.upiReference && _method == 'UPI' && _paid > 0 && !validUpiRef(_ref.text);
  bool get _collectOk => !_collects || (_amountError == null && !_upiMissing);
  bool get _reasonOk => _outcome == 'DELIVERED' || _reason.text.trim().length >= 3;
  bool get _ready => !_busy && _reasonOk && !_over && !(_outcome == 'DELIVERED' && _lines.any((i) => _cap(i) < n(i['outstandingPieces']))) && (_outcome != 'PARTIAL' || _any) && _collectOk;
  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('Record delivery outcome'), scrollable: true, content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
    DropdownButtonFormField<String>(key: const Key('outcome'), isExpanded: true, initialValue: _outcome, decoration: deco('What happened?'), items: const [
      DropdownMenuItem(value: 'DELIVERED', child: Text('Delivered in full')), DropdownMenuItem(value: 'PARTIAL', child: Text('Partly delivered')), DropdownMenuItem(value: 'FAILED', child: Text('Not delivered'))],
      onChanged: (v) => setState(() => _outcome = v ?? 'DELIVERED')),
    const SizedBox(height: 12),
    if (_blocked) const Padding(padding: EdgeInsets.only(bottom: 8), child: Text("The office has not fulfilled this order yet, so only what was released can be marked delivered.", style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600))),
    if (_outcome == 'DELIVERED' && _lines.any((i) => _cap(i) < n(i['outstandingPieces']))) const Text('Some items are not released yet. Record a partial delivery instead.', style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600)),
    if (_outcome == 'DELIVERED') Text('All ${n(widget.delivery['outstandingPieces'])} remaining pieces are marked delivered.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
    if (_outcome == 'PARTIAL') ...[
      const Text('Enter the pieces delivered and, if goods came back, the pieces returned. Anything left stays outstanding for another attempt.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
      for (final i in _lines) Padding(padding: const EdgeInsets.only(top: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${s(i['name'])} · ${describeQty(n(i['outstandingPieces']), (i['piecesPerCase'] as num?)?.toInt())} outstanding${_cap(i) < n(i['outstandingPieces']) ? ' · ${_cap(i)} can be delivered' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
        Row(children: [
          Expanded(child: TextField(key: Key('delivered-${i['id']}'), controller: _c(_delivered, '${i['id']}'), keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (_) => setState(() {}), decoration: deco('Delivered'))),
          const SizedBox(width: 10),
          Expanded(child: TextField(key: Key('returned-${i['id']}'), controller: _c(_returned, '${i['id']}'), keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (_) => setState(() {}), decoration: deco('Returned'))),
        ]),
      ])),
      if (_over) const Padding(padding: EdgeInsets.only(top: 8), child: Text('A line has more than the quantity still to deliver or released.', style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600))),
    ],
    if (_collects) ...[
      const SizedBox(height: 16), const Text('Money collected', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 4), Text('Invoice ${money(_col['invoiceTotal'])} · this customer owes ${money(_col['customerOutstanding'])}. Enter 0 if nothing was paid.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
      if (_position.isNotEmpty) Text(_position, key: const Key('position'), style: const TextStyle(color: InaivoColors.brick, fontSize: 13, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      TextField(key: const Key('amount'), controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')), LengthLimitingTextInputFormatter(11)],
        onChanged: (_) => setState(_check), decoration: deco('Amount Collected (₹)', hint: '0', prefix: '₹').copyWith(errorText: _amountError)),
      if (_capped != null) PayNote(_capped!, warn: true),
      if (_paid > 0 || _capped != null) ...[
        const SizedBox(height: 6), Text(_split, key: const Key('split'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        SegmentedButton<String>(key: const Key('method'), showSelectedIcon: false, segments: const [ButtonSegment(value: 'CASH', label: Text('Cash')), ButtonSegment(value: 'UPI', label: Text('UPI'))],
          selected: {_method}, onSelectionChanged: (v) => setState(() { _method = v.first; _check(); })),
        if (_method == 'BANK_TRANSFER') ...[const SizedBox(height: 10), TextField(key: const Key('payref'), controller: _ref, maxLength: 40, onChanged: (_) => setState(() {}),
          decoration: deco('Bank reference (optional)'))],
        if (_method == 'UPI' && _rules.upiReference) ...[const SizedBox(height: 10), TextField(key: const Key('upiref'), controller: _ref, maxLength: 40, onChanged: (_) => setState(() {}),
          decoration: deco('UPI transaction ID', help: '6 to 40 letters or digits'))],
        Text(_rules.officeVerifies ? 'This is recorded for the office to verify. The customer\'s balance changes once the office verifies it.' : 'This reduces the customer\'s balance at once.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      ],
    ],
    if (_outcome != 'DELIVERED') ...[const SizedBox(height: 12), TextField(key: const Key('reason'), controller: _reason, maxLength: 500, onChanged: (_) => setState(() {}),
      decoration: deco('Reason', hint: _outcome == 'FAILED' ? 'e.g. shop closed, customer refused' : 'e.g. customer took less'))],
  ]), actions: [
    TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Close')),
    FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: _ready ? () async {
      if (_collects && _paid > 0 && !await confirmMoney(context, amount: _rs(_paid), method: _method == 'CASH' ? 'Cash' : _method == 'UPI' ? 'UPI' : 'Bank', shop: s(widget.delivery['shopName']))) return;
      if (!mounted) return;
      setState(() => _busy = true);
      final body = {
        'outcome': _outcome, if (_reason.text.trim().isNotEmpty && _outcome != 'DELIVERED') 'reason': _reason.text.trim(),
        'lines': _outcome == 'PARTIAL' ? [for (final i in _lines) if (_num(_delivered['${i['id']}']) + _num(_returned['${i['id']}']) > 0) {'itemId': i['id'], 'delivered': _num(_delivered['${i['id']}']), 'returned': _num(_returned['${i['id']}'])}] : [],
      };
      final amt = _collects ? _paid : 0;
      final complete = {'amount': '${amt ~/ 100}.${(amt % 100).toString().padLeft(2, '0')}', if (amt > 0) 'method': _method, if (amt > 0 && (_method == 'BANK_TRANSFER' || (_method == 'UPI' && _rules.upiReference)) && _ref.text.trim().isNotEmpty) 'reference': _ref.text.trim()};
      final ok = await runAction(context, () => _collects
          ? ref.read(apiProvider).postWith('/deliveries/${widget.delivery['id']}/complete', complete, headers: {'Idempotency-Key': _key})     // one action: the delivery and the money, or neither
          : ref.read(apiProvider).postWith('/deliveries/${widget.delivery['id']}/attempts', body, headers: {'Idempotency-Key': _key}),
        success: _collects ? (amt > 0 ? (_rules.officeVerifies ? 'Delivery recorded. ${money(complete['amount'])} sent to the office to verify.' : 'Delivery recorded. ${money(complete['amount'])} received.') : 'Delivery recorded.') : 'Outcome recorded.');
      if (!context.mounted) return;
      if (ok) { Navigator.pop(context, true); } else { setState(() => _busy = false); }
    } : null, child: Text(_busy ? 'Saving…' : (_collects ? 'Delivered Successfully' : 'Record outcome'))),
  ]);
}


/// What was collected for this delivery's invoice, read from the payment ledger: a collection awaiting verification is shown but is not yet subtracted from what the customer owes.
class _MoneyCard extends StatelessWidget {
  final Map<String, dynamic> c;
  const _MoneyCard(this.c);
  Widget _kv(String k, String v, {bool strong = false}) => Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
    Flexible(child: Text(k, style: const TextStyle(color: InaivoColors.inkMuted))), const SizedBox(width: 12), Flexible(child: Text(v, textAlign: TextAlign.end, style: TextStyle(fontWeight: strong ? FontWeight.w800 : FontWeight.w600)))]));
  @override
  Widget build(BuildContext context) {
    final pays = rows(c['payments']), pending = paise('${c['pendingTotal']}') ?? 0;
    // Previous outstanding = what the shop owes on its other bills. Money already collected but not yet verified is not asked for again.
    final owed = paise('${c['customerOutstanding']}') ?? 0, thisBill = paise('${c['invoiceRemaining']}') ?? 0;
    final previous = owed > thisBill ? owed - thisBill : 0, waiting = paise('${(c['position'] as Map?)?['awaitingOffice'] ?? c['pendingTotal']}') ?? 0;
    final toCollect = owed > waiting ? owed - waiting : 0;
    String rs(int v) => money('${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}');
    return SectionCard(key: const Key('money'), title: 'Money', subtitle: 'Payment status is separate from delivery', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _kv('Invoice amount (this bill)', money(c['invoiceTotal'])), _kv('Paid and verified', money(c['paidTotal'])),
      if (pending > 0) _kv('Collected, awaiting verification', money(c['pendingTotal'])),
      _kv('Payment status', paymentStatusLabel['${c['paymentStatus']}'] ?? '${c['paymentStatus']}'),
      const Divider(height: 20),
      _kv('Pending on this bill', rs(thisBill)), _kv('Previous outstanding', rs(previous)),
      if (waiting > 0) _kv('Collected, waiting for office', '- ${rs(waiting)}'),
      Container(
        key: const Key('total-to-collect'), margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: toCollect > 0 ? InaivoColors.brick.withValues(alpha: 0.08) : InaivoColors.inkMuted.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          const Expanded(child: Text('Total to collect', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          Text(rs(toCollect), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 22, color: toCollect > 0 ? InaivoColors.brick : null)),
        ]),
      ),
      if (pays.isNotEmpty) ...[const Divider(height: 20), const Text('Collections', style: TextStyle(fontWeight: FontWeight.w700)),
        for (final p in pays) Padding(padding: const EdgeInsets.only(top: 8), child: Column(key: Key('collection-${p['id']}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${money(p['amount'])} · ${payMethodLabel['${p['method']}'] ?? p['method']} · ${collectionStatusLabel['${p['status']}'] ?? p['status']}', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('${s(p['collectedByName'], '')} · ${dateText(p['recordedAt'], time: true)}${p['reference'] != null ? ' · ref ${p['reference']}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        ])),
      ],
    ]));
  }
}

/// A header figure, cases first. The case split comes from the lines, each by its own case size; the total is the server's.
String _ofItems(Map d, String itemKey, String totalKey) {
  final total = n(d[totalKey]);
  final q = mixedSplit([for (final i in rows(d['items'])) (n(i[itemKey]), (i['piecesPerCase'] as num?)?.toInt())]);
  return q.total == total ? mixedText(q.cases, q.loose, total) : mixedText(0, 0, total);
}
