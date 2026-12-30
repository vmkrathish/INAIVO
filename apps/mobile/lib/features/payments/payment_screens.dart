import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'payment_rules.dart';
import 'pay_rules.dart';
import 'collector_day.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'confirm_money.dart';
import 'day_sheet.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

const methodLabel = {'RETURN_CREDIT': 'Return credit', 'CASH': 'Cash', 'UPI': 'UPI', 'BANK_TRANSFER': 'Bank transfer', 'OTHER': 'Other'};
/// What every screen shows for a payment: the stage when there is one, else the status.
const stateLabel = {
  'NOT_SUBMITTED': 'Pending · not submitted', 'AWAITING_VERIFICATION': 'Pending verification', 'FLAGGED': 'Flagged', 'PENDING': 'Pending',
  'CONFIRMED': 'Confirmed', 'REJECTED': 'Rejected', 'REVERSED': 'Reversed', 'CANCELLED': 'Cancelled', 'FAILED': 'Failed',
};
const eventLabel = {
  'RECORDED': 'Recorded', 'SUBMITTED': 'Submitted for verification', 'VERIFIED': 'Verified', 'REJECTED': 'Rejected', 'FLAGGED': 'Sent back to the salesman',
  'REFERENCE_UPDATED': 'Reference updated', 'REVERSAL_REQUESTED': 'Reversal requested', 'REVERSAL_DECLINED': 'Reversal declined', 'REVERSED': 'Reversed', 'CANCELLED': 'Cancelled by the salesman',
};
Tone stateTone(String? k) => switch (k) {
  'CONFIRMED' => Tone.good, 'AWAITING_VERIFICATION' => Tone.info, 'NOT_SUBMITTED' || 'PENDING' => Tone.wait, 'FLAGGED' || 'REJECTED' || 'REVERSED' || 'FAILED' => Tone.bad, _ => Tone.neutral,
};
/// Same rule as the database: a UPI transaction reference is 6-40 letters, digits or . _ @ / - and starts with a letter or digit.
bool validUpiRef(String v) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9._@/-]{5,39}$').hasMatch(v.trim());
Widget payState(Json p) { final k = '${p['stage'] ?? p['status']}'; return StatusChip(stateLabel[k] ?? titleCase(k), tone: stateTone(k)); }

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
class PaymentsScreen extends ConsumerStatefulWidget {
  const PaymentsScreen({super.key});
  @override ConsumerState<PaymentsScreen> createState() => _PaymentsState();
}
class _PaymentsState extends ConsumerState<PaymentsScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async => _loadCounts();

  String? _tab; String _search = ''; int _rev = 0; Json _counts = const {};
  String _when = 'today'; DateTime? _picked; // a salesman sees one day at a time; 'all' is the full history
  bool get _staff => canDo(ref, 'payment:verify');
  bool get _collector => canDo(ref, 'payment:collect');
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _loadCounts(); }); }
  Future<void> _loadCounts() async {
    if (!_staff) return;
    try { final c = await ref.read(apiProvider).map('/payments/counts'); if (mounted) setState(() => _counts = c); } catch (_) {}
  }
  Future<void> _choose(String v) async {
    if (v != 'pick') { setState(() => _when = v); return; }
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _picked ?? now, firstDate: DateTime(2026), lastDate: now);
    if (d != null && mounted) setState(() { _picked = d; _when = 'pick'; });
  }
  @override
  Widget build(BuildContext context) {
    final staff = _staff, tab = _tab ?? (staff ? 'awaiting' : null);
    final mineByDay = _collector && !staff;
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final day = switch (_when) { 'yesterday' => DateTime(now.year, now.month, now.day - 1), 'pick' => _picked!, _ => DateTime(now.year, now.month, now.day) };
    final title = staff ? 'Payments' : _collector ? 'My collections' : 'My payments';
    final query = <String, dynamic>{
      if (tab == 'awaiting') 'stage': 'awaiting',
      if (tab == 'PENDING' || tab == 'CONFIRMED' || tab == 'REJECTED' || tab == 'REVERSED' || tab == 'CANCELLED') 'status': tab,
      if (_search.isNotEmpty) 'search': _search,
    };
    final reversals = staff && tab == 'reversals';
    return PageScaffold(title: title, subtitle: staff ? 'Verify salesman collections and review reversals' : _collector ? 'Cash and UPI you collected, and where each stands' : 'Payments received on your invoices',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (mineByDay) ...[
          Align(alignment: Alignment.centerLeft, child: SegmentedTabs<String>(key: const ValueKey('collector-day'), options: [
            const ('today', 'Today'), const ('yesterday', 'Yesterday'), ('pick', _when == 'pick' ? dateText(_picked!.toIso8601String().substring(0, 10)) : 'Pick date'), const ('all', 'All'),
          ], value: _when, onChanged: _choose)),
          const SizedBox(height: 12),
        ],
        if (mineByDay && _when != 'all') ...[
          const _Note(Tone.info, 'A collection does not reduce the customer’s balance until the office verifies it.'),
          CollectorDay(key: ValueKey('day-${day.toIso8601String()}'), day: day, isToday: _when == 'today'),
        ] else ...[
        if (staff) ChoiceRow(options: [
          ('awaiting', 'Awaiting verification (${n(_counts['awaitingVerification'])})'), (null, 'All payments'), ('reversals', 'Reversals (${n(_counts['openReversalRequests'])})'),
        ], value: tab, onChanged: (v) => setState(() => _tab = v ?? 'all'))
        else if (_collector) ChoiceRow(options: const [(null, 'All'), ('PENDING', 'Pending'), ('CONFIRMED', 'Confirmed'), ('REJECTED', 'Rejected'), ('CANCELLED', 'Cancelled')], value: tab, onChanged: (v) => setState(() => _tab = v)),
        if (staff || _collector) Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(top: 8),
          child: actionButton(staff ? 'Day sheet' : 'Daily cash / UPI report', () => showDialog(context: context, builder: (_) => Dialog.fullscreen(child: staff ? const DaySheet() : const DailyMoneyReport())), icon: Icons.summarize_outlined))),
        const SizedBox(height: 10),
        if (!reversals) SearchField(hint: 'Search payment, shop or invoice', onChanged: (v) => setState(() => _search = v)),
        const SizedBox(height: 12),
        if (_collector && !staff) const _Note(Tone.info, 'A collection does not reduce the customer’s balance until the office verifies it.'),
        if (reversals)
          PagedList(key: ValueKey('rev$_rev'), path: '/payments/reversals', query: const {}, emptyTitle: 'No reversal requests', itemBuilder: (c, r) => RecordCard(
            title: '${s(r['paymentReference'])} · ${money(r['amount'])}', subtitle: '${s(r['shopName'])}${r['invoiceNumber'] == null ? '' : ' · ${r['invoiceNumber']}'}',
            trailing: StatusChip(titleCase('${r['status']}'), tone: r['status'] == 'REQUESTED' ? Tone.wait : r['status'] == 'EXECUTED' ? Tone.bad : Tone.neutral),
            lines: ['Reason: ${s(r['reason'])}', 'Requested by ${s(r['requestedByName'])} · ${dateText(r['requestedAt'], time: true)}'],
            onTap: () async { await context.push('/payments/${r['paymentId']}'); if (mounted) { setState(() => _rev++); _loadCounts(); } }))
        else
          PagedList(key: ValueKey('pay${tab}_${_search}_$_rev'), path: '/payments', query: query, emptyTitle: tab == 'awaiting' ? 'Nothing waiting for verification' : 'No payments yet',
            emptyBody: _collector && !staff ? 'Record a collection from an invoice.' : null,
            itemBuilder: (c, p) => RecordCard(
              title: '${s(p['paymentReference'])} · ${money(p['amount'])}', subtitle: '${s(p['shopName'])}${p['invoiceNumber'] == null ? '' : ' · ${p['invoiceNumber']}'}',
              trailing: payState(p), chips: [StatusChip(methodLabel['${p['method']}'] ?? s(p['method']), tone: Tone.neutral),
                if (p['method'] == 'UPI' && p['stage'] == 'AWAITING_VERIFICATION' && canDo(ref, 'payment:verify')) ActionChip(key: ValueKey('ack-${p['id']}'), avatar: const Icon(Icons.verified_outlined, size: 18, color: InaivoColors.forest), label: const Text('Acknowledge UPI'),
                  onPressed: () async { if (await acknowledgeUpi(context, ref.read(apiProvider), paymentId: '${p['id']}', amount: money(p['amount']), shop: s(p['shopName']), reference: p['reference'] as String?) && mounted) { setState(() => _rev++); _loadCounts(); } })],
              lines: [
                if (p['reference'] != null) 'Ref ${p['reference']}',
                if (staff && p['collectorName'] != null) 'Collected by ${p['collectorName']}',
                if (staff && p['verifierName'] != null) 'Verified by ${p['verifierName']} · ${dateText(p['verifiedAt'], time: true)}',
                dateText(p['receivedAt'], time: true),
                if (p['flagReason'] != null && p['status'] == 'PENDING') 'Sent back: ${p['flagReason']}',
                if (p['status'] == 'REJECTED' && p['reviewNote'] != null) 'Rejected: ${p['reviewNote']}',
              ],
              onTap: () async { await context.push('/payments/${p['id']}'); if (mounted) { setState(() => _rev++); _loadCounts(); } })),
        ],
      ]));
  }
}

