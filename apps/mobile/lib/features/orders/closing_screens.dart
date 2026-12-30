import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../../widgets/step_run.dart';
import '../common/common.dart';
import '../inventory/vehicle_sheets.dart';
import '../common/qty.dart';
import '../inventory/line_sale.dart';
import '../inventory/stock_screens.dart' show decide;
import 'closing_day.dart';
import '../payments/confirm_money.dart';
import '../payments/pay_rules.dart';

/// Daily closing: the end-of-day count of each vehicle, in plain words with large targets. The server owns every figure.
///
/// The pop-ups are plain [Dialog]s, not scrollable AlertDialogs: an AlertDialog measures its content first, which content that
/// sizes itself to the screen cannot answer, and the pop-up then stayed blank.

const _amberBg = Color(0xFFFDF1CF), _amberInk = Color(0xFF7A5300), _greenBg = Color(0xFFE6F2E1), _redBg = Color(0xFFFBE9E5);

String _products(int n) => n == 1 ? '1 product does not match' : '$n products do not match';

/// The one sentence a person needs about a closing.
(String, IconData, Color, Color) _result(Map<String, dynamic> d, int wrong) => d['status'] == 'REJECTED'
    ? ('Sent back to count again', Icons.replay, InaivoColors.brick, _redBg)
    : wrong == 0
        ? ('All stock matches', Icons.check_circle, InaivoColors.forest, _greenBg)
        : (_products(wrong), Icons.error, _amberInk, _amberBg);

class _Banner extends StatelessWidget {
  final IconData icon; final String text; final String? more; final Color ink, fill;
  const _Banner({required this.icon, required this.text, required this.ink, required this.fill, this.more});
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: ink, size: 24),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text, style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 15.5)),
          if (more != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(more!, style: const TextStyle(fontSize: 13.5))),
        ])),
      ]));
}

class ClosingScreen extends ConsumerStatefulWidget {
  const ClosingScreen({super.key});
  @override
  ConsumerState<ClosingScreen> createState() => _ClosingState();
}

class _ClosingState extends ConsumerState<ClosingScreen> {
  String _tab = 'ALL';
  int _gen = 0;

  Future<void> _open(Widget popup) async {
    final changed = await showDialog<bool>(context: context, builder: (_) => popup);
    if (changed == true && mounted) setState(() => _gen++);
  }

  @override
  Widget build(BuildContext context) {
    final submit = canDo(ref, 'closing:submit'), review = canDo(ref, 'closing:review');
    final status = _tab == 'OPEN' ? 'SUBMITTED' : _tab == 'ALL' ? null : _tab;
    return PageScaffold(
      title: review ? 'End of day stock check' : 'Daily closing',
      subtitle: review ? 'See what each salesman counted in the vehicle. Tap a card to check it.' : 'At the end of the day, count what is left in your vehicle.',
      actions: [
        if (submit) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(200, 52)), onPressed: () => _open(const _CountDialog()), icon: const Icon(Icons.inventory_2_outlined), label: const Text('Count my vehicle')),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (review && canDo(ref, 'inventory:read')) Padding(padding: const EdgeInsets.only(bottom: 14), child: Material(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(16),
          child: ListTile(key: const Key('open-vehicle-day'), leading: const Icon(Icons.calculate_outlined, color: InaivoColors.forest), trailing: const Icon(Icons.chevron_right),
            title: const Text('Taken vs returned', style: TextStyle(fontWeight: FontWeight.w800)), subtitle: const Text('Value that went out on each vehicle today'),
            onTap: () => context.go('/closing/vehicle-day')))),
        Padding(padding: const EdgeInsets.only(bottom: 14), child: Material(color: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: InaivoColors.line)),
          child: ListTile(key: const Key('closing-history'), leading: const Icon(Icons.history, color: InaivoColors.forest), trailing: const Icon(Icons.chevron_right),
            title: const Text('Past days and day sheets', style: TextStyle(fontWeight: FontWeight.w800)), subtitle: const Text('See an earlier day, view or download its sheet'),
            onTap: () async {
              await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => ClosingHistoryScreen(
                  open: (c, id) async => await showDialog<bool>(context: c, builder: (_) => _ClosingDialog(id: id)) == true)));
              if (mounted) setState(() => _gen++);
            }))),
        if (canDo(ref, 'sale:line') || review) const LineSalesDay(hideWhenEmpty: true, padding: EdgeInsets.only(bottom: 14)),
        ChoiceRow(
            options: review ? const [('ALL', 'All'), ('OPEN', 'To check'), ('REVIEWED', 'Accepted'), ('REJECTED', 'Sent back')] : const [('ALL', 'All'), ('REJECTED', 'Sent back')],
            value: _tab,
            onChanged: (v) => setState(() => _tab = v ?? 'ALL')),
        const SizedBox(height: 14),
        PagedList(
            key: ValueKey('$_gen$_tab'),
            path: '/closings',
            query: {'status': status}..removeWhere((_, v) => v == null),
            emptyTitle: 'Nothing here',
            itemBuilder: (c, r) => _ClosingCard(r, review: review, onTap: () => _open(_ClosingDialog(id: '${r['id']}')))),
      ]),
    );
  }
}

