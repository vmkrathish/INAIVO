import '../../data/live_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'qty_lines.dart';
import '../common/qty.dart';

/// Approve / reject for stock inward, vehicle loads and adjustments. Rejecting needs a reason. The server decides who may.
Future<bool> decide(BuildContext context, WidgetRef ref, String path, {required String noun}) async {
  final approve = await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: Text('Decide on this $noun'), content: const Text('Approving applies it to the stock ledger. Rejecting leaves stock unchanged.'),
    actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')), OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: InaivoColors.brick), onPressed: () => Navigator.pop(c, false), child: const Text('Reject')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Approve'))]));
  if (approve == null || !context.mounted) return false;
  final note = await reasonDialog(context, title: approve ? 'Approve $noun' : 'Reject $noun', label: approve ? 'Note' : 'Reason', min: 3, optional: approve, confirm: approve ? 'Approve' : 'Reject', danger: !approve);
  if (note == null || !context.mounted) return false;
  return runAction(context, () => ref.read(apiProvider).post(path, {'approve': approve, if (note.isNotEmpty) 'note': note}), success: approve ? 'Approved.' : 'Rejected.');
}

// ---------------------------------------------------------------- Godown stock
class GodownStockScreen extends ConsumerStatefulWidget {
  const GodownStockScreen({super.key});
  @override ConsumerState<GodownStockScreen> createState() => _GodownState();
}
class _GodownState extends ConsumerState<GodownStockScreen> {
  String? _status, _category; String _search = ''; int _gen = 0; List<Json> _categories = const [];
  @override
  Widget build(BuildContext context) {
    final write = canDo(ref, 'inventory:write');
    return PageScaffold(title: 'Godown stock', subtitle: 'Live balances from the stock ledger',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
              'Reserved: ${piecesText(n(r['reservedPieces']))} · Damaged: ${piecesText(n(r['damagedPieces']))}${n(r['pendingInwardPieces']) > 0 ? ' · Incoming: ${piecesText(n(r['pendingInwardPieces']))}' : ''}',
              'Available: ${describeQty(n(r['availablePieces']), r['piecesPerCase'] == null ? null : n(r['piecesPerCase']))}',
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
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: TextField(enabled: _per != null, controller: _lowCases, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (_) => setState(() {}), decoration: deco('Low-stock threshold (Cases)'))),
        const SizedBox(width: 10),
        Expanded(child: TextField(controller: _lowLoose, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (_) => setState(() {}), decoration: deco('Low-stock threshold (Loose pieces)'))),
      ]),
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
    if (snap.hasError) return PageScaffold(title: 'Stock inward', child: ErrorPanel(snap.error!, onRetry: () => setState(() => _f = _load())));
    if (!snap.hasData) return const PageScaffold(title: 'Stock inward', child: LoadingPanel());
    final d = snap.data!, pending = d['status'] == 'PENDING';
    return PageScaffold(title: s(d['inwardNumber']), subtitle: '${dateText(d['inwardDate'])} · ${s(d['godown'])}', actions: [TextButton.icon(onPressed: () => context.go('/inventory/inwards'), icon: const Icon(Icons.arrow_back), label: const Text('Inwards'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FactList([('Status', chip(d['status'] as String?)), ('Supplier', txt(d['supplier'])), ('Supplier invoice', txt(d['supplierInvoiceNumber'])), ('Submitted by', txt(d['submittedByName'])),
            if (d['approvedByName'] != null) ('Decided by', txt('${d['approvedByName']} · ${dateText(d['approvedAt'], time: true)}')), if (d['decisionNote'] != null) ('Note', txt(d['decisionNote'])), if (d['notes'] != null) ('Remarks', txt(d['notes']))]),
          if (pending && canDo(ref, 'inventory:approve')) Padding(padding: const EdgeInsets.only(top: 12), child: ActionRow([actionButton('Approve or reject', () async { if (await decide(context, ref, '/inventory/inwards/${widget.id}/decision', noun: 'inward')) setState(() => _f = _load()); }, icon: Icons.fact_check_outlined, primary: true)])),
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
  final _lines = <QtyLine>[]; final _invoice = TextEditingController(), _notes = TextEditingController(); String? _supplier; bool _busy = false; late final Future<List<Json>> _suppliers = ref.read(apiProvider).list('/inventory/suppliers');
  @override void dispose() { _invoice.dispose(); _notes.dispose(); for (final l in _lines) { l.dispose(); } super.dispose(); }
  bool get _ok => _lines.isNotEmpty && _lines.every((l) => l.c + l.l > 0);
  @override
  Widget build(BuildContext context) => PageScaffold(refreshable: false, title: 'New stock inward', subtitle: 'Submitted for approval. Stock changes when it is approved.', actions: [TextButton.icon(onPressed: () => context.go('/inventory/inwards'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionCard(title: 'Details', child: Column(children: [
        FutureBuilder<List<Json>>(future: _suppliers, builder: (c, snap) => DropdownButtonFormField<String>(initialValue: _supplier, isExpanded: true, decoration: deco('Supplier', help: snap.hasError ? 'Suppliers could not be loaded' : null),
          items: [for (final x in snap.data ?? const <Json>[]) DropdownMenuItem(value: '${x['id']}', child: Text(s(x['name'])))], onChanged: (v) => setState(() => _supplier = v))),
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
