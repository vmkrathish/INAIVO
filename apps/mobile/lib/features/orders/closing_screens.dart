import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../inventory/line_sale.dart';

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
  late final Future<Json> _f = ref.read(apiProvider).map('/closings/${widget.id}');
  bool _busy = false;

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

  Widget _figure(String label, String value) => Expanded(child: Column(children: [
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
        Text(label, textAlign: TextAlign.center, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      ]));

  Widget _product(Map<String, dynamic> i) {
    final diff = n(i['variancePieces']);
    final (tag, ink, fill) = diff == 0 ? ('Correct', InaivoColors.forest, _greenBg) : diff > 0 ? ('${whole(diff)} extra', _amberInk, _amberBg) : ('${whole(-diff)} missing', InaivoColors.brick, _redBg);
    return Container(
      key: ValueKey('closing-line-${i['productId'] ?? i['productName']}'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
        const SizedBox(height: 8),
        Row(children: [
          _figure('Should be', describeQty(n(i['expectedPieces']), (i['casePieces'] as num?)?.toInt())),
          _figure('Counted', describeQty(n(i['actualPieces']), (i['casePieces'] as num?)?.toInt())),
          Expanded(child: Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8), decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(10)),
              child: Text(tag, textAlign: TextAlign.center, style: TextStyle(color: ink, fontWeight: FontWeight.w800, fontSize: 14.5)))),
        ]),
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
              _Banner(icon: icon, text: text, ink: ink, fill: fill,
                  more: !open ? null : wrong == 0 ? 'You can accept this count.' : 'If the numbers are wrong, ask to count again. If they are right, accept: an administrator then approves the correction.'),
              if (d['reviewNote'] != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text('Note: ${d['reviewNote']}')),
              // products that do not match come first
              for (final i in [...items.where((i) => n(i['variancePieces']) != 0), ...items.where((i) => n(i['variancePieces']) == 0)]) _product(i),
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
  late Future<Json> _f = ref.read(apiProvider).map('/closings/preview');
  late final Future<List<Json>> _mine = ref.read(apiProvider).list('/inventory/my-vehicles').catchError((_) => <Json>[]);
  final Map<String, TextEditingController> _qty = {};
  final _notes = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _notes.dispose();
    for (final c in _qty.values) { c.dispose(); }
    super.dispose();
  }

  Future<void> _submit(Json pv, List<Json> products) async {
    if (products.any((p) => (_qty['${p['productId']}']?.text.trim() ?? '').isEmpty)) {
      setState(() => _error = 'Type a number for every product. Type 0 if none are left.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final r = await ref.read(apiProvider).post('/closings', {
        'vehicleId': (pv['vehicle'] as Map)['id'],
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
        'lines': [for (final p in products) {'productId': p['productId'], 'actualPieces': int.parse(_qty['${p['productId']}']!.text.trim())}],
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
          final done = products.where((p) => (_qty['${p['productId']}']?.text ?? '').isNotEmpty).length;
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
                        onChanged: (id) => setState(() { _qty.clear(); _error = null; _f = ref.read(apiProvider).map('/closings/preview', query: {'vehicleId': id}); })));
                  }),
              if (vehicle == null)
                const _Banner(icon: Icons.info, text: 'No vehicle is assigned to you', more: 'Ask the office to assign one.', ink: _amberInk, fill: _amberBg)
              else if (today != null)
                _Banner(icon: Icons.check_circle, text: "Today's count is already sent", more: '${today['closingNumber']}', ink: InaivoColors.forest, fill: _greenBg)
              else ...[
                const Text('Count what is inside the vehicle now and type the number of pieces.', style: TextStyle(fontSize: 14.5)),
                for (final p in products)
                  Container(
                    margin: const EdgeInsets.only(top: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(12)),
                    child: Row(children: [
                      Expanded(child: Text(s(p['productName']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5))),
                      const SizedBox(width: 10),
                      SizedBox(width: 110, child: TextField(
                          key: Key('count-${p['productId']}'),
                          controller: _qty.putIfAbsent('${p['productId']}', TextEditingController.new),
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(7)],
                          onChanged: (_) => setState(() => _error = null),
                          decoration: const InputDecoration(hintText: '0', border: OutlineInputBorder(), isDense: true))),
                    ]),
                  ),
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