// ---------------------------------------------------------------- detail
class PaymentDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const PaymentDetailScreen({super.key, required this.id});
  @override ConsumerState<PaymentDetailScreen> createState() => _PaymentDetailState();
}
class _PaymentDetailState extends ConsumerState<PaymentDetailScreen> with PullRefresh {
  @override Future<void> onPullRefresh() => _load();
  Json? _p; Object? _error; bool _loading = true, _busy = false;
  @override void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try { final p = await ref.read(apiProvider).map('/payments/${widget.id}'); if (mounted) setState(() { _p = p; _loading = false; _error = null; }); }
    catch (e) { if (mounted) setState(() { _error = e; _loading = false; }); }
  }
  Future<void> _act(String path, String done, {Json? body, bool patch = false}) async {
    setState(() => _busy = true);
    final api = ref.read(apiProvider);
    final ok = await runAction(context, () => patch ? api.patch('/payments/${widget.id}/$path', body) : api.post('/payments/${widget.id}/$path', body), success: done);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) await _load();
  }
  Future<void> _withReason(String path, String done, String title, String label, {bool danger = false, String confirm = 'Confirm', String? body}) async {
    final r = await reasonDialog(context, title: title, label: label, confirm: confirm, danger: danger, body: body);
    if (r != null && mounted) await _act(path, done, body: {'reason': r});
  }
  Future<void> _withdraw(Json p) async {
    final ok = await confirmDialog(context, title: 'Withdraw this collection?', confirm: 'Withdraw collection', danger: true,
      body: '${money(p['amount'])} for ${s(p['shopName'])} will be withdrawn and marked cancelled. It was never submitted and never changed the balance. The record stays in your history as cancelled.');
    if (ok && mounted) await _act('cancel', 'Collection cancelled.');
  }
  Future<void> _decline(Json p) async {
    final r = await reasonDialog(context, title: 'Decline the reversal request?', label: 'Reason for declining', confirm: 'Decline', body: 'The payment stays confirmed.');
    if (r == null || !mounted) return;
    setState(() => _busy = true);
    final ok = await runAction(context, () => ref.read(apiProvider).post('/payments/reversals/${p['openReversalId']}/decline', {'reason': r}), success: 'Request declined.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) await _load();
  }
  Future<void> _editReference(Json p) async {
    final c = TextEditingController(text: s(p['reference'], ''));
    final r = await showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(title: const Text('UPI transaction reference'), scrollable: true,
      content: TextField(controller: c, maxLength: 40, onChanged: (_) => set(() {}), decoration: deco('Transaction reference').copyWith(errorText: c.text.isNotEmpty && !validUpiRef(c.text) ? '6-40 letters or digits (. _ @ / - allowed)' : null)),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')), FilledButton(onPressed: validUpiRef(c.text) ? () => Navigator.pop(ctx, c.text.trim()) : null, child: const Text('Save reference'))])));
    c.dispose();
    if (r != null && mounted) await _act('reference', 'Reference saved.', body: {'reference': r}, patch: true);
  }
  @override
  Widget build(BuildContext context) {
    if (_loading) return const PageScaffold(title: 'Payment', child: LoadingPanel());
    if (_error != null || _p == null) return PageScaffold(title: 'Payment', child: ErrorPanel(_error ?? 'Not found', onRetry: () { setState(() => _loading = true); _load(); }));
    final p = _p!, me = ref.watch(authUserProvider);
    final status = '${p['status']}', pending = status == 'PENDING', confirmed = status == 'CONFIRMED', submitted = p['submittedAt'] != null;
    final mine = p['collectorId'] != null && p['collectorId'] == me?.id;
    final collector = canDo(ref, 'payment:collect') && mine && pending && !submitted;
    final verifier = canDo(ref, 'payment:verify') && pending && submitted && !mine;
    final admin = canDo(ref, 'payment:reverse') && confirmed;
    final requester = canDo(ref, 'payment:reversal:request') && confirmed && !canDo(ref, 'payment:reverse') && p['openReversalId'] == null;
    final staff = canDo(ref, 'payment:verify');
    final amount = money(p['amount']);
    final events = rows(p['events']);
    return PageScaffold(title: s(p['paymentReference']), subtitle: '${s(p['shopName'])} · $amount · ${methodLabel['${p['method']}'] ?? s(p['method'])}', actions: [payState(p)],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (pending && !submitted && p['flagReason'] == null) const _Note(Tone.info, 'Not submitted yet. This collection does not change the customer’s balance until the office verifies it.'),
        if (pending && submitted) const _Note(Tone.info, 'Waiting for the office to verify. The customer’s balance has not changed.'),
        if (pending && p['flagReason'] != null) _Note(Tone.wait, 'Sent back by the office: ${p['flagReason']}'),
        if (status == 'CANCELLED') const _Note(Tone.info, 'Cancelled before it was submitted. The record is kept for audit; it never changed any balance.'),
        if (status == 'REJECTED') _Note(Tone.bad, 'Rejected${p['rejectedByName'] != null ? ' by ${p['rejectedByName']}' : ''}: ${s(p['reviewNote'])}'),
        if (status == 'REVERSED') _Note(Tone.bad, 'Reversed${p['reversedByName'] != null ? ' by ${p['reversedByName']}' : ''} on ${dateText(p['reversedAt'], time: true)}. The record is kept; it no longer counts toward any balance.'),
        if (confirmed && p['openReversalId'] != null) _Note(Tone.wait, 'Reversal requested: ${s(p['openReversalReason'])}'),
        ActionRow([
          if (collector) actionButton('Submit for verification', () => _act('submit', 'Submitted for verification.'), icon: Icons.send_outlined, primary: true, busy: _busy),
          if (collector) actionButton('Withdraw collection', _busy ? null : () => _withdraw(p), icon: Icons.undo, danger: true),
          if (collector && p['method'] == 'UPI') actionButton(p['reference'] == null ? 'Add reference' : 'Edit reference', _busy ? null : () => _editReference(p), icon: Icons.edit_outlined),
          if (verifier && p['method'] == 'UPI') actionButton('Acknowledge UPI', () async {
            if (await acknowledgeUpi(context, ref.read(apiProvider), paymentId: widget.id, amount: amount, shop: s(p['shopName']), reference: p['reference'] as String?) && mounted) _load();
          }, icon: Icons.verified_outlined, primary: true, busy: _busy),
          if (verifier && p['method'] != 'UPI') actionButton('Verify', () async {
            final ok = await confirmDialog(context, title: 'Verify this collection?', confirm: 'Verify and apply',
              body: 'Confirm that $amount was received from ${s(p['shopName'])}. It will be applied to their oldest unpaid invoices and reduce what they owe.');
            if (ok && mounted) await _act('verify', 'Verified. The balance has been updated.');
          }, icon: Icons.check, primary: true, busy: _busy),
          if (verifier) actionButton('Send back', _busy ? null : () => _withReason('flag', 'Sent back to the salesman.', 'Send back to the salesman?', 'What needs fixing', confirm: 'Send back', body: 'The salesman can correct the reference and submit it again.'), icon: Icons.reply),
          if (verifier) actionButton('Reject', _busy ? null : () => _withReason('reject', 'Collection rejected.', 'Reject this collection?', 'Reason for rejecting', danger: true, confirm: 'Reject', body: 'The collection is kept on record as rejected and never changes the customer’s balance.'), icon: Icons.close, danger: true),
          if (requester) actionButton('Request reversal', _busy ? null : () => _withReason('reversal-request', 'Reversal requested.', 'Request a reversal?', 'Reason for the reversal', confirm: 'Send request', body: 'Only the administrator can reverse a confirmed payment. Your request and reason go to them.'), icon: Icons.undo),
          if (admin) actionButton('Reverse payment', _busy ? null : () => _withReason('reverse', 'Payment reversed.', 'Reverse this payment?', 'Reason for the reversal', danger: true, confirm: 'Reverse payment', body: '$amount is taken out of every balance and the invoices become unpaid again. The payment and its history stay on record.'), icon: Icons.undo, danger: true),
          if (admin && p['openReversalId'] != null) actionButton('Decline request', _busy ? null : () => _decline(p), icon: Icons.block),
        ]),
        const SizedBox(height: 12),
        SectionCard(title: 'Payment', child: Column(children: [
          _kv('Amount', amount), _kv('Method', methodLabel['${p['method']}'] ?? s(p['method'])), _kv('Reference', s(p['reference'])), _kv('Recorded', dateText(p['receivedAt'], time: true)),
          if (p['invoiceId'] != null) _kv('Invoice', s(p['invoiceNumber']), onTap: () => context.push('/invoices/${p['invoiceId']}')),
          if (staff) _kv('Collected by', s(p['collectorName'])),
          if (staff && p['verifiedAt'] != null) _kv('Verified', '${s(p['verifierName'], '')} · ${dateText(p['verifiedAt'], time: true)}'),
        ])),
        const SizedBox(height: 12),
        SectionCard(title: 'Applied to invoices', subtitle: confirmed ? null : status == 'REVERSED' ? 'Kept for history; no longer counted.' : 'Nothing is applied until it is verified.', child: rows(p['allocations']).isEmpty
          ? const Text('None.', style: TextStyle(color: InaivoColors.inkMuted))
          : Column(children: [for (final a in rows(p['allocations'])) _kv(s(a['invoiceNumber']), money(a['amount']), onTap: () => context.push('/invoices/${a['invoiceId']}'))])),
        if (p['events'] != null) ...[
          const SizedBox(height: 12),
          SectionCard(title: 'History', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final e in events) Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(eventLabel['${e['event']}'] ?? titleCase('${e['event']}'), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${s(e['actorName'], 'System')} · ${dateText(e['createdAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
              if (e['note'] != null) Text('${e['note']}'),
            ])),
          ])),
        ],
      ]));
  }
  Widget _kv(String k, String v, {VoidCallback? onTap}) => InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
    Text(k, style: const TextStyle(color: InaivoColors.inkMuted)), const SizedBox(width: 12), Flexible(child: Text(v, textAlign: TextAlign.end, style: TextStyle(fontWeight: FontWeight.w600, color: onTap == null ? null : InaivoColors.forest)))])));
}

