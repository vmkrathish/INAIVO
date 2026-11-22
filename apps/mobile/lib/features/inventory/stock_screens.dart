import '../../data/live_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'qty_lines.dart';
import '../common/qty.dart';
import '../common/qty_fields.dart';

/// Approve and Reject are two separate actions, each with its own confirmation that states what will happen. Rejecting needs a reason. The server decides who may.
/// [effect] is the consequence of approving (shown before the person confirms).
Future<bool> decide(BuildContext context, WidgetRef ref, String path, {required String noun, required bool approve, required String effect}) async {
  final note = await reasonDialog(context, title: approve ? 'Approve this $noun?' : 'Reject this $noun?', label: approve ? 'Note' : 'Reason for rejecting', min: 3, optional: approve, confirm: approve ? 'Approve' : 'Reject', danger: !approve,
    body: approve ? effect : 'Rejecting closes this $noun and leaves stock unchanged. A reason is required and is recorded with your name and the time. It cannot be undone.');
  if (note == null || !context.mounted) return false;
  return runAction(context, () => ref.read(apiProvider).post(path, {'approve': approve, if (note.isNotEmpty) 'note': note}), success: approve ? 'Approved.' : 'Rejected.');
}

/// The two decision buttons side by side (wrapping on a narrow phone): a green Approve and a red Reject, each acting on its own.
Widget decisionButtons(BuildContext context, WidgetRef ref, String path, {required String noun, required String effect, required VoidCallback onDone}) => ActionRow([
  actionButton('Approve', () async { if (await decide(context, ref, path, noun: noun, approve: true, effect: effect)) onDone(); }, icon: Icons.check_circle_outline, primary: true),
  actionButton('Reject', () async { if (await decide(context, ref, path, noun: noun, approve: false, effect: effect)) onDone(); }, icon: Icons.cancel_outlined, danger: true),
]);

