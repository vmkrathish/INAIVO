// ignore_for_file: curly_braces_in_flow_control_structures
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';
import 'invoice_screens.dart';

class _Line {
  final String productId, name, code, key; final int perCase; final bool complementary; final String? orderItemId, defaultRate;
  final TextEditingController cases, pieces, rate;
  _Line({required this.productId, required this.name, required this.code, required this.perCase, required this.complementary, this.orderItemId, this.defaultRate, int c = 0, int p = 0, String r = ''})
      : key = '$productId-${complementary ? 'F' : 'O'}', cases = TextEditingController(text: c == 0 ? '' : '$c'), pieces = TextEditingController(text: p == 0 ? '' : '$p'), rate = TextEditingController(text: r);
  int get c => int.tryParse(cases.text.trim()) ?? 0;
  int get p => int.tryParse(pieces.text.trim()) ?? 0;
  Normalized? get normalized => normalizeQty(cases.text, pieces.text, perCase);
  /// Estimated line amount for the screen only (the server computes the real one): rate per case x pieces / pieces per case, whole paise, half up.
  String? get estimate {
    if (complementary) return '0.00';
    final rt = _paise((rate.text.trim().isNotEmpty ? rate.text.trim() : defaultRate) ?? ''), t = totalFor(cases.text, pieces.text, perCase);
    if (rt == null || t == null) return null;
    final per = perCase < 1 ? 1 : perCase, v = (rt * t * 2 + per) ~/ (per * 2);
    return '${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}';
  }
  void dispose() { cases.dispose(); pieces.dispose(); rate.dispose(); }
}
int? _paise(String v) { final m = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(v.trim()); return m == null ? null : int.parse(m.group(1)!) * 100 + int.parse((m.group(2) ?? '').padRight(2, '0')); }

/// New manual invoice (customer + products) or edit of an existing draft. The server computes every amount and refuses a stale save.
class InvoiceEditorScreen extends ConsumerStatefulWidget {
  final String? id;
  const InvoiceEditorScreen({super.key, this.id});
  @override ConsumerState<InvoiceEditorScreen> createState() => _EditorState();
}
class _EditorState extends ConsumerState<InvoiceEditorScreen> {
  final _key = newKey();   // one idempotency key per screen: a retry can never create a second bill
  final List<_Line> _lines = []; Json? _customer, _loaded; Object? _error; bool _loading = false, _saving = false, _touched = false;
  final _vehicle = TextEditingController(), _notes = TextEditingController(), _payAmount = TextEditingController(), _payRef = TextEditingController(); String _payMethod = 'CASH'; bool _issueNow = true;
  @override void initState() { super.initState(); if (widget.id != null) _load(); }
  @override void dispose() { for (final l in _lines) { l.dispose(); } _vehicle.dispose(); _notes.dispose(); _payAmount.dispose(); _payRef.dispose(); super.dispose(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final d = await ref.read(apiProvider).map('/invoices/${widget.id}');
      if (!mounted) return;
      setState(() {
        _loaded = d; _vehicle.text = s(d['vehicleNumber'], ''); _notes.text = s(d['notes'], '');
        for (final l in rows(d['lines'])) {
          final per = l['piecesPerCase'] == null ? 1 : n(l['piecesPerCase']), q = n(l['quantityPieces']), free = l['lineType'] == 'COMPLEMENTARY';
          _lines.add(_Line(productId: '${l['productId']}', name: s(l['productName']), code: s(l['productCode'], ''), perCase: per, complementary: free, orderItemId: l['orderItemId'] as String?, c: q ~/ per, p: q % per, r: free ? '' : '${l['ratePerCase'] ?? ''}'));
        }
        _loading = false;
      });
    } catch (e) { if (mounted) setState(() { _error = e; _loading = false; }); }
  }

  List<String> get _problems {
    final out = <String>[];
    if (widget.id == null && _customer == null) out.add('Choose a shop.');
    if (_lines.isEmpty) out.add('Add at least one product.');
    for (final l in _lines) {
      if (l.c + l.p == 0) out.add('${l.name}: enter cases or pieces.');
      if (l.normalized == null) out.add('${l.name}: that quantity is not valid.');
      final r = l.rate.text.trim(); if (!l.complementary && r.isNotEmpty && !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(r)) out.add('${l.name}: rate with at most 2 decimals.');
    }
    final pay = _payAmount.text.trim();
    if (widget.id == null && pay.isNotEmpty && (_paise(pay) == null || _paise(pay) == 0)) out.add('Enter the payment received as a number with at most 2 decimals.');
    if (widget.id == null && pay.isNotEmpty && !_issueNow) out.add('A payment can only be recorded on an issued invoice. Turn on “Issue the invoice now”.');
    return out;
  }

