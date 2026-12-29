import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/location_name.dart';
import '../common/qty.dart';
import '../common/qty_fields.dart';
import '../invoices/product_carousel.dart';
import 'load_form.dart';
import 'stock_screens.dart';

typedef _Kind = ({String label, String hint, IconData icon, Color ink});

const _kinds = <String, _Kind>{
  'DAMAGE': (label: 'Damage', hint: 'Broken or spoiled', icon: Icons.broken_image_outlined, ink: Color(0xFFB42318)),
  'SHORTAGE': (label: 'Shortage', hint: 'Missing from stock', icon: Icons.remove_circle_outline, ink: Color(0xFFC2410C)),
  'CORRECTION_ADD': (label: 'Add stock', hint: 'Correct the count up', icon: Icons.add_circle_outline, ink: Color(0xFF2E6420)),
  'CORRECTION_REMOVE': (label: 'Remove stock', hint: 'Correct the count down', icon: Icons.do_not_disturb_on_outlined, ink: Color(0xFF3C5A78)),
};

const _reasons = <String, List<String>>{
  'DAMAGE': ['Broken in transport', 'Leaking bottle or packet', 'Expired', 'Damaged in godown'],
  'SHORTAGE': ['Count does not match', 'Missing after unloading', 'Short from company'],
  'CORRECTION_ADD': ['Counted again, more found', 'Wrong entry earlier'],
  'CORRECTION_REMOVE': ['Counted again, less found', 'Wrong entry earlier'],
};

class AdjustmentsScreen extends ConsumerStatefulWidget {
  const AdjustmentsScreen({super.key});
  @override ConsumerState<AdjustmentsScreen> createState() => _AdjustmentsState();
}

class _AdjustmentsState extends ConsumerState<AdjustmentsScreen> {
  String? _status; int _gen = 0;

  Future<void> _new() async {
    final ok = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const AdjustmentForm()));
    if (ok == true && mounted) setState(() => _gen++);
  }

  Future<void> _approve(Json r) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => _CheckDialog(r: r));
    if (ok == true && mounted) setState(() => _gen++);
  }

  Widget _card(Json r, bool approve) {
    final kind = _kinds[r['kind']] ?? (label: titleCase(r['kind'] as String?), hint: '', icon: Icons.tune, ink: InaivoColors.inkMuted);
    final pending = r['status'] == 'PENDING';
    return Container(key: ValueKey('adj-${r['id']}'), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: kind.ink.withValues(alpha: pending ? .55 : .25), width: pending ? 1.5 : 1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(width: 42, height: 42, decoration: BoxDecoration(color: kind.ink.withValues(alpha: .1), borderRadius: BorderRadius.circular(12)), child: Icon(kind.icon, color: kind.ink)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s(r['productName']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            Text('${kind.label} · ${locationLabel(r['location'])}', style: TextStyle(color: kind.ink, fontWeight: FontWeight.w700, fontSize: 12.5)),
          ])),
          chip(r['status'] as String?),
        ]),
        const SizedBox(height: 10),
        Text(mixedText(r['cases'], r['loosePieces'], r['quantityPieces']), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: kind.ink)),
        const SizedBox(height: 6),
        Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: InaivoColors.paper, borderRadius: BorderRadius.circular(8)), child: Text('Reason: ${s(r['reason'])}', style: const TextStyle(fontSize: 13))),
        const SizedBox(height: 6),
        Text('${s(r['adjustmentNumber'])} · Requested ${dateText(r['requestedAt'], time: true)} by ${s(r['requestedByName'])}${r['reviewNote'] != null ? '\nOffice note: ${r['reviewNote']}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
        if (pending && approve) Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [
          Expanded(child: FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 46)), onPressed: () => _approve(r), icon: const Icon(Icons.fact_check_outlined), label: const Text('Check & approve'))),
          const SizedBox(width: 8),
          OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(96, 46), foregroundColor: InaivoColors.brick), onPressed: () async { if (await decide(context, ref, '/inventory/adjustments/${r['id']}/decision', noun: 'adjustment', approve: false, effect: '') && mounted) setState(() => _gen++); }, child: const Text('Reject')),
        ])),
      ]));
  }

  @override
  Widget build(BuildContext context) {
    final write = canDo(ref, 'inventory:write'), approve = canDo(ref, 'inventory:approve');
    return PageScaffold(refreshable: false, title: 'Damage, Shortage & Adjustments', subtitle: 'Stock changes only after an administrator checks and approves the request.',
      actions: [if (write) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: _new, icon: const Icon(Icons.add), label: const Text('New adjustment'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChoiceRow(options: const [(null, 'All'), ('PENDING', 'Pending'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_gen$_status'), path: '/inventory/adjustments', query: {'status': _status}..removeWhere((_, v) => v == null), emptyTitle: 'No adjustments yet',
          itemBuilder: (c, r) => _card(r, approve)),
      ]));
  }
}

/// The administrator's check: what is asked, what the record shows now, and a tick that the goods or the count were really seen.
class _CheckDialog extends ConsumerStatefulWidget {
  final Json r;
  const _CheckDialog({required this.r});
  @override ConsumerState<_CheckDialog> createState() => _CheckDialogState();
}

class _CheckDialogState extends ConsumerState<_CheckDialog> {
  bool _seen = false, _busy = false; final _note = TextEditingController();
  late final Future<Json> _stock = ref.read(apiProvider).map('/inventory/stock/${widget.r['productId']}');
  @override void dispose() { _note.dispose(); super.dispose(); }

  Widget _line(String label, String value) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    SizedBox(width: 92, child: Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))),
    Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)))]));

  @override
  Widget build(BuildContext context) {
    final r = widget.r, kind = _kinds[r['kind']];
    return AlertDialog(title: const Text('Check before approving'), scrollable: true, content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _line('Product', s(r['productName'])), _line('Change', '${kind?.label ?? r['kind']} · ${mixedText(r['cases'], r['loosePieces'], r['quantityPieces'])}'),
      _line('Place', locationLabel(r['location'])), _line('Reason', s(r['reason'])), _line('Asked by', s(r['requestedByName'])),
      FutureBuilder<Json>(future: _stock, builder: (c, snap) {
        final d = snap.data;
        if (d == null) return const SizedBox.shrink();
        final here = [...rows(d['godown']), ...rows(d['vehicles'])].where((x) => '${x['locationId']}' == '${r['locationId']}').toList();
        final row = here.isEmpty ? null : here.first;
        return _line('Stock now', row == null ? 'None at this place' : describeQty(n(row['totalPieces']), (row['piecesPerCase'] as num?)?.toInt()));
      }),
      const SizedBox(height: 8),
      CheckboxListTile(key: const Key('adj-checked'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: _seen, onChanged: (v) => setState(() => _seen = v == true),
        title: const Text('I have checked the goods or the count, and it matches this request.', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
      TextField(controller: _note, maxLength: 300, decoration: deco('Note (optional)')),
      const Text('Approving changes the stock record now. It cannot be undone.', style: TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
    ])), actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
      FilledButton(key: const Key('adj-approve'), style: FilledButton.styleFrom(minimumSize: const Size(110, 44)), onPressed: !_seen || _busy ? null : () async {
        setState(() => _busy = true);
        final ok = await runAction(context, () => ref.read(apiProvider).post('/inventory/adjustments/${r['id']}/decision', {'approve': true, if (_note.text.trim().length >= 3) 'note': _note.text.trim()}), success: 'Approved.');
        if (!context.mounted) return;
        if (ok) { Navigator.pop(context, true); } else { setState(() => _busy = false); }
      }, child: const Text('Approve')),
    ]);
  }
}

