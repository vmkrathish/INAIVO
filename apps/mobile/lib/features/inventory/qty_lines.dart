import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../common/qty_fields.dart';

/// One product with a quantity counted the way people count it: whole cases plus loose pieces (and, for stock inward, a unit cost).
class QtyLine {
  final String productId, name, code; final int perCase; final TextEditingController cases = TextEditingController(), loose = TextEditingController(), cost = TextEditingController();
  QtyLine({required this.productId, required this.name, required this.code, required this.perCase});
  int get c => int.tryParse(cases.text.trim()) ?? 0;
  int get l => int.tryParse(loose.text.trim()) ?? 0;
  /// Total pieces as the server will count them (cases x pieces per case + loose), null when the entry is invalid.
  int? get total => totalFor(cases.text, loose.text, perCase);
  Normalized? get normalized => normalizeQty(cases.text, loose.text, perCase);
  void dispose() { cases.dispose(); loose.dispose(); cost.dispose(); }
  Json toJson({bool withCost = false}) => {'productId': productId, 'cases': normalized?.cases ?? c, 'loose': normalized?.loose ?? l, if (withCost) 'unitCost': double.tryParse(cost.text.trim()) ?? 0};
}

/// The first problem with a line against what is available (null = fine). `available` null = not checked against stock; a line whose stock is still loading is invalid.
String? lineProblem(QtyLine l, {Map<String, int?>? available, bool requireQty = true}) {
  final stock = available == null ? null : available[l.productId];
  if (available != null && !available.containsKey(l.productId)) return requireQty ? 'Checking stock…' : null;
  return checkQty(l.cases.text, l.loose.text, l.perCase, stock, requireQty: requireQty);
}

bool linesInvalid(List<QtyLine> lines, {Map<String, int?>? available}) => lines.isEmpty || lines.any((l) => lineProblem(l, available: available) != null);

/// Searches approved products by name or code and returns the chosen one (null when closed).
Future<Json?> pickProduct(BuildContext context) => showModalBottomSheet<Json>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => const _ProductSheet());

class _ProductSheet extends ConsumerStatefulWidget {
  const _ProductSheet();
  @override ConsumerState<_ProductSheet> createState() => _ProductSheetState();
}
class _ProductSheetState extends ConsumerState<_ProductSheet> {
  late Future<List<Json>> _f = _go(''); String _q = '';
  Future<List<Json>> _go(String q) => ref.read(apiProvider).list('/products', query: {'status': 'APPROVED', 'search': q});
  @override
  Widget build(BuildContext context) => Padding(padding: EdgeInsets.only(left: 16, right: 16, bottom: MediaQuery.viewInsetsOf(context).bottom + 16), child: SizedBox(height: MediaQuery.sizeOf(context).height * .7, child: Column(children: [
    SearchField(hint: 'Search products by name or code', onChanged: (t) => setState(() { _q = t; _f = _go(t); })),
    const SizedBox(height: 8),
    Expanded(child: FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
      if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _go(_q); }));
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      if (snap.data!.isEmpty) return const EmptyState(title: 'No product matches');
      return ListView(children: [for (final p in snap.data!) ListTile(title: Text(s(p['name'])), subtitle: Text('${s(p['productCode'])} · ${p['piecesPerCase'] ?? 1} per case'), onTap: () => Navigator.pop(context, p))]);
    })),
  ])));
}

/// The product + quantity rows used by stock inward and vehicle loading.
class QtyLinesEditor extends StatefulWidget {
  final List<QtyLine> lines; final bool withCost; final VoidCallback onChanged; final Map<String, int?>? available; final String availableLabel, where;
  const QtyLinesEditor({super.key, required this.lines, required this.onChanged, this.withCost = false, this.available, this.availableLabel = 'Available', this.where = 'in the godown', this.showAdd = true});
  /// Off where products are picked somewhere else (the vehicle screen).
  final bool showAdd;
  @override State<QtyLinesEditor> createState() => _QtyLinesEditorState();
}
class _QtyLinesEditorState extends State<QtyLinesEditor> {
  final Set<QtyLine> _over = {};   // lines whose quantity was just cut back to the stock limit: their card turns red
  /// Available / requested / counts-as text and the immediate validation message under a line.
  List<Widget> _feedback(QtyLine l) {
    final avail = widget.available, have = avail?[l.productId], n = l.normalized, problem = lineProblem(l, available: avail, requireQty: false);
    final per = l.perCase < 1 ? null : l.perCase;
    return [
      if (avail != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(!avail.containsKey(l.productId) ? 'Checking stock…' : '${widget.availableLabel}: ${describeQty(have == null || have < 0 ? 0 : have, per)}${n != null && n.total > 0 ? ' · Requested: ${describeQty(n.total, per)}' : ''}', key: const Key('qty-available'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
      if (problem != null) Padding(padding: const EdgeInsets.only(top: 4), child: Semantics(liveRegion: true, child: Text(problem, key: const Key('qty-problem'), style: const TextStyle(color: InaivoColors.brick, fontSize: 12.5)))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < widget.lines.length; i++) Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: _over.contains(widget.lines[i]) ? InaivoColors.brickTint : null, border: Border.all(color: _over.contains(widget.lines[i]) ? InaivoColors.brick : InaivoColors.line), borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text(widget.lines[i].name, style: const TextStyle(fontWeight: FontWeight.w700))), IconButton(tooltip: 'Remove ${widget.lines[i].name}', icon: const Icon(Icons.delete_outline, color: InaivoColors.brick), onPressed: () { setState(() => widget.lines.removeAt(i).dispose()); widget.onChanged(); })]),
          Text('${widget.lines[i].code} · ${widget.lines[i].perCase > 0 ? '${widget.lines[i].perCase} per case' : 'no case size'}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          const SizedBox(height: 8),
          QtyFields(key: ObjectKey(widget.lines[i]), cases: widget.lines[i].cases, loose: widget.lines[i].loose, perCase: widget.lines[i].perCase > 0 ? widget.lines[i].perCase : null, where: widget.where, hideSummary: true,
            available: (widget.available != null && widget.available!.containsKey(widget.lines[i].productId)) ? ((widget.available![widget.lines[i].productId] ?? 0) < 0 ? 0 : (widget.available![widget.lines[i].productId] ?? 0)) : null,
            onChanged: widget.onChanged, onWarn: (w) => setState(() { if (w == null) { _over.remove(widget.lines[i]); } else { _over.add(widget.lines[i]); } }),
            extra: [if (widget.withCost) TextField(controller: widget.lines[i].cost, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))], onChanged: (_) => widget.onChanged(), decoration: deco('Unit cost', prefix: '₹ '))]),
          ..._feedback(widget.lines[i]),
        ])),
      if (widget.showAdd) Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(160, 44)), icon: const Icon(Icons.add), label: const Text('Add product'), onPressed: () async {
        final p = await pickProduct(context); if (p == null) return;
        if (widget.lines.any((l) => l.productId == '${p['id']}')) { if (context.mounted) notify(context, 'Each product can appear only once.', error: true); return; }
        setState(() => widget.lines.add(QtyLine(productId: '${p['id']}', name: s(p['name']), code: s(p['productCode'], ''), perCase: n(p['piecesPerCase']))));
        widget.onChanged();
      })),
    ]);
  }
}