  Future<void> _save() async {
    if (_saving) return;   // never submit twice
    setState(() { _saving = true; _touched = true; });
    final lines = [for (final l in _lines) {'productId': l.productId, 'cases': l.normalized?.cases ?? l.c, 'pieces': l.normalized?.loose ?? l.p, 'lineType': l.complementary ? 'COMPLEMENTARY' : 'ORDERED', if (!l.complementary && l.rate.text.trim().isNotEmpty) 'ratePerCase': l.rate.text.trim(), if (l.orderItemId != null) 'orderItemId': l.orderItemId}];
    try {
      final api = ref.read(apiProvider);
      Json d; var step = 'saved'; String? failure;
      if (widget.id != null) {
        d = await api.put('/invoices/${widget.id}', {'lines': lines, 'vehicleNumber': _vehicle.text.trim().isEmpty ? null : _vehicle.text.trim(), 'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(), 'expectedUpdatedAt': _loaded?['updatedAt']}) as Json;
      } else {
        d = await api.postWith('/invoices', {'customerId': _customer!['id'], 'lines': lines, if (_vehicle.text.trim().isNotEmpty) 'vehicleNumber': _vehicle.text.trim(), if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim()}, headers: {'Idempotency-Key': _key}) as Json;
        if (_issueNow) {
          try { d = await api.post('/invoices/${d['id']}/issue', {}) as Json; step = 'issued'; } catch (e) { step = 'issue-failed'; failure = failureText(e); }
          if (step == 'issued' && _payAmount.text.trim().isNotEmpty) {
            try { d = await api.post('/invoices/${d['id']}/payments', {'amount': _payAmount.text.trim(), 'method': _payMethod, if (_payRef.text.trim().isNotEmpty) 'reference': _payRef.text.trim()}) as Json; step = 'paid'; } catch (e) { step = 'pay-failed'; failure = failureText(e); }
          }
        }
      }
      ref.invalidate(invoiceProvider('${d['id']}'));
      if (mounted) {
        final msg = switch (step) { 'issue-failed' => 'The draft was saved but could not be issued: $failure', 'pay-failed' => 'Invoice ${d['invoiceNumber']} was issued, but the payment was not recorded: $failure', 'paid' => 'Invoice ${d['invoiceNumber']} issued and payment recorded.', 'issued' => 'Invoice ${d['invoiceNumber']} issued.', _ => 'Draft saved.' };
        notify(context, msg, error: step.endsWith('failed'));
        context.go('/invoices/${d['id']}');
      }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _saving = false); }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.id == null ? 'Create bill' : 'Edit draft';
    if (_loading) return PageScaffold(refreshable: false, title: title, child: const LoadingPanel());
    if (_error != null) return PageScaffold(refreshable: false, title: title, child: ErrorPanel(_error!, onRetry: _load));
    if (!canDo(ref, 'invoice:manage')) return PageScaffold(refreshable: false, title: title, child: const EmptyState(title: 'Not allowed', body: 'Your role cannot create or edit invoices.', icon: Icons.lock_outline));
    final problems = _problems;
    return PageScaffold(refreshable: false, title: title, subtitle: widget.id == null ? 'Record a customer’s purchase: pick the shop, add the products, note any payment received. The server calculates every amount.' : 'Amounts are calculated by the server when you save.', actions: [TextButton.icon(onPressed: () => context.go(widget.id == null ? '/invoices' : '/invoices/${widget.id}'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(title: 'Shop', child: widget.id != null ? Text('${s(_loaded?['shopName'])} · ${s(_loaded?['customerCode'], '')}', style: const TextStyle(fontWeight: FontWeight.w600))
          : _CustomerPicker(value: _customer, onChanged: (c) => setState(() { _customer = c; _touched = true; }))),
        const SizedBox(height: 16),
        SectionCard(title: 'Products', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _ProductPicker(onPick: (h, free) => setState(() {
            final key = '${h['productId']}-${free ? 'F' : 'O'}';
            if (_lines.any((l) => l.key == key)) { notify(context, 'That product is already on the invoice as ${free ? 'complementary' : 'ordered'}.', error: true); return; }
            _touched = true;
            _lines.add(_Line(productId: '${h['productId']}', name: s(h['name']), code: s(h['productCode'], ''), perCase: n(h['piecesPerCase']) < 1 ? 1 : n(h['piecesPerCase']), complementary: free, defaultRate: h['ratePerCase'] as String?));
          })),
          const SizedBox(height: 12),
          if (_lines.isEmpty) const EmptyState(title: 'No products yet', body: 'Search above to add the first product.', icon: Icons.inventory_2_outlined)
          else for (var i = 0; i < _lines.length; i++) _LineEditor(line: _lines[i], onChanged: () => setState(() => _touched = true), onRemove: () => setState(() { _touched = true; _lines.removeAt(i).dispose(); })),
        ])),
        const SizedBox(height: 16),
        if (widget.id == null) ...[
          SectionCard(title: 'Payment received (optional)', subtitle: 'Leave the amount empty if nothing was paid yet. It is recorded against the invoice number once issued.', child: Column(children: [
            DropdownButtonFormField<String>(initialValue: _payMethod, decoration: deco('Payment method'), items: const [DropdownMenuItem(value: 'CASH', child: Text('Cash')), DropdownMenuItem(value: 'UPI', child: Text('UPI')), DropdownMenuItem(value: 'BANK_TRANSFER', child: Text('Bank transfer')), DropdownMenuItem(value: 'OTHER', child: Text('Other'))], onChanged: (v) => setState(() => _payMethod = v ?? 'CASH')),
            const SizedBox(height: 8), TextField(controller: _payAmount, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))], onChanged: (_) => setState(() => _touched = true), decoration: deco('Amount received', prefix: '₹ ')),
            const SizedBox(height: 8), TextField(controller: _payRef, maxLength: 150, decoration: deco('Payment reference', help: 'Optional: UPI transaction ID, cheque number…')),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Issue the invoice now'), subtitle: const Text('Turn off to keep it as a draft.'), value: _issueNow, onChanged: (v) => setState(() => _issueNow = v)),
          ])),
          const SizedBox(height: 12),
          Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(10)), child: const Text('A bill recorded here creates an invoice and its payment. It does not change godown or vehicle stock; stock moves only through loading, sales and approved stock operations.')),
          const SizedBox(height: 16),
        ],
        SectionCard(title: 'Details', child: Column(children: [
          TextField(controller: _vehicle, maxLength: 30, decoration: deco('Vehicle number', help: 'Optional. Printed on the invoice.')), const SizedBox(height: 8),
          TextField(controller: _notes, maxLength: 500, maxLines: 3, decoration: deco('Note or reference', help: 'Optional. Only staff see this; it is not printed.')),
        ])),
        if (_touched && problems.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.amberTint, borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final p in problems) Text('• $p', style: const TextStyle(color: InaivoColors.amber))]))),
        const SizedBox(height: 16),
        Align(alignment: Alignment.centerLeft, child: FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(200, 48)), onPressed: problems.isEmpty && !_saving && (widget.id != null || _customer != null) ? _save : null, icon: const Icon(Icons.save_outlined), label: Text(_saving ? 'Saving…' : (widget.id == null && _issueNow ? (_payAmount.text.trim().isNotEmpty ? 'Save, issue and record payment' : 'Save and issue invoice') : 'Save draft and preview')))),
      ]));
  }
}