class _ClosingCard extends StatelessWidget {
  final Map<String, dynamic> r; final bool review; final VoidCallback onTap;
  const _ClosingCard(this.r, {required this.review, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final waiting = r['status'] == 'SUBMITTED';
    final (text, icon, ink, fill) = _result(r, n(r['varianceLines']));
    const muted = TextStyle(color: InaivoColors.inkMuted, fontSize: 13.5);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: InaivoColors.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const CircleAvatar(radius: 22, backgroundColor: _greenBg, child: Icon(Icons.local_shipping_outlined, color: InaivoColors.forest)),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s(r['vehicleName']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16.5)),
                  Text([if (review) s(r['salesmanName']), dateText(r['closingDate'])].where((e) => e.isNotEmpty).join(' · '), style: muted),
                  Text('${s(r['registrationNumber'])} · ${s(r['closingNumber'])}', style: muted.copyWith(fontSize: 12)),
                ])),
                const Icon(Icons.chevron_right, color: InaivoColors.inkMuted),
              ]),
              const SizedBox(height: 12),
              if (review) _Banner(icon: icon, text: text, ink: ink, fill: fill) else Align(alignment: Alignment.centerLeft, child: chip(r['stage'] as String?)),
              if (review && waiting) const Padding(padding: EdgeInsets.only(top: 10), child: Text('Waiting for you to check', style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w700))),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One pop-up shape: title and close on top, content that scrolls, large buttons that stay in view.
class _Popup extends StatelessWidget {
  final String title; final String? subtitle; final Widget body; final List<Widget> buttons;
  const _Popup({required this.title, required this.body, this.subtitle, this.buttons = const []});
  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 8, 10),
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
                  if (subtitle != null) Text(subtitle!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13.5)),
                ])),
                IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context, false)),
              ]),
            ),
            const Divider(height: 1),
            Flexible(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: body)),
            if (buttons.isNotEmpty) ...[
              const Divider(height: 1),
              Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = 0; i < buttons.length; i++) ...[if (i > 0) const SizedBox(height: 8), buttons[i]],
              ])),
            ],
          ]),
        ),
      );
}

const _loading = SizedBox(height: 220, child: LoadingPanel());

class _ClosingDialog extends ConsumerStatefulWidget {
  final String id;
  const _ClosingDialog({required this.id});
  @override
  ConsumerState<_ClosingDialog> createState() => _ClosingDialogState();
}

class _ClosingDialogState extends ConsumerState<_ClosingDialog> {
  late Future<Json> _f = ref.read(apiProvider).map('/closings/${widget.id}');
  bool _busy = false;