// ---------------------------------------------------------------- Godown stock
/// A short, collapsible key: the same names, colours and icons for Physical, Reserved, Available and Damaged stock.
class _StockLegend extends StatelessWidget {
  const _StockLegend();
  Widget _row(IconData icon, Color c, String name, String text) => Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(icon, size: 18, color: c), const SizedBox(width: 8), Expanded(child: Text.rich(TextSpan(children: [TextSpan(text: name, style: TextStyle(fontWeight: FontWeight.w700, color: c)), TextSpan(text: ' $text')])))]));
  @override
  Widget build(BuildContext context) => Card(margin: EdgeInsets.zero, child: ExpansionTile(key: const Key('stock-legend'), tilePadding: const EdgeInsets.symmetric(horizontal: 12), childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
    title: const Text('What do Physical, Reserved and Available mean?', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)), children: [
    _row(Icons.warehouse_outlined, const Color(0xFF1D4E84), 'Physical Stock:', 'the total present in the godown, including stock that is reserved.'),
    _row(Icons.lock_outline, const Color(0xFF8A5300), 'Reserved Stock:', 'held for confirmed customer orders. It is still in the godown until delivered, but cannot be billed, loaded or written off.'),
    _row(Icons.check_circle_outline, const Color(0xFF146236), 'Available Stock', '= Physical − Reserved: what can be used for new bills, vehicle loading and write-offs.'),
    _row(Icons.report_gmailerrorred_outlined, const Color(0xFF8F2519), 'Damaged Stock:', 'damaged goods that were written off. Already out of Physical Stock, listed separately for information and never sellable.'),
    const Align(alignment: Alignment.centerLeft, child: Text('Quantities show cases and loose pieces: 2 cases + 3 pieces at 12 pieces per case is 27 pieces.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
  ]));
}
class GodownStockScreen extends ConsumerStatefulWidget {
  const GodownStockScreen({super.key});
  @override ConsumerState<GodownStockScreen> createState() => _GodownState();
}
class _GodownState extends ConsumerState<GodownStockScreen> {
  String? _status, _category; String _search = ''; int _gen = 0; List<Json> _categories = const [];
  @override
  Widget build(BuildContext context) {
    final write = canDo(ref, 'inventory:write');
    return PageScaffold(title: 'Godown stock', subtitle: 'Godown Stock shows the quantity of products physically stored in your warehouse. Physical Stock is the total quantity present, Reserved Stock is held for confirmed customer orders, and Available Stock (Physical − Reserved) is what can be used for new bills, loading and write-offs. Damaged Stock is written off, shown separately and never sellable.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _StockLegend(), const SizedBox(height: 8),
        SearchField(hint: 'Search product or code', onChanged: (v) => setState(() => _search = v)),
        const SizedBox(height: 10),
        ChoiceRow(options: const [(null, 'All'), ('IN_STOCK', 'In stock'), ('LOW', 'Low'), ('OUT_OF_STOCK', 'Out of stock')], value: _status, onChanged: (v) => setState(() => _status = v)),
        const SizedBox(height: 8),
        if (_categories.isNotEmpty) ...[
          ChoiceRow(options: [(null, 'All categories'), for (final c in _categories) ('${c['id'] ?? 'none'}', '${s(c['name'], 'Uncategorised')} (${n(c['products'])})')], value: _category, onChanged: (v) => setState(() => _category = v)),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 6),
        PagedList(key: ValueKey(_gen), path: '/inventory/stock', pageSize: 100, query: {'search': _search, 'status': _status, 'categoryId': _category == 'none' ? null : _category}..removeWhere((_, v) => v == null || v == ''),
          emptyTitle: 'No stock matches', emptyBody: 'Try another category or clear the search.',
          header: (raw) {
            final sum = (raw['summary'] as Map?)?.cast<String, dynamic>() ?? {}, cats = rows(raw['categories']);
            if (_categories.isEmpty && cats.isNotEmpty) { WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) setState(() => _categories = cats); }); }
            return Wrap(spacing: 14, runSpacing: 4, children: [Text('${n(sum['products'])} products', style: const TextStyle(fontWeight: FontWeight.w600)), Text('${whole(sum['totalPieces'])} pieces'), Text('${n(sum['low'])} low'), Text('${n(sum['outOfStock'])} out of stock')]);
          },
          itemBuilder: (c, r) => RecordCard(title: s(r['productName']), subtitle: '${s(r['productCode'])}${r['brand'] != null ? ' · ${r['brand']}' : ''}${r['category'] != null ? ' · ${r['category']}' : ''}',
            trailing: chip(r['status'] as String?),
            lines: ['Physical stock: ${describeQty(n(r['totalPieces']), r['piecesPerCase'] == null ? null : n(r['piecesPerCase']))} · ${s(r['location'])}',
              'Reserved: ${piecesText(n(r['reservedPieces']))}${n(r['pendingInwardPieces']) > 0 ? ' · Incoming: ${piecesText(n(r['pendingInwardPieces']))}' : ''}',
              'Available: ${describeQty(n(r['availablePieces']), r['piecesPerCase'] == null ? null : n(r['piecesPerCase']))}',
              if (n(r['damagedPieces']) > 0) 'Damaged (kept apart, not sellable): ${piecesText(n(r['damagedPieces']))}',
              'Alert at or below: ${describeQty(n(r['lowStockAt']), r['piecesPerCase'] == null ? null : n(r['piecesPerCase']))}'],
            onTap: () => showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _ProductStockSheet(row: r, canEdit: write, onSaved: () => setState(() => _gen++))))),
      ]));
  }
}