class _LineEditor extends StatelessWidget {
  final _Line line; final VoidCallback onChanged, onRemove;
  const _LineEditor({required this.line, required this.onChanged, required this.onRemove});
  @override
  Widget build(BuildContext context) {
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12), decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Text(line.name, style: const TextStyle(fontWeight: FontWeight.w700))), if (line.complementary) const StatusChip('Complementary', tone: Tone.info),
          IconButton(tooltip: 'Remove ${line.name}', onPressed: onRemove, icon: const Icon(Icons.delete_outline, color: InaivoColors.brick))]),
        Text('${line.code} · ${line.perCase} per case', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        Builder(builder: (_) { final nm = line.normalized, est = line.estimate; if (nm == null || nm.total == 0) return const SizedBox.shrink();
          return Padding(padding: const EdgeInsets.only(top: 4), child: Text('${piecesText(nm.total)}${line.perCase > 1 && (nm.cases != line.c || nm.loose != line.p) ? ' (counts as ${caseCountText(nm.cases)} + ${piecesText(nm.loose)})' : ''}${est != null ? ' · Line total ${rs(est)}' : ''}', key: const Key('line-total'), style: const TextStyle(fontSize: 12.5))); }),
        const SizedBox(height: 8),
        LayoutBuilder(builder: (context, c) {
          final cases = TextField(controller: line.cases, keyboardType: TextInputType.number, inputFormatters: digits, onChanged: (_) => onChanged(), decoration: deco('Cases'));
          final pcs = TextField(controller: line.pieces, keyboardType: TextInputType.number, inputFormatters: digits, onChanged: (_) => onChanged(), decoration: deco('Loose pieces'));
          final rate = line.complementary ? const Padding(padding: EdgeInsets.only(top: 14), child: Text('Free', style: TextStyle(color: InaivoColors.inkMuted)))
            : TextField(controller: line.rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))], onChanged: (_) => onChanged(),
                decoration: deco('Rate per case', hint: line.defaultRate == null ? 'Approved price' : 'Approved ${rs(line.defaultRate)}', prefix: '₹ '));
          return c.maxWidth < 420 ? Column(children: [Row(children: [Expanded(child: cases), const SizedBox(width: 10), Expanded(child: pcs)]), const SizedBox(height: 10), rate])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: cases), const SizedBox(width: 10), Expanded(child: pcs), const SizedBox(width: 10), Expanded(child: rate)]);
        }),
      ]));
  }
}

