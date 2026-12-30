import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../design/tokens.g.dart';
import '../reports/report_qty.dart';
import 'qty_lines.dart';

const _amber = Color(0xFF8A5A00), _amberFill = Color(0xFFFDF1CF);

/// The quantity cards of the load / unload page. What is entered can never be more than the stock: a larger number is cut back to it.
class LoadQtyEditor extends StatefulWidget {
  final List<QtyLine> lines; final Map<String, int?> available; final bool unloading; final VoidCallback onChanged;
  /// Loading only: pieces the vehicle already holds (null while unknown or no vehicle chosen).
  final Map<String, int>? onBoard;
  /// Which of the lines this editor shows (all when null).
  final bool Function(QtyLine line)? show;
  const LoadQtyEditor({super.key, this.show, this.onBoard, required this.lines, required this.available, required this.unloading, required this.onChanged});
  @override State<LoadQtyEditor> createState() => _LoadQtyEditorState();
}

class _LoadQtyEditorState extends State<LoadQtyEditor> {
  final _cut = <String, String>{}; // product -> why its number was just reduced

  String get _where => widget.unloading ? 'on the vehicle' : 'in the godown';

  void _set(TextEditingController c, int v) {
    final text = v <= 0 ? '' : '$v';
    c.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  /// Keeps cases x per case + loose within the stock, then tells the page.
  void _limit(QtyLine l) {
    final have = widget.available[l.productId];
    _cut.remove(l.productId);
    if (have != null && l.c * (l.perCase > 0 ? l.perCase : 0) + l.l > have) {
      final per = l.perCase;
      var cases = per > 0 ? l.c : 0;
      if (per > 0 && cases * per > have) cases = have ~/ per;
      final room = have - cases * (per > 0 ? per : 0);
      if (per > 0) _set(l.cases, cases);
      if (l.l > room) _set(l.loose, room);
      _cut[l.productId] = 'Only ${reportQtyText(have, per)} $_where. The number was set to that limit.';
    }
    setState(() {});
    widget.onChanged();
  }

  Widget _pill(String label, String value, Color ink, Color fill) => Expanded(child: Container(
      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6), decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(10)),
      child: Column(children: [
        Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: ink)),
        const SizedBox(height: 2),
        Text(value, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ink)),
      ])));

  Widget _stepper(QtyLine l, TextEditingController c, String label, String key) {
    Widget button(IconData icon, String tip, int step) => IconButton(tooltip: '$tip $label of ${l.name}', visualDensity: VisualDensity.compact, color: InaivoColors.forest, icon: Icon(icon),
        onPressed: () { final now = int.tryParse(c.text.trim()) ?? 0; _set(c, now + step); _limit(l); });
    return Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(left: 4, bottom: 4), child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: InaivoColors.inkMuted))),
      Container(decoration: BoxDecoration(color: const Color(0xFFF6F7F3), borderRadius: BorderRadius.circular(12), border: Border.all(color: InaivoColors.line)),
        child: Row(children: [
          button(Icons.remove_circle_outline, 'Less', -1),
          Expanded(child: TextField(key: ValueKey(key), controller: c, textAlign: TextAlign.center, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800), decoration: const InputDecoration(border: InputBorder.none, isDense: true, hintText: '0'), onChanged: (_) => _limit(l))),
          button(Icons.add_circle_outline, 'More', 1),
        ])),
    ]));
  }

  Widget _card(int index) {
    final l = widget.lines[index], per = l.perCase > 0 ? l.perCase : null, have = widget.available[l.productId], total = l.total ?? 0;
    final rest = have == null ? 0 : have - total;
    final problem = _cut[l.productId] ?? lineProblem(l, available: widget.available, requireQty: false) ?? (total == 0 ? 'Enter a quantity, or remove this product.' : null);
    return Container(key: ValueKey('qty-card-${l.productId}'), margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: problem != null ? InaivoColors.brick : InaivoColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
            Text([if (l.code.isNotEmpty) l.code, per == null ? 'no case size' : '$per per case'].join(' · '), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
          ])),
          IconButton(tooltip: 'Remove ${l.name}', visualDensity: VisualDensity.compact, icon: const Icon(Icons.close, color: InaivoColors.brick),
              onPressed: () { setState(() { widget.lines.removeAt(index).dispose(); _cut.remove(l.productId); }); widget.onChanged(); }),
        ]),
        const SizedBox(height: 8),
        if (have == null) const Text('Checking stock…', key: Key('qty-available'))
        else if (!widget.unloading && widget.onBoard != null) ...[
          IntrinsicHeight(child: Row(key: const Key('qty-available'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _pill('On vehicle', reportQtyText(widget.onBoard![l.productId] ?? 0, per), InaivoColors.ink, const Color(0xFFF0F1EC)), const SizedBox(width: 6),
            _pill('Extra to load', '+ ${reportQtyText(total, per)}', InaivoColors.forest, InaivoColors.forestTint), const SizedBox(width: 6),
            _pill('Total after', reportQtyText((widget.onBoard![l.productId] ?? 0) + total, per), Colors.white, InaivoColors.forest),
          ])),
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('In godown: ${reportQtyText(have, per)} · left after loading: ${reportQtyText(rest < 0 ? 0 : rest, per)}', style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))),
        ]
        else IntrinsicHeight(child: Row(key: const Key('qty-available'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _pill(widget.unloading ? 'On vehicle' : 'In godown', reportQtyText(have, per), InaivoColors.ink, const Color(0xFFF0F1EC)), const SizedBox(width: 6),
          _pill(widget.unloading ? 'Unloading' : 'Loading', reportQtyText(total, per), InaivoColors.forest, InaivoColors.forestTint), const SizedBox(width: 6),
          _pill(widget.unloading ? 'Stays on it' : 'Left in godown', reportQtyText(rest < 0 ? 0 : rest, per), widget.unloading && rest > 0 ? _amber : InaivoColors.inkMuted, widget.unloading && rest > 0 ? _amberFill : const Color(0xFFF0F1EC)),
        ])),
        const SizedBox(height: 10),
        Row(children: [
          if (per != null) ...[_stepper(l, l.cases, 'Cases', 'cases-${l.productId}'), const SizedBox(width: 10)],
          _stepper(l, l.loose, per != null ? 'Loose pieces' : 'Pieces', 'loose-${l.productId}'),
        ]),
        if (problem != null) Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true, child: Text(problem, key: const Key('qty-problem'), style: const TextStyle(color: InaivoColors.brick, fontSize: 12.5, fontWeight: FontWeight.w600)))),
      ]));
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = 0; i < widget.lines.length; i++) if (widget.show?.call(widget.lines[i]) ?? true) _card(i)]);
}