// ---------------------------------------------------------------- salesman collection
/// A salesman records cash or UPI he collected. It stays pending until the office verifies it.
class CollectionDialog extends ConsumerStatefulWidget {
  final String invoiceId; final String? outstanding;
  const CollectionDialog({super.key, required this.invoiceId, this.outstanding});
  @override ConsumerState<CollectionDialog> createState() => _CollectionDialogState();
}
class _CollectionDialogState extends ConsumerState<CollectionDialog> {
  late final _amount = TextEditingController(text: widget.outstanding ?? '');
  final _ref = TextEditingController();
  PaymentRules get _rules => ref.watch(paymentRulesProvider).value ?? defaultPaymentRules;
  bool get _upiOk => !(_rules.upiReference && _method == 'UPI') || validUpiRef(_ref.text);
  final _key = newKey(); String _method = 'CASH'; bool _busy = false;   // one key per dialog: a retry never records a second collection
  Payable? _payable; String? _capped;
  @override void initState() {
    super.initState();
    _payable = widget.outstanding == null ? null : Payable(thisDue: toPaise(widget.outstanding));
    fetchPayable(ref.read(apiProvider), widget.invoiceId).then((p) {
      if (!mounted || p == null) return;
      setState(() {
        _payable = p;
        if (_amount.text.isEmpty && p.total > 0) _amount.text = plainAmount(p.thisDue < p.total ? p.thisDue : p.total);
        _check();
      });
    });
  }
  void _check() => _capped = capNonCash(_amount, _method, _payable);
  @override void dispose() { _amount.dispose(); _ref.dispose(); super.dispose(); }
  bool get _amountOk => RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(_amount.text.trim()) && (double.tryParse(_amount.text.trim()) ?? 0) > 0;
  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('Record collection'), scrollable: true, content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(_rules.officeVerifies ? 'This stays pending and does not change the balance until the office verifies it.' : 'This reduces the balance at once.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
    const SizedBox(height: 12),
    TextField(key: const Key('collect-amount'), controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))], onChanged: (_) => setState(_check),
      decoration: deco('Amount collected', prefix: '₹ ').copyWith(errorText: _amount.text.isNotEmpty && !_amountOk ? 'Enter an amount with at most 2 decimals' : null)),
    if (_capped != null) PayNote(_capped!, warn: true)
    else if (extraNote(toPaise(_amount.text), _payable) != null) PayNote(extraNote(toPaise(_amount.text), _payable)!),
    const SizedBox(height: 12),
    DropdownButtonFormField<String>(initialValue: _method, decoration: deco('Method'), items: const [DropdownMenuItem(value: 'CASH', child: Text('Cash')), DropdownMenuItem(value: 'UPI', child: Text('UPI'))], onChanged: (v) => setState(() { _method = v ?? 'CASH'; _check(); })),
    if (_method == 'UPI' && _rules.upiReference) ...[const SizedBox(height: 12), TextField(key: const Key('upiref'), controller: _ref, maxLength: 40, onChanged: (_) => setState(() {}), decoration: deco('UPI transaction ID', help: '6 to 40 letters or digits'))],
  ]), actions: [
    TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Close')),
    FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: _amountOk && _upiOk && !_busy ? () async {
      if (!await confirmMoney(context, amount: money(_amount.text.trim()), method: _method == 'CASH' ? 'Cash' : 'UPI', shop: 'this bill')) return;
      if (!mounted) return;
      setState(() => _busy = true);
      final api = ref.read(apiProvider);
      final ok = await runAction(context, () async {
        final made = await api.postWith('/invoices/${widget.invoiceId}/collections',
          {'amount': _amount.text.trim(), 'method': _method, if (_method == 'UPI' && _rules.upiReference) 'reference': _ref.text.trim()}, headers: {'Idempotency-Key': _key});
        if (made is Map && made['id'] != null) await api.post('/payments/${made['id']}/submit', null);
      }, success: _rules.officeVerifies ? 'Money recorded and sent to the office to verify.' : 'Money recorded.');
      if (!context.mounted) return;
      if (ok) { Navigator.pop(context, true); } else { setState(() => _busy = false); }
    } : null, child: Text(_busy ? 'Saving…' : 'Record collection')),
  ]);
}

