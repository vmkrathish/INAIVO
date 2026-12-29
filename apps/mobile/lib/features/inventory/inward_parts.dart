import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/product_kit.dart' show ToneChip;
import '../common/common.dart';
import '../common/qty.dart';
import '../common/qty_fields.dart';
import '../dashboard/dash_kit.dart' show DashTone;
import 'qty_lines.dart' show QtyLine;

/// The cost of one piece, as the existing rule on the web accepts it: digits with up to four decimals. Empty means "not given" and is sent as 0, as before.
final _costFormat = RegExp(r'^\d+(\.\d{1,4})?$');
bool costIsValid(String text) => text.trim().isEmpty || _costFormat.hasMatch(text.trim());

/// What stops this line being submitted, in words (null = fine). The quantity rules are the shared ones (`checkQty`); only the cost format is added here.
String? inwardLineProblem(QtyLine l) {
  final q = checkQty(l.cases.text, l.loose.text, l.perCase > 0 ? l.perCase : null, null);
  if (q != null) return q;
  if (!costIsValid(l.cost.text)) return 'Enter the cost as a number, for example 12.50.';
  return null;
}

/// Opens the multi-select product picker: a bottom sheet on a phone, a dialog on a wide screen. Returns the chosen products, or null when it is closed without adding.
/// `makerId` limits the list to one manufacturing company (null = every company).
Future<List<Json>?> pickInwardProducts(BuildContext context, {required Set<String> taken, String? makerId, String? makerName}) {
  if (MediaQuery.sizeOf(context).width >= 720) {
    return showDialog<List<Json>>(context: context, builder: (_) => Dialog(insetPadding: const EdgeInsets.all(24), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640), child: InwardProductPicker(taken: taken, wide: true, makerId: makerId, makerName: makerName))));
  }
  return showModalBottomSheet<List<Json>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => InwardProductPicker(taken: taken, wide: false, makerId: makerId, makerName: makerName));
}

class InwardProductPicker extends ConsumerStatefulWidget {
  final Set<String> taken; final bool wide; final String? makerId, makerName;
  const InwardProductPicker({super.key, required this.taken, required this.wide, this.makerId, this.makerName});
  @override ConsumerState<InwardProductPicker> createState() => _PickerState();
}
class _PickerState extends ConsumerState<InwardProductPicker> {
  final _picked = <String, Json>{};   // kept across searches, in the order they were ticked
  late Future<List<Json>> _f = _go(''); String _q = '';
  Future<List<Json>> _go(String q) async {
    final all = await ref.read(apiProvider).list('/products', query: {'status': 'APPROVED', 'search': q, 'limit': 500});
    return widget.makerId == null ? all : [for (final p in all) if ('${p['manufacturerId']}' == widget.makerId) p];
  }
  void _toggle(Json p) => setState(() { final id = '${p['id']}'; if (_picked.remove(id) == null) _picked[id] = p; });

  @override
  Widget build(BuildContext context) {
    final count = _picked.length, mq = MediaQuery.of(context);
    final label = count == 0 ? 'Add selected products' : 'Add $count ${count == 1 ? 'product' : 'products'}';
    final button = FilledButton.icon(key: const Key('picker-add'), style: FilledButton.styleFrom(minimumSize: Size(widget.wide ? 200 : double.infinity, 50)), icon: const Icon(Icons.add), label: Text(label),
      onPressed: count == 0 ? null : () => Navigator.pop(context, _picked.values.toList()));
    return Padding(
      padding: EdgeInsets.only(left: 16, right: 16, top: widget.wide ? 16 : 0, bottom: mq.viewInsets.bottom + 12),
      child: SizedBox(height: widget.wide ? null : mq.size.height * .82, child: Column(mainAxisSize: widget.wide ? MainAxisSize.max : MainAxisSize.max, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('Add products', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
          if (widget.wide) IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
        ]),
        if (widget.makerName != null) Text(widget.makerName!, key: const Key('picker-company'), style: TextStyle(color: DashTone.blue.fg, fontWeight: FontWeight.w700, fontSize: 13)),
        const SizedBox(height: 8),
        SearchField(hint: 'Search products by name or code', onChanged: (t) => setState(() { _q = t; _f = _go(t); })),
        FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
          // "all" means everything in the list on screen (so a search narrows it), leaving out what is already on the inward
          final open = [for (final p in snap.data ?? const <Json>[]) if (!widget.taken.contains('${p['id']}')) p];
          final more = open.any((p) => !_picked.containsKey('${p['id']}'));
          final style = OutlinedButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 12), visualDensity: VisualDensity.compact);
          return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Wrap(spacing: 8, runSpacing: 6, alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(width: double.infinity, child: Text(count == 0 ? 'No products selected' : '$count selected', key: const Key('picker-count'), style: TextStyle(color: count == 0 ? InaivoColors.inkMuted : DashTone.green.fg, fontWeight: FontWeight.w600, fontSize: 13))),
            OutlinedButton.icon(key: const Key('picker-all'), style: style, icon: const Icon(Icons.done_all, size: 16), label: const Text('Select all'),
              onPressed: more ? () => setState(() { for (final p in open) { _picked.putIfAbsent('${p['id']}', () => p); } }) : null),
            OutlinedButton(key: const Key('picker-clear'), style: style, onPressed: count == 0 ? null : () => setState(_picked.clear), child: const Text('Clear all')),
          ]));
        }),
        Expanded(child: FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
          if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _go(_q); }));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          if (snap.data!.isEmpty) return const EmptyState(title: 'No product matches');
          return ListView.separated(itemCount: snap.data!.length, separatorBuilder: (_, __) => const SizedBox(height: 6), itemBuilder: (_, i) {
            final p = snap.data![i], id = '${p['id']}', added = widget.taken.contains(id), on = _picked.containsKey(id), per = n(p['piecesPerCase']);
            return Material(key: ValueKey('pick-$id'), color: on ? DashTone.green.bg : Colors.white, clipBehavior: Clip.antiAlias, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: on ? InaivoColors.forest : InaivoColors.line)),
              child: CheckboxListTile(value: on || added, onChanged: added ? null : (_) => _toggle(p), controlAffinity: ListTileControlAffinity.leading, dense: false, contentPadding: const EdgeInsets.fromLTRB(8, 2, 12, 2),
                title: Text(s(p['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${s(p['productCode'], '')} · ${added ? 'Already added' : per > 0 ? '$per per case' : 'No case size'}', style: TextStyle(color: added ? InaivoColors.inkMuted : DashTone.teal.fg, fontSize: 12.5))));
          });
        })),
        const SizedBox(height: 8),
        // sticky: always visible under the list; full width on a phone, bottom-right on a wide screen
        Align(alignment: widget.wide ? Alignment.bottomRight : Alignment.bottomCenter, child: button),
      ])),
    );
  }
}

