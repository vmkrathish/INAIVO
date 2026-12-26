import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'qty.dart';

/// THE Cases + Loose pieces input, used by every screen that takes a quantity (mirror of the web QtyFields). Typing in either box rewrites BOTH boxes: 13 loose at 12 per
/// case becomes 1 case + 1 piece in the boxes themselves, and a quantity above [available] is cut back to the most that is available, with a red warning that stays until the
/// next edit. The arithmetic is features/common/qty.dart `reconcileQty` (integers only; the server re-checks everything).
class QtyFields extends StatefulWidget {
  final TextEditingController cases, loose;
  final int? perCase;
  /// Most pieces that may be entered; null = no stock limit (stock coming in). Re-applied when it changes (stock that loads late).
  final int? available;
  /// Completes "available ...": "in the godown", "on this vehicle", "to order".
  final String where;
  final String casesLabel, looseLabel;
  final bool casesDisabled, looseDisabled, disabled, hideSummary;
  /// Called after every edit and whenever the boxes were rewritten.
  final VoidCallback onChanged;
  /// The warning text (null = none): lets the surrounding card turn red.
  final ValueChanged<String?>? onWarn;
  /// Extra fields shown under the two boxes (rate, unit cost…).
  final List<Widget> extra;
  /// Order quantities: a minus sign, decimal point or letter refuses the whole edit and says so, instead of being dropped from what was typed.
  final bool strict;
  /// False for quantities already agreed on an order: they are rewritten only after the person edits them, never just because the screen opened.
  final bool autoApply;
  /// Wide layouts: show the [extra] fields on the same row as the two boxes (a three-column grid) instead of under them.
  final bool extraInline;
  const QtyFields({super.key, required this.cases, required this.loose, required this.perCase, required this.onChanged, this.available, this.where = 'in the godown', this.casesLabel = 'Cases', this.looseLabel = 'Loose pieces',
    this.casesDisabled = false, this.looseDisabled = false, this.disabled = false, this.hideSummary = false, this.onWarn, this.extra = const [], this.extraInline = false, this.strict = false, this.autoApply = true});
  @override State<QtyFields> createState() => _QtyFieldsState();
}

class _QtyFieldsState extends State<QtyFields> {
  String? _warn, _bad; bool _busy = false;
  int? get _per => (widget.perCase != null && widget.perCase! >= 1) ? widget.perCase : null;

  @override void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && widget.autoApply) _apply(user: false); }); }
  @override void didUpdateWidget(QtyFields old) {
    super.didUpdateWidget(old);
    if (old.available != widget.available || old.perCase != widget.perCase || old.where != widget.where) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && widget.autoApply) _apply(user: false); });
  }

  bool _write(TextEditingController c, String text) {
    if (c.text == text) return false;
    c.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    return true;
  }

  void _apply({required bool user}) {
    if (_busy) return;   // a rewrite of the boxes never triggers another rewrite
    _busy = true;
    if (user) _bad = null;
    final r = reconcileQty(widget.cases.text, widget.loose.text, _per, available: widget.available, where: widget.where);
    final changed = _write(widget.cases, r.cases) | _write(widget.loose, r.loose);
    _busy = false;
    if (r.message != _warn) { setState(() => _warn = r.message); widget.onWarn?.call(r.message); } else if (changed || user) { setState(() {}); }
    if (changed || user) widget.onChanged();
  }

  List<TextInputFormatter> get _formatters => widget.strict
      ? [TextInputFormatter.withFunction((before, after) {
          if (RegExp(r'^\d{0,9}$').hasMatch(after.text)) return after;
          setState(() => _bad = 'Whole numbers only: no decimals, minus signs or letters. The quantity was not changed.');
          return before;
        })]
      : [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(9)];

  InputDecoration _deco(String label) {
    final d = deco(label);
    if (_warn == null) return d;
    const red = OutlineInputBorder(borderSide: BorderSide(color: InaivoColors.brick, width: 1.6));
    return d.copyWith(enabledBorder: red, focusedBorder: red, filled: true, fillColor: InaivoColors.brickTint);
  }

  @override
  Widget build(BuildContext context) {
    final per = _per, r = reconcileQty(widget.cases.text, widget.loose.text, per, available: widget.available, where: widget.where), total = r.total;
    final avail = widget.available;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: TextField(key: const Key('qty-cases'), controller: widget.cases, enabled: !widget.disabled && !widget.casesDisabled && per != null, keyboardType: TextInputType.number, textInputAction: TextInputAction.next,
          inputFormatters: _formatters, onChanged: (_) => _apply(user: true), decoration: _deco(widget.casesLabel))),
        const SizedBox(width: 10),
        Expanded(child: TextField(key: const Key('qty-loose'), controller: widget.loose, enabled: !widget.disabled && !widget.looseDisabled, keyboardType: TextInputType.number, textInputAction: TextInputAction.done,
          inputFormatters: _formatters, onChanged: (_) => _apply(user: true), decoration: _deco(widget.looseLabel))),
        if (widget.extraInline) for (final e in widget.extra) ...[const SizedBox(width: 10), Expanded(child: e)],
      ]),
      if (widget.extra.isNotEmpty && !widget.extraInline) ...[const SizedBox(height: 10), ...widget.extra],
      if (!widget.hideSummary) Padding(padding: const EdgeInsets.only(top: 6), child: Text(
        '${per != null ? '$per ${per == 1 ? 'piece' : 'pieces'} / case' : 'No case size: loose pieces only'}${total > 0 ? ' · Total ${piecesText(total)}${per != null && per > 1 ? ' = ${describeQty(total, per).replaceAll(RegExp(r' \(.*\)$'), '')}' : ''}' : ''}${avail != null && _warn == null ? ' · up to ${describeQty(avail < 0 ? 0 : avail, per)} available' : ''}',
        key: const Key('qty-summary'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
      if (_bad != null) Padding(padding: const EdgeInsets.only(top: 6), child: Semantics(liveRegion: true, child: Text(_bad!, key: const Key('qty-invalid'), style: const TextStyle(color: InaivoColors.brick, fontSize: 12.5, fontWeight: FontWeight.w600)))),
      if (_warn != null) Padding(padding: const EdgeInsets.only(top: 6), child: Semantics(liveRegion: true, child: Text(_warn!, key: const Key('qty-warning'), style: const TextStyle(color: InaivoColors.brick, fontSize: 12.5, fontWeight: FontWeight.w600)))),
    ]);
  }
}