// ---------------------------------------------------------------- daily closing: cash and UPI
class DailyMoneyReport extends ConsumerStatefulWidget {
  const DailyMoneyReport({super.key});
  @override ConsumerState<DailyMoneyReport> createState() => _DailyMoneyState();
}
class _DailyMoneyState extends ConsumerState<DailyMoneyReport> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await _fetch();
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  DateTime _day = DateTime.now();
  late Future<Json> _f = _fetch();
  String get _iso => '${_day.year}-${_day.month.toString().padLeft(2, '0')}-${_day.day.toString().padLeft(2, '0')}';
  Future<Json> _fetch() => ref.read(apiProvider).map('/payments/daily', query: {'date': _iso});
  Future<void> _pick() async {
    final picked = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2026), lastDate: DateTime.now());
    if (picked != null && mounted) setState(() { _day = picked; _f = _fetch(); });
  }
  String _sum(Map t) => 'Cash ${money(t['cash'])} · UPI ${money(t['upi'])}${(double.tryParse('${t['other']}') ?? 0) > 0 ? ' · Bank/other ${money(t['other'])}' : ''}';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Money report · $_iso'), actions: [IconButton(tooltip: 'Choose date', onPressed: _pick, icon: const Icon(Icons.calendar_today_outlined))]),
    body: PullToRefresh(child: FutureBuilder<Json>(future: _f, builder: (c, snap) {
      if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _fetch(); }));
      if (!snap.hasData) return const LoadingPanel();
      final r = snap.data!, t = r['totals'] as Map;
      return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(16), children: [
        SectionCard(title: 'Total ${money(t['total'])}', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_sum(t), style: const TextStyle(fontWeight: FontWeight.w700)), Text('Waiting for office check: ${money(t['waiting'])}')])),
        for (final person in rows(r['collectors'])) Padding(padding: const EdgeInsets.only(top: 12), child: SectionCard(title: '${s(person['name'])} · ${money((person['totals'] as Map)['total'])}', subtitle: _sum(person['totals'] as Map),
          child: Column(children: [for (final x in rows(person['payments'])) ListTile(contentPadding: EdgeInsets.zero, dense: true,
            title: Text('${s(x['shopName'])} · ${money(x['amount'])}'),
            subtitle: Text('${methodLabel['${x['method']}'] ?? x['method']}${x['reference'] == null ? '' : ' · ID ${x['reference']}'} · ${s(x['invoiceNumber'], '')} · ${x['status'] == 'PENDING' ? 'Not checked yet' : 'Confirmed'}${extraOf(x).isEmpty ? '' : '\n${extraOf(x)}'}'))]))),
        if (rows(r['collectors']).isEmpty) const Padding(padding: EdgeInsets.only(top: 24), child: Center(child: Text('No money recorded on this day.'))),
      ]);
    })));
}