class _CustomerPicker extends ConsumerStatefulWidget {
  final Json? value; final ValueChanged<Json?> onChanged;
  const _CustomerPicker({required this.value, required this.onChanged});
  @override ConsumerState<_CustomerPicker> createState() => _CustomerPickerState();
}
class _CustomerPickerState extends ConsumerState<_CustomerPicker> {
  String _q = ''; Future<List<Json>>? _f;
  @override void initState() { super.initState(); _f = _search(); }
  Future<List<Json>> _search() => ref.read(apiProvider).list('/invoices/lookup/customers', query: {'search': _q});
  @override
  Widget build(BuildContext context) {
    final v = widget.value;
    if (v != null) return Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(v['shopName']), style: const TextStyle(fontWeight: FontWeight.w700)), Text('${s(v['customerCode'], '')}${v['city'] != null ? ' · ${v['city']}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted))])),
      OutlinedButton(onPressed: () => widget.onChanged(null), child: const Text('Change'))]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SearchField(hint: 'Shop, owner, phone or customer ID', onChanged: (t) => setState(() { _q = t; _f = _search(); })),
      const SizedBox(height: 8),
      FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
        if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _f = _search()));
        if (!snap.hasData) return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()));
        if (snap.data!.isEmpty) return const Padding(padding: EdgeInsets.all(8), child: Text('No shop matches.', style: TextStyle(color: InaivoColors.inkMuted)));
        return Column(children: [for (final h in snap.data!) ListTile(dense: true, title: Text(s(h['shopName'])), subtitle: Text('${s(h['customerCode'], '')}${h['city'] != null ? ' · ${h['city']}' : ''}'), onTap: () => widget.onChanged(h))]);
      }),
    ]);
  }
}

class _ProductPicker extends ConsumerStatefulWidget {
  final void Function(Json hit, bool complementary) onPick;
  const _ProductPicker({required this.onPick});
  @override ConsumerState<_ProductPicker> createState() => _ProductPickerState();
}
class _ProductPickerState extends ConsumerState<_ProductPicker> {
  String _q = ''; Future<List<Json>>? _f;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    SearchField(hint: 'Add a product: search by name or code', onChanged: (t) => setState(() { _q = t; _f = t.isEmpty ? null : ref.read(apiProvider).list('/invoices/lookup/products', query: {'search': t}); })),
    if (_q.isNotEmpty) FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
      if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _f = ref.read(apiProvider).list('/invoices/lookup/products', query: {'search': _q})));
      if (!snap.hasData) return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()));
      if (snap.data!.isEmpty) return const Padding(padding: EdgeInsets.all(8), child: Text('No product matches.', style: TextStyle(color: InaivoColors.inkMuted)));
      return Column(children: [for (final h in snap.data!) Padding(padding: const EdgeInsets.only(top: 8), child: Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(h['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
          Text('${s(h['productCode'])} · ${h['piecesPerCase']} per case · ${h['ratePerCase'] != null ? 'approved ${rs(h['ratePerCase'])}' : 'no approved price'}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          const SizedBox(height: 6), ActionRow([actionButton('Add', () => widget.onPick(h, false), icon: Icons.add), actionButton('Add as complementary', () => widget.onPick(h, true), icon: Icons.card_giftcard)]),
        ])))]);
    }),
  ]);
}