class _ProductStockSheet extends ConsumerStatefulWidget {
  final Json row; final bool canEdit; final VoidCallback onSaved;
  const _ProductStockSheet({required this.row, required this.canEdit, required this.onSaved});
  @override ConsumerState<_ProductStockSheet> createState() => _ProductStockSheetState();
}
class _ProductStockSheetState extends ConsumerState<_ProductStockSheet> {
  late final Future<Json> _f = ref.read(apiProvider).map('/inventory/stock/${widget.row['productId']}');
  int? get _per { final v = widget.row['piecesPerCase']; return v == null || n(v) < 1 ? null : n(v); }
  late final _lowCases = TextEditingController(text: _per == null ? '0' : '${n(widget.row['lowStockAt']) ~/ _per!}'), _lowLoose = TextEditingController(text: _per == null ? '${n(widget.row['lowStockAt'])}' : '${n(widget.row['lowStockAt']) % _per!}'); bool _busy = false;
  int? get _effective => thresholdPieces(_lowCases.text, _lowLoose.text, _per);
  @override void dispose() { _lowCases.dispose(); _lowLoose.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 16), child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text(s(widget.row['productName']), style: InaivoType.textHeading), Text(s(widget.row['productCode']), style: const TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 12),
    FutureBuilder<Json>(future: _f, builder: (c, snap) {
      if (snap.hasError) return ErrorPanel(snap.error!);
      if (!snap.hasData) return const LoadingPanel();
      final all = [...rows(snap.data!['godown']), ...rows(snap.data!['vehicles'])];
      return SimpleTable(headers: const ['Location', 'Physical stock', 'Reserved', 'Damaged', 'Available'], numeric: const {1, 2, 3, 4}, data: [for (final r in all) [s(r['location']), describeQty(n(r['totalPieces']), r['piecesPerCase'] == null ? null : n(r['piecesPerCase'])), piecesText(n(r['reservedPieces'])), piecesText(n(r['damagedPieces'])), describeQty(n(r['availablePieces']), r['piecesPerCase'] == null ? null : n(r['piecesPerCase']))]]);
    }),
    if (widget.canEdit) ...[
      const SizedBox(height: 14),
      QtyFields(cases: _lowCases, loose: _lowLoose, perCase: _per, casesLabel: 'Low-stock threshold (Cases)', looseLabel: 'Low-stock threshold (Loose pieces)', hideSummary: true, onChanged: () => setState(() {})),
      Padding(padding: const EdgeInsets.only(top: 6), child: Text(_effective == null ? 'Enter whole numbers.' : 'Effective alert level: ${describeQty(_effective!, _per)}. “Low” shows when available stock is at or below this.', key: const Key('effective-threshold'), style: TextStyle(color: _effective == null ? InaivoColors.brick : InaivoColors.inkMuted, fontSize: 12.5))),
      const SizedBox(height: 8),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 48)), onPressed: _busy || _effective == null ? null : () async {
        setState(() => _busy = true);
        final ok = await runAction(context, () => ref.read(apiProvider).put('/inventory/products/${widget.row['productId']}/low-stock', {'cases': int.tryParse(_lowCases.text.trim()) ?? 0, 'loose': int.tryParse(_lowLoose.text.trim()) ?? 0}), success: 'Low-stock level saved.');
        if (!context.mounted) return;
        if (ok) { widget.onSaved(); Navigator.pop(context); } else { setState(() => _busy = false); }
      }, child: const Text('Save alert level')),
    ],
  ])));
}