/// New request: what happened, where, which product (the same sideways product cards as Create Bill), how much and why.
class AdjustmentForm extends ConsumerStatefulWidget {
  const AdjustmentForm({super.key});
  @override ConsumerState<AdjustmentForm> createState() => _AdjustmentFormState();
}

class _AdjustmentFormState extends ConsumerState<AdjustmentForm> {
  String? _location; String _kind = 'DAMAGE'; Json? _product; final _cases = TextEditingController(), _loose = TextEditingController(), _reason = TextEditingController(); bool _busy = false;
  // Damage, shortage and corrections are raised against the godown only; vehicle differences are settled by the daily closing count.
  String? _placeName; bool _placeFailed = false;
  @override void initState() { super.initState(); _loadPlace(); }
  Future<void> _loadPlace() async {
    try {
      final all = await ref.read(apiProvider).list('/inventory/locations');
      final godown = all.firstWhere((l) => l['active'] == true && l['locationType'] == 'GODOWN');
      if (mounted) setState(() { _location = '${godown['id']}'; _placeName = locationLabel(godown['name']); });
    } catch (_) { if (mounted) setState(() => _placeFailed = true); }
  }
  @override void dispose() { _cases.dispose(); _loose.dispose(); _reason.dispose(); super.dispose(); }
  int get _c => int.tryParse(_cases.text.trim()) ?? 0;
  int get _l => int.tryParse(_loose.text.trim()) ?? 0;
  int? get _per { final v = _product?['piecesPerCase']; return v == null || n(v) < 1 ? null : n(v); }
  String? get _id => _product == null ? null : '${_product!['productId']}';
  // Taking stock out cannot exceed what is at that place; adding stock has no limit.
  Json? _held; bool _heldFailed = false;
  Future<void> _loadHeld() async {
    final id = _id; _held = null; _heldFailed = false;
    if (id == null) return;
    try { final d = await ref.read(apiProvider).map('/inventory/stock/$id'); if (mounted && _id == id) setState(() => _held = d); } catch (_) { if (mounted) setState(() => _heldFailed = true); }
  }
  int? get _availAt {
    if (_kind == 'CORRECTION_ADD' || _product == null || _location == null) return null;
    if (_heldFailed) return 0;
    final d = _held; if (d == null) return null;
    for (final r in [...rows(d['godown']), ...rows(d['vehicles'])]) { if ('${r['locationId']}' == _location) return n(r['availablePieces'] ?? r['totalPieces']); }
    return 0;
  }
  bool get _tooMany { final a = _availAt; return a != null && _c * (_per ?? 0) + _l > a; }