/// One product's received quantities. The cases and loose boxes are the shared `QtyFields`, so extra loose pieces become cases exactly as everywhere else.
class InwardProductCard extends StatefulWidget {
  final QtyLine line; final VoidCallback onChanged, onRemove;
  const InwardProductCard({super.key, required this.line, required this.onChanged, required this.onRemove});
  @override State<InwardProductCard> createState() => _CardState();
}
class _CardState extends State<InwardProductCard> {
  bool _over = false;
  @override
  Widget build(BuildContext context) {
    final l = widget.line, per = l.perCase > 0 ? l.perCase : null, problem = inwardLineProblem(l), costBad = !costIsValid(l.cost.text);
    final empty = l.c + l.l == 0 && problem != null && !costBad && !_over, bad = (_over || costBad || (problem != null && !empty));
    final tone = bad ? DashTone.red : empty ? DashTone.amber : DashTone.blue;
    final wide = MediaQuery.sizeOf(context).width >= 640;
    return Container(key: ValueKey('inward-card-${l.productId}'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: tone.bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: tone.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          ToneChip(Icons.inventory_2_outlined, DashTone.blue, size: 36), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            Text('${l.code} · ${per != null ? '$per ${per == 1 ? 'piece' : 'pieces'} per case' : 'no case size'}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          ])),
          IconButton(tooltip: 'Remove ${l.name}', constraints: const BoxConstraints(minWidth: 44, minHeight: 44), icon: const Icon(Icons.delete_outline, color: InaivoColors.brick), onPressed: widget.onRemove),
        ]),
        const SizedBox(height: 10),
        QtyFields(key: ObjectKey(l), cases: l.cases, loose: l.loose, perCase: per, hideSummary: false, casesLabel: 'Cases received', looseLabel: 'Loose pieces received', extraInline: wide,
          onChanged: () { setState(() {}); widget.onChanged(); }, onWarn: (w) => setState(() => _over = w != null),
          extra: [TextField(key: Key('cost-${l.productId}'), controller: l.cost, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            onChanged: (_) { setState(() {}); widget.onChanged(); }, decoration: deco('Cost per piece (₹)', prefix: '₹ ').copyWith(errorText: costBad ? 'Enter a number such as 12.50' : null, helperText: wide ? null : 'Optional. Empty is recorded as 0.'))]),
        if (empty) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Enter cases and/or loose pieces.', key: Key('card-todo'), style: TextStyle(color: Color(0xFF7A4F00), fontWeight: FontWeight.w600, fontSize: 12.5)))
        else if (problem != null && !costBad) Padding(padding: const EdgeInsets.only(top: 6), child: Text(problem, key: const Key('qty-problem'), style: const TextStyle(color: InaivoColors.brick, fontSize: 12.5))),
      ]));
  }
}

/// Products, total cases, total loose pieces and total received pieces (the normalised values the server will receive). No money total.
class InwardSummary extends StatelessWidget {
  final List<QtyLine> lines;
  const InwardSummary(this.lines, {super.key});
  @override
  Widget build(BuildContext context) {
    var cases = 0, loose = 0, total = 0;
    for (final l in lines) { final q = normalizeQty(l.cases.text, l.loose.text, l.perCase > 0 ? l.perCase : null); if (q != null) { cases += q.cases; loose += q.loose; total += q.total; } }
    Widget tile(String k, String v, {bool big = false, Key? key}) => Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: big ? DashTone.green.iconBg : Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: big ? DashTone.green.fg : DashTone.green.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(k, style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)), const SizedBox(height: 2), Text(v, key: key, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: DashTone.green.fg))]));
    return LayoutBuilder(builder: (c, box) {
      final cols = box.maxWidth >= 560 ? 4 : 2, w = (box.maxWidth - (cols - 1) * 10) / cols;
      final tiles = [tile('Products', '${lines.length}', key: const Key('sum-products')), tile('Total cases', whole(cases), key: const Key('sum-cases')), tile('Total loose pieces', whole(loose), key: const Key('sum-loose')), tile('Total received pieces', whole(total), big: true, key: const Key('sum-pieces'))];
      return Wrap(spacing: 10, runSpacing: 10, children: [for (final t in tiles) SizedBox(width: w, child: t)]);
    });
  }
}