  /// The day's money of this salesman: cash as one total to count, each UPI payment to acknowledge.
  Widget _moneyCard(Json money_, bool open) {
    String rs(Object? x) => money(x);
    final upi = rows(money_['payments']).where((x) => x['method'] == 'UPI').toList();
    return Container(key: const Key('closing-money'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12), decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Cash to count', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
        Text(rs(money_['cash']), key: const Key('cash-total'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 28, color: InaivoColors.forest)),
        if (open) const Text('Count it by hand. Accepting the count marks this cash as received.', style: TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
        for (final x in rows(money_['payments']).where((x) => x['method'] != 'UPI' && extraOf(x).isNotEmpty))
          Text('${s(x['shopName'])}: ${extraOf(x)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: InaivoColors.forest)),
        if (upi.isNotEmpty) ...[
          const Divider(),
          Text('UPI · ${rs(money_['upi'])}', style: const TextStyle(fontWeight: FontWeight.w800)),
          for (final x in upi) Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${s(x['shopName'])} · ${rs(x['amount'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
              Text([s(x['invoiceNumber'], 'Line sale'), if (x['reference'] != null) 'ID ${x['reference']}'].join(' · '), style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
              if (extraOf(x).isNotEmpty) Text(extraOf(x), style: const TextStyle(fontSize: 12, color: InaivoColors.forest)),
            ])),
            const SizedBox(width: 8),
            if (x['status'] == 'CONFIRMED') const Text('Acknowledged ✓', style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w700, fontSize: 12.5))
            else if (x['submitted'] == true && canDo(ref, 'payment:verify')) FilledButton(key: ValueKey('ack-${x['id']}'), style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 12)),
              onPressed: () async { if (await acknowledgeUpi(context, ref.read(apiProvider), paymentId: '${x['id']}', amount: rs(x['amount']), shop: s(x['shopName']), reference: x['reference'] as String?) && mounted) setState(() { _f = ref.read(apiProvider).map('/closings/${widget.id}'); }); }, child: const Text('Acknowledge'))
            else const Text('Not checked', style: TextStyle(color: InaivoColors.amber, fontWeight: FontWeight.w700, fontSize: 12.5)),
          ])),
        ],
      ]));
  }

  /// The administrator's step: approve or reject the stock correction the office's acceptance raised.
  Future<void> _correction(Json i, bool approve, bool last) async {
    setState(() => _busy = true);
    try {
      final pending = await ref.read(apiProvider).map('/inventory/adjustments', query: {'status': 'PENDING', 'limit': 200});
      final found = rows(pending['items']).where((a) => a['adjustmentNumber'] == i['adjustmentNumber']);
      if (!mounted) return;
      if (found.isEmpty) {
        notify(context, 'That correction is not waiting any more.', error: true);
      } else if (await decide(context, ref, '/inventory/adjustments/${found.first['id']}/decision', noun: 'correction', approve: approve,
          effect: approve ? 'Approving changes the stock record now. It cannot be undone.' : '')) {
        if (!mounted) return;
        if (last) {
          Navigator.pop(context, true);
          return;
        }
        _f = ref.read(apiProvider).map('/closings/${widget.id}');
      }
    } catch (e) {
      if (mounted) notify(context, failureText(e), error: true);
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _steps(Object? stage) {
    final at = stage == 'CLOSED' ? 3 : stage == 'AWAITING_ADMIN' ? 2 : 1;
    const names = ['Counted', 'Office check', 'Admin approval'];
    return Padding(padding: const EdgeInsets.only(bottom: 12), child: StepRun(reached: at, builder: (run) => Row(children: [
      for (var k = 0; k < 3; k++) Expanded(child: Column(children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: ClipRRect(borderRadius: BorderRadius.circular(3), child: SizedBox(height: 5, width: double.infinity, child: ColoredBox(color: InaivoColors.line,
          child: Align(alignment: Alignment.centerLeft, child: FractionallySizedBox(widthFactor: (run - k).clamp(0.0, 1.0), heightFactor: 1, child: const ColoredBox(color: InaivoColors.forest))))))),
        const SizedBox(height: 4),
        Text(names[k], textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: k < at ? InaivoColors.forest : InaivoColors.inkMuted)),
      ])),
    ])));
  }

  Future<void> _decide(bool approve) async {
    String? note;
    if (!approve) {
      note = await reasonDialog(context, title: 'Ask to count again?', label: 'What is wrong?', min: 3, confirm: 'Send back', danger: true, body: 'The salesman will be asked to count the vehicle again.');
      if (note == null) return;
    }
    setState(() => _busy = true);
    try {
      final r = await ref.read(apiProvider).post('/closings/${widget.id}/review', {'approve': approve, if (note != null) 'note': note}) as Json;
      if (mounted) {
        notify(context, approve ? (n(r['varianceLines']) > 0 ? 'Accepted. The difference was sent to the administrator to approve.' : 'Accepted. All stock matches.') : 'Sent back to count again.');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) { notify(context, failureText(e), error: true); setState(() => _busy = false); }
    }
  }

  Widget _figure(String label, String value) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
        Expanded(child: Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13.5))),
        const SizedBox(width: 8),
        Flexible(flex: 2, child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
      ]));

  Widget _product(Map<String, dynamic> i) {
    final diff = n(i['variancePieces']);
    final per = casePer(i);
    final gap = per == null ? whole(diff.abs()) : describeQty(diff.abs(), per);
    final (tag, ink, fill) = diff == 0 ? ('Correct', InaivoColors.forest, _greenBg) : diff > 0 ? ('$gap extra', _amberInk, _amberBg) : ('$gap missing', InaivoColors.brick, _redBg);
    return Container(
      key: ValueKey('closing-line-${i['productId'] ?? i['productName']}'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
        const SizedBox(height: 8),
        _figure('Should be', describeQty(n(i['expectedPieces']), per)),
        _figure('Counted', describeQty(n(i['actualPieces']), per)),
        Container(margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(10)),
            child: Text(tag, textAlign: TextAlign.center, style: TextStyle(color: ink, fontWeight: FontWeight.w800, fontSize: 14.5))),
        if (s(i['adjustmentNumber'], '').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Correction ${i['adjustmentNumber']}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final review = canDo(ref, 'closing:review');
    return FutureBuilder<Json>(
      future: _f,
      builder: (c, snap) {
        if (snap.hasError) return _Popup(title: 'Daily closing', body: ErrorPanel(snap.error!));
        if (!snap.hasData) return const _Popup(title: 'Daily closing', body: _loading);
        final d = snap.data!;
        final items = rows(d['items']);
        final wrong = items.where((i) => n(i['variancePieces']) != 0).length;
        final open = d['status'] == 'SUBMITTED';
        final (text, icon, ink, fill) = _result(d, wrong);
        return _Popup(
          title: s(d['vehicleName']),
          subtitle: '${s(d['salesmanName'])} · ${dateText(d['submittedAt'], time: true)} · ${s(d['closingNumber'])}',
          body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (review) ...[
              if (d['status'] != 'REJECTED') _steps(d['stage']),
              LineSalesDay(vehicleId: '${d['vehicleId']}', date: '${d['closingDate']}'.split('T').first, showBills: false, hideWhenEmpty: true, padding: const EdgeInsets.only(bottom: 10)),
              if (d['money'] != null) _moneyCard(Map<String, dynamic>.from(d['money'] as Map), open),
              if (d['status'] != 'REJECTED') Padding(padding: const EdgeInsets.only(bottom: 10), child: SheetButtons(fileName: 'Closing-${d['closingNumber']}.pdf',
                  buildWith: (agency) => closingSheetBytes(ref.read(apiProvider), '${d['closingDate']}'.split('T').first, [{...d, 'id': widget.id}], agency))),
              _Banner(icon: icon, text: text, ink: ink, fill: fill,
                  more: !open ? null : wrong == 0 ? 'You can accept this count.' : 'If the numbers are wrong, ask to count again. If they are right, accept: an administrator then approves the correction.'),
              if (d['reviewNote'] != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text('Note: ${d['reviewNote']}')),
              // products that do not match come first
              for (final i in [...items.where((i) => n(i['variancePieces']) != 0), ...items.where((i) => n(i['variancePieces']) == 0)]) ...[
                _product(i),
                if (i['adjustmentStatus'] == 'PENDING' && canDo(ref, 'inventory:approve'))
                  Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
                    Expanded(child: FilledButton.icon(key: ValueKey('approve-${i['adjustmentNumber']}'), style: FilledButton.styleFrom(minimumSize: const Size(0, 46)), icon: const Icon(Icons.check), label: const Text('Approve correction'),
                        onPressed: _busy ? null : () => _correction(i, true, items.where((x) => x['adjustmentStatus'] == 'PENDING').length == 1))),
                    const SizedBox(width: 8),
                    OutlinedButton(key: ValueKey('reject-${i['adjustmentNumber']}'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), foregroundColor: InaivoColors.brick), onPressed: _busy ? null : () => _correction(i, false, items.where((x) => x['adjustmentStatus'] == 'PENDING').length == 1), child: const Text('Reject')),
                  ])),
              ],
            ] else
              _Banner(
                  icon: Icons.check_circle, ink: InaivoColors.forest, fill: _greenBg, text: 'Your count was sent',
                  more: d['stage'] == 'SENT_BACK' ? 'The office asked you to count again.' : d['stage'] == 'CLOSED' ? 'The office has accepted it.' : 'The office will check it.'),
          ]),
          buttons: [
            if (review && open) ...[
              FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 52)), onPressed: _busy ? null : () => _decide(true), icon: const Icon(Icons.check), label: const Text('Accept count')),
              OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52), foregroundColor: InaivoColors.brick), onPressed: _busy ? null : () => _decide(false), icon: const Icon(Icons.replay), label: const Text('Ask to count again')),
            ],
          ],
        );
      },
    );
  }
}