// ---------------------------------------------------------------- Stock inward
class InwardsScreen extends ConsumerStatefulWidget {
  const InwardsScreen({super.key});
  @override ConsumerState<InwardsScreen> createState() => _InwardsState();
}
class _InwardsState extends ConsumerState<InwardsScreen> {
  String? _status; String _search = '';
  @override
  Widget build(BuildContext context) => PageScaffold(title: 'Stock inward', subtitle: 'Goods received into the godown. Stock changes only when an inward is approved.',
    actions: [if (canDo(ref, 'inventory:write')) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/inventory/inwards/new'), icon: const Icon(Icons.add), label: const Text('New inward'))],
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SearchField(hint: 'Inward number or supplier invoice', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 10),
      ChoiceRow(options: const [(null, 'All'), ('PENDING', 'Pending'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 14),
      PagedList(path: '/inventory/inwards', query: {'status': _status, 'search': _search}..removeWhere((_, v) => v == null || v == ''), emptyTitle: 'No inwards yet',
        itemBuilder: (c, r) => RecordCard(title: s(r['inwardNumber']), subtitle: '${dateText(r['inwardDate'])} · ${s(r['supplier'], 'No supplier')}', trailing: chip(r['status'] as String?),
          lines: ['${n(r['itemCount'])} products · ${whole(r['totalPieces'])} pieces · by ${s(r['submittedByName'])}'], onTap: () => context.go('/inventory/inwards/${r['id']}'))),
    ]));
}

class InwardDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const InwardDetailScreen({super.key, required this.id});
  @override ConsumerState<InwardDetailScreen> createState() => _InwardDetailState();
}
class _InwardDetailState extends ConsumerState<InwardDetailScreen> with PullRefresh {
  late Future<Json> _f = _load(); Json? _last;
  Future<Json> _load() async => _last = await ref.read(apiProvider).map('/inventory/inwards/${widget.id}');
  @override Future<void> onPullRefresh() async { final d = await _load(); if (mounted) setState(() => _f = Future.value(d)); }
  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(future: _f, initialData: _last, builder: (c, snap) {
    if (snap.hasError) return PageScaffold(title: 'Stock inward', child: ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _load(); })));
    if (!snap.hasData) return const PageScaffold(title: 'Stock inward', child: LoadingPanel());
    final d = snap.data!, pending = d['status'] == 'PENDING';
    return PageScaffold(title: s(d['inwardNumber']), subtitle: '${dateText(d['inwardDate'])} · ${s(d['godown'])}', actions: [TextButton.icon(onPressed: () => context.go('/inventory/inwards'), icon: const Icon(Icons.arrow_back), label: const Text('Inwards'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FactList([('Status', chip(d['status'] as String?)), ('Supplier', txt(d['supplier'])), ('Supplier invoice', txt(d['supplierInvoiceNumber'])), ('Submitted by', txt(d['submittedByName'])),
            if (d['approvedByName'] != null) ('Decided by', txt('${d['approvedByName']} · ${dateText(d['approvedAt'], time: true)}')), if (d['decisionNote'] != null) ('Note', txt(d['decisionNote'])), if (d['notes'] != null) ('Remarks', txt(d['notes']))]),
          if (pending && canDo(ref, 'inventory:approve')) Padding(padding: const EdgeInsets.only(top: 12), child: decisionButtons(context, ref, '/inventory/inwards/${widget.id}/decision', noun: 'inward',
            effect: 'Approving adds ${whole(rows(d['items']).fold<int>(0, (t, i) => t + n(i['totalPieces'])))} pieces (${rows(d['items']).length} products) to the godown stock now. It is recorded once and cannot be undone.', onDone: () => setState(() { _f = _load(); }))),
        ])),
        const SizedBox(height: 16),
        SectionCard(title: 'Products', child: SimpleTable(headers: const ['Product', 'Quantity', 'Pieces', 'Unit cost'], numeric: const {1, 2, 3},
          data: [for (final i in rows(d['items'])) [s(i['productName']), casesText(n(i['totalPieces']), i['piecesPerCase'] == null ? null : n(i['piecesPerCase'])), whole(i['totalPieces']), money(i['unitCost'])]])),
      ]));
  });
}

