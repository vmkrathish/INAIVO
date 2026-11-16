// ignore_for_file: curly_braces_in_flow_control_structures
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'invoice_screens.dart';

class _Line {
  final String productId, name, code, key; final int perCase; final bool complementary; final String? orderItemId, defaultRate;
  final TextEditingController cases, pieces, rate;
  _Line({required this.productId, required this.name, required this.code, required this.perCase, required this.complementary, this.orderItemId, this.defaultRate, int c = 0, int p = 0, String r = ''})
      : key = '$productId-${complementary ? 'F' : 'O'}', cases = TextEditingController(text: c == 0 ? '' : '$c'), pieces = TextEditingController(text: p == 0 ? '' : '$p'), rate = TextEditingController(text: r);
  int get c => int.tryParse(cases.text.trim()) ?? 0;
  int get p => int.tryParse(pieces.text.trim()) ?? 0;
  void dispose() { cases.dispose(); pieces.dispose(); rate.dispose(); }
}

/// New manual invoice (customer + products) or edit of an existing draft. The server computes every amount and refuses a stale save.
class InvoiceEditorScreen extends ConsumerStatefulWidget {
  final String? id;
  const InvoiceEditorScreen({super.key, this.id});
  @override ConsumerState<InvoiceEditorScreen> createState() => _EditorState();
}
class _EditorState extends ConsumerState<InvoiceEditorScreen> {
  final List<_Line> _lines = []; Json? _customer, _loaded; Object? _error; bool _loading = false, _saving = false, _touched = false;
  final _vehicle = TextEditingController(), _notes = TextEditingController();
  @override void initState() { super.initState(); if (widget.id != null) _load(); }
  @override void dispose() { for (final l in _lines) { l.dispose(); } _vehicle.dispose(); _notes.dispose(); super.dispose(); }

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
      if (l.p >= l.perCase && l.perCase > 1) out.add('${l.name}: loose pieces must be fewer than ${l.perCase}.');
      final r = l.rate.text.trim(); if (!l.complementary && r.isNotEmpty && !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(r)) out.add('${l.name}: rate with at most 2 decimals.');
    }
    return out;
  }

  Future<void> _save() async {
    setState(() { _saving = true; _touched = true; });
    final lines = [for (final l in _lines) {'productId': l.productId, 'cases': l.c, 'pieces': l.p, 'lineType': l.complementary ? 'COMPLEMENTARY' : 'ORDERED', if (!l.complementary && l.rate.text.trim().isNotEmpty) 'ratePerCase': l.rate.text.trim(), if (l.orderItemId != null) 'orderItemId': l.orderItemId}];
    try {
      final api = ref.read(apiProvider);
      final Json d = widget.id == null
          ? await api.postWith('/invoices', {'customerId': _customer!['id'], 'lines': lines, if (_vehicle.text.trim().isNotEmpty) 'vehicleNumber': _vehicle.text.trim(), if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim()}, headers: {'Idempotency-Key': newKey()}) as Json
          : await api.put('/invoices/${widget.id}', {'lines': lines, 'vehicleNumber': _vehicle.text.trim().isEmpty ? null : _vehicle.text.trim(), 'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(), 'expectedUpdatedAt': _loaded?['updatedAt']}) as Json;
      ref.invalidate(invoiceProvider('${d['id']}'));
      if (mounted) { notify(context, 'Draft saved.'); context.go('/invoices/${d['id']}'); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _saving = false); }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.id == null ? 'New invoice' : 'Edit draft';
    if (_loading) return PageScaffold(refreshable: false, title: title, child: const LoadingPanel());
    if (_error != null) return PageScaffold(refreshable: false, title: title, child: ErrorPanel(_error!, onRetry: _load));
    if (!canDo(ref, 'invoice:manage')) return PageScaffold(refreshable: false, title: title, child: const EmptyState(title: 'Not allowed', body: 'Your role cannot create or edit invoices.', icon: Icons.lock_outline));
    final problems = _problems;
    return PageScaffold(refreshable: false, title: title, subtitle: 'Amounts are calculated by the server when you save.', actions: [TextButton.icon(onPressed: () => context.go(widget.id == null ? '/invoices' : '/invoices/${widget.id}'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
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
        SectionCard(title: 'Details', child: Column(children: [
          TextField(controller: _vehicle, maxLength: 30, decoration: deco('Vehicle number', help: 'Optional. Printed on the invoice.')), const SizedBox(height: 8),
          TextField(controller: _notes, maxLength: 500, maxLines: 3, decoration: deco('Internal note', help: 'Optional. Only staff see this; it is not printed.')),
        ])),
        if (_touched && problems.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.amberTint, borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final p in problems) Text('• $p', style: const TextStyle(color: InaivoColors.amber))]))),
        const SizedBox(height: 16),
        Align(alignment: Alignment.centerLeft, child: FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(200, 48)), onPressed: problems.isEmpty && !_saving ? _save : null, icon: const Icon(Icons.save_outlined), label: Text(_saving ? 'Saving…' : 'Save draft and preview'))),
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