class _CountDialog extends ConsumerStatefulWidget {
  const _CountDialog();
  @override
  ConsumerState<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends ConsumerState<_CountDialog> {
  late Future<Json> _f = _load();
  late final Future<List<Json>> _mine = ref.read(apiProvider).list('/inventory/my-vehicles').catchError((_) => <Json>[]);
  final Map<String, TextEditingController> _qty = {}, _cases = {}, _loose = {};
  /// Products ticked as "the count matches the record".
  final Set<String> _ticked = {};
  /// Products where the salesman chose to type a different count.
  final Set<String> _typing = {};
  final _notes = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _notes.dispose();
    for (final c in [..._qty.values, ..._cases.values, ..._loose.values]) { c.dispose(); }
    super.dispose();
  }

  /// What to count, plus what the records say each product should be (from the vehicle's stock). Without the second, he just types.
  Future<Json> _load([String? vehicleId]) async {
    final api = ref.read(apiProvider);
    final pv = await api.map('/closings/preview', query: {if (vehicleId != null) 'vehicleId': vehicleId});
    final vehicle = pv['vehicle'] as Map?;
    final expected = <String, int>{};
    if (vehicle != null) {
      try {
        final stock = await api.map('/inventory/my-stock', query: {'vehicleId': vehicle['id']});
        for (final r in rows(stock['flow'])) {
          if (r['currentPieces'] is num) expected['${r['productId']}'] = (r['currentPieces'] as num).toInt();
        }
      } catch (_) {/* counting still works without the recorded figure */}
    }
    return {...pv, 'expected': expected};
  }