  /// What still has to be filled in, in the order of the form.
  String? get _missing => _location == null ? (_placeFailed ? 'The godown could not be loaded. Close and try again.' : 'Loading the godown…') : _product == null ? 'Choose the product.' : _c + _l <= 0 ? 'Enter the quantity.' : _tooMany ? 'That is more than the stock at this place.' : _reason.text.trim().length < 3 ? 'Write the reason.' : null;

  Widget _step(String number, String title, Widget child) => Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [CircleAvatar(radius: 11, backgroundColor: InaivoColors.forest, child: Text(number, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800))), const SizedBox(width: 8),
        Expanded(child: Text.rich(TextSpan(text: title, children: const [TextSpan(text: ' *', style: TextStyle(color: InaivoColors.brick))]), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)))]),
      const SizedBox(height: 10), child]));

  Widget _kindTile(String key) {
    final k = _kinds[key]!, on = _kind == key;
    return InkWell(key: ValueKey('kind-$key'), borderRadius: BorderRadius.circular(12), onTap: () => setState(() => _kind = key),
      child: Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: on ? k.ink : k.ink.withValues(alpha: .08), borderRadius: BorderRadius.circular(12), border: Border.all(color: on ? k.ink : k.ink.withValues(alpha: .35), width: 1.4)),
        child: Row(children: [Icon(k.icon, color: on ? Colors.white : k.ink), const SizedBox(width: 8), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k.label, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: on ? Colors.white : k.ink)),
          Text(k.hint, style: TextStyle(fontSize: 10.5, color: on ? Colors.white : InaivoColors.inkMuted))]))])));
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    final ok = await runAction(context, () => ref.read(apiProvider).post('/inventory/adjustments', {'locationId': _location, 'productId': _id, 'kind': _kind, 'cases': _c, 'loose': _l, 'reason': _reason.text.trim()}), success: 'Sent to the administrator for approval.');
    if (!mounted) return;
    if (ok) { Navigator.pop(context, true); } else { setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final missing = _missing;
    return Scaffold(
      backgroundColor: InaivoColors.paper,
      appBar: AppBar(title: const Text('New adjustment')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(14), children: [
        _step('1', 'What happened?', Column(children: [
          for (final pair in const [['DAMAGE', 'SHORTAGE'], ['CORRECTION_ADD', 'CORRECTION_REMOVE']]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(children: [Expanded(child: _kindTile(pair[0])), const SizedBox(width: 8), Expanded(child: _kindTile(pair[1]))])),
        ])),
        _step('2', 'Which product and how much?', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_placeName != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(key: const Key('adj-place'), children: [const Icon(Icons.warehouse_outlined, size: 18, color: InaivoColors.forest), const SizedBox(width: 6), Text('Stock of $_placeName', style: const TextStyle(fontWeight: FontWeight.w700, color: InaivoColors.forest))])),
          ProductCarousel(source: loadStockProvider, showPrice: false, showStock: false, selectOnce: true, isSelected: (id) => _id == id, onSelect: (h) { setState(() => _product = h); _loadHeld(); return null; }),
          if (_product != null) ...[
            Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(10)),
              child: Text('Selected: ${s(_product!['name'])}', key: const Key('adj-selected'), style: const TextStyle(fontWeight: FontWeight.w800))),
            QtyFields(cases: _cases, loose: _loose, perCase: _per, available: _availAt, where: 'at this place', hideSummary: true, onChanged: () => setState(() {})),
          ],
        ])),
        _step('3', 'Why?', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 6, runSpacing: 6, children: [for (final r in _reasons[_kind]!) ActionChip(label: Text(r, style: const TextStyle(fontSize: 12.5)), backgroundColor: Colors.white, onPressed: () => setState(() => _reason.text = r))]),
          const SizedBox(height: 10),
          TextField(key: const Key('adj-reason'), controller: _reason, maxLength: 500, maxLines: 2, onChanged: (_) => setState(() {}), decoration: deco('Reason (required)')),
        ])),
      ])),
      bottomNavigationBar: SafeArea(child: Container(color: Colors.white, padding: const EdgeInsets.fromLTRB(14, 8, 14, 10), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(missing ?? 'Ready. The administrator checks it before stock changes.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: missing == null ? InaivoColors.forest : InaivoColors.inkMuted)),
        const SizedBox(height: 6),
        FilledButton.icon(key: const Key('adj-submit'), onPressed: missing == null && !_busy ? _submit : null, icon: const Icon(Icons.send), label: Text(_busy ? 'Sending…' : 'Send for approval')),
      ]))),
    );
  }
}