class InwardFormScreen extends ConsumerStatefulWidget {
  const InwardFormScreen({super.key});
  @override ConsumerState<InwardFormScreen> createState() => _InwardFormState();
}
class _InwardFormState extends ConsumerState<InwardFormScreen> {
  final _lines = <QtyLine>[]; final _invoice = TextEditingController(), _notes = TextEditingController(); String? _supplier; bool _busy = false; late Future<List<Json>> _suppliers = ref.read(apiProvider).list('/inventory/suppliers');
  @override void dispose() { _invoice.dispose(); _notes.dispose(); for (final l in _lines) { l.dispose(); } super.dispose(); }
  bool get _ok => _lines.isNotEmpty && _lines.every((l) => l.c + l.l > 0);
  /// Adds a supplier from this form and selects it. The server refuses duplicates and checks the permission.
  Future<void> _addSupplier() async {
    final name = await showDialog<String>(context: context, builder: (_) => const _AddSupplierDialog());
    if (name == null || !mounted) return;
    try {
      final sup = await ref.read(apiProvider).post('/inventory/suppliers', {'name': name}) as Json;
      if (!mounted) return;
      List<Json> fresh = const [];
      try { fresh = await ref.read(apiProvider).list('/inventory/suppliers'); } catch (_) { /* the new supplier is added to the list below either way */ }
      if (!mounted) return;
      final merged = fresh.any((x) => '${x['id']}' == '${sup['id']}') ? fresh : [...fresh, sup];
      setState(() { _suppliers = Future.value(merged); _supplier = '${sup['id']}'; });   // the list holds the new supplier before it is selected
      notify(context, '${s(sup['name'])} added and selected');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
  }
  @override
  Widget build(BuildContext context) => PageScaffold(refreshable: false, title: 'New stock inward', subtitle: 'Submitted for approval. Stock changes when it is approved.', actions: [TextButton.icon(onPressed: () => context.go('/inventory/inwards'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionCard(title: 'Details', child: Column(children: [
        FutureBuilder<List<Json>>(future: _suppliers, builder: (c, snap) => DropdownButtonFormField<String>(key: ValueKey('supplier-${_supplier ?? ''}-${snap.connectionState == ConnectionState.done}'), initialValue: (snap.data ?? const <Json>[]).any((x) => '${x['id']}' == _supplier) ? _supplier : null, isExpanded: true, decoration: deco('Supplier', help: snap.hasError ? 'Suppliers could not be loaded' : null),
          items: [for (final x in snap.data ?? const <Json>[]) DropdownMenuItem(value: '${x['id']}', child: Text(s(x['name'])))], onChanged: (v) => setState(() => _supplier = v))),
        if (canDo(ref, 'inventory:write')) Align(alignment: Alignment.centerLeft, child: TextButton.icon(key: const Key('add-supplier'), onPressed: _addSupplier, icon: const Icon(Icons.add, size: 18), label: const Text('Add supplier'))),
        const SizedBox(height: 10), TextField(controller: _invoice, maxLength: 80, decoration: deco('Supplier invoice number')), const SizedBox(height: 4), TextField(controller: _notes, maxLength: 1000, maxLines: 2, decoration: deco('Notes')),
      ])),
      const SizedBox(height: 16),
      SectionCard(title: 'Products received', child: QtyLinesEditor(lines: _lines, withCost: true, onChanged: () => setState(() {}))),
      const SizedBox(height: 16),
      Align(alignment: Alignment.centerLeft, child: FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(200, 48)), icon: const Icon(Icons.send_outlined), label: Text(_busy ? 'Submitting…' : 'Submit for approval'), onPressed: _ok && !_busy ? () async {
        setState(() => _busy = true);
        try {
          final d = await ref.read(apiProvider).post('/inventory/inwards', {if (_supplier != null) 'supplierId': _supplier, if (_invoice.text.trim().isNotEmpty) 'supplierInvoiceNumber': _invoice.text.trim(), if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), 'items': [for (final l in _lines) l.toJson(withCost: true)]}) as Json;
          if (context.mounted) { notify(context, 'Inward submitted for approval.'); context.go('/inventory/inwards/${d['id']}'); }
        } catch (e) { if (context.mounted) { notify(context, failureText(e), error: true); setState(() => _busy = false); } }
      } : null)),
    ]));
}


/// Owns its controller so it is disposed only after the dialog has closed.
class _AddSupplierDialog extends StatefulWidget { const _AddSupplierDialog(); @override State<_AddSupplierDialog> createState() => _AddSupplierState(); }
class _AddSupplierState extends State<_AddSupplierDialog> {
  final _c = TextEditingController();
  @override void dispose() { _c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final ok = _c.text.trim().length >= 2;
    return AlertDialog(title: const Text('Add supplier'), scrollable: true,
      content: TextField(key: const Key('supplier-name'), controller: _c, autofocus: true, maxLength: 200, textCapitalization: TextCapitalization.words, onChanged: (_) => setState(() {}), decoration: deco('Supplier name')),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: ok ? () => Navigator.pop(context, _c.text.trim()) : null, child: const Text('Save supplier'))]);
  }
}