  int? _actual(Json p, Map<String, int> expected) {
    final id = '${p['productId']}', per = casePer(p);
    if (_ticked.contains(id)) return expected[id];
    if (per == null) return int.tryParse(_qty[id]?.text.trim() ?? '');
    final c = _cases[id]?.text.trim() ?? '', l = _loose[id]?.text.trim() ?? '';
    return c.isEmpty && l.isEmpty ? null : (int.tryParse(c) ?? 0) * per + (int.tryParse(l) ?? 0);
  }

  Widget _box(Key key, Map<String, TextEditingController> into, String id, String label) => Expanded(child: TextField(
      key: key, controller: into.putIfAbsent(id, TextEditingController.new), keyboardType: TextInputType.number, textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800), inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(7)],
      onChanged: (_) => setState(() => _error = null),
      decoration: InputDecoration(labelText: label, hintText: '0', floatingLabelBehavior: FloatingLabelBehavior.always, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)), isDense: true)));

  Widget _countCard(Json p, Map<String, int> expected) {
    final id = '${p['productId']}', per = casePer(p), known = expected[id], actual = _actual(p, expected);
    final ticked = _ticked.contains(id), typing = _typing.contains(id) || known == null || known < 0;
    final diff = actual != null && known != null ? actual - known : null;
    return Container(
        key: ValueKey('count-card-$id'), margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
            border: Border.all(width: 1.5, color: actual == null ? InaivoColors.line : (diff ?? 0) == 0 ? InaivoColors.forest : diff! < 0 ? InaivoColors.brick : _amberInk)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(s(p['productName']), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16.5))),
            if (per != null) Text('$per pieces per case', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ]),
          if (known != null) Container(
              margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(12)),
              child: Row(children: [
                const Expanded(child: Text('Available in records', style: TextStyle(fontSize: 13))),
                const SizedBox(width: 8),
                Flexible(flex: 2, child: Text(describeQty(known, per), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: InaivoColors.forest))),
              ])),
          if (known != null && known >= 0) Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [
            Expanded(child: OutlinedButton.icon(key: Key('match-$id'),
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 46), backgroundColor: ticked ? InaivoColors.forest : null, foregroundColor: ticked ? Colors.white : InaivoColors.forest),
                icon: Icon(ticked ? Icons.check_box : Icons.check_box_outline_blank), label: const FittedBox(fit: BoxFit.scaleDown, child: Text('Matches')),
                onPressed: () => setState(() { _error = null; _typing.remove(id); if (!_ticked.remove(id)) _ticked.add(id); }))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(key: Key('differs-$id'),
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 46), backgroundColor: !ticked && typing ? _amberBg : null, foregroundColor: _amberInk),
                icon: const Icon(Icons.edit_outlined), label: const FittedBox(fit: BoxFit.scaleDown, child: Text('Different')),
                onPressed: () => setState(() { _error = null; _ticked.remove(id); _typing.add(id); }))),
          ])),
          if (!ticked && typing) Padding(padding: const EdgeInsets.only(top: 14), child: per == null
              ? Row(children: [_box(Key('count-$id'), _qty, id, 'Pieces counted')])
              : Row(children: [_box(Key('cases-$id'), _cases, id, 'Cases'), const SizedBox(width: 10), _box(Key('loose-$id'), _loose, id, 'Pieces')])),
          if (actual != null) Padding(padding: const EdgeInsets.only(top: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (per != null && !ticked) Text('${int.tryParse(_cases[id]?.text ?? '') ?? 0} × $per + ${int.tryParse(_loose[id]?.text ?? '') ?? 0} = ${whole(actual)} pieces', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
            if (diff != null) Text(diff == 0 ? 'Matches the records' : differenceWords(diff, per),
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5, color: diff == 0 ? InaivoColors.forest : diff < 0 ? InaivoColors.brick : _amberInk)),
          ])),
        ]));
  }

  Future<void> _submit(Json pv, List<Json> products) async {
    final expected = (pv['expected'] as Map).cast<String, int>();
    if (products.any((p) => _actual(p, expected) == null)) {
      setState(() => _error = 'Type a number for every product, or tick that it matches. Type 0 if none are left.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final r = await ref.read(apiProvider).post('/closings', {
        'vehicleId': (pv['vehicle'] as Map)['id'],
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
        'lines': [for (final p in products) {'productId': p['productId'], 'actualPieces': _actual(p, expected)}],
      }) as Json;
      if (mounted) { notify(context, 'Count sent to the office (${r['closingNumber']})'); Navigator.pop(context, true); }
    } catch (e) {
      if (mounted) setState(() { _error = failureText(e); _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(
        future: _f,
        builder: (c, snap) {
          const title = 'Count your vehicle';
          if (snap.hasError) return _Popup(title: title, body: ErrorPanel(snap.error!));
          if (!snap.hasData) return const _Popup(title: title, body: _loading);
          final pv = snap.data!, products = rows(pv['products']), today = (pv['today'] as Map?)?.cast<String, dynamic>();
          final vehicle = pv['vehicle'] as Map?, ready = vehicle != null && today == null;
          final expected = (pv['expected'] as Map).cast<String, int>();
          final done = products.where((p) => _actual(p, expected) != null).length;
          final differ = products.where((p) { final a = _actual(p, expected), k = expected['${p['productId']}']; return a != null && k != null && a != k; }).length;
          return _Popup(
            title: title,
            subtitle: vehicle == null ? null : s(vehicle['vehicleName']),
            body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              FutureBuilder<List<Json>>(
                  future: _mine,
                  builder: (c, m) {
                    final mine = m.data ?? const <Json>[];
                    if (mine.length < 2 || vehicle == null) return const SizedBox.shrink();
                    return Padding(padding: const EdgeInsets.only(bottom: 10), child: ChoiceRow(
                        options: [for (final x in mine) ('${x['id']}', s(x['vehicleName']))],
                        value: '${vehicle['id']}',
                        onChanged: (id) => setState(() { _qty.clear(); _cases.clear(); _loose.clear(); _ticked.clear(); _typing.clear(); _error = null; _f = _load(id); })));
                  }),
              if (vehicle == null)
                const _Banner(icon: Icons.info, text: 'No vehicle is assigned to you', more: 'Ask the office to assign one.', ink: _amberInk, fill: _amberBg)
              else if (today != null)
                _Banner(icon: Icons.check_circle, text: "Today's count is already sent", more: '${today['closingNumber']}', ink: InaivoColors.forest, fill: _greenBg)
              else ...[
                Text(expected.isEmpty ? 'Count what is inside the vehicle now and type it below.' : 'Count what is inside the vehicle now. Tick "Matches", or choose "Different" and type your count.', style: const TextStyle(fontSize: 14.5)),
                if (differ > 0) Padding(padding: const EdgeInsets.only(top: 8), child: _Banner(icon: Icons.error, text: _products(differ), ink: _amberInk, fill: _amberBg)),
                for (final p in products) _countCard(p, expected),
                const SizedBox(height: 12),
                TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Note (only if needed)')),
                if (_error != null) Text(_error!, style: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w600)),
              ],
            ]),
            buttons: [
              if (ready) FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: _busy ? null : () => _submit(pv, products),
                  icon: const Icon(Icons.send),
                  label: Text(_busy ? 'Sending…' : 'Send count ($done of ${products.length} filled)')),
            ],
          );
        },
      );
}
