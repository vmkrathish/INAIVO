import '../../data/live_providers.dart';
import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'qty.dart';
export 'qty.dart';

typedef Json = Map<String, dynamic>;

/// Does the signed-in person hold this permission? The server enforces the same rule; this only decides what is offered.
bool canDo(WidgetRef ref, String perm) => ref.watch(authUserProvider)?.can(perm) ?? false;
bool hasAny(WidgetRef ref, Iterable<String> perms) => perms.any((p) => canDo(ref, p));

String s(Object? v, [String empty = '—']) => v == null || '$v'.isEmpty ? empty : '$v';
int n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
List<Json> rows(Object? v) => ((v as List?) ?? const []).cast<Json>();

/// Quantity in the combined notation the invoice prints: "3" = 3 cases, "5.02" = 5 cases + 2 pieces, "0.03" = 3 loose pieces.
String qtyText(int pieces, int? perCase, {bool complementary = false}) => formatQty(pieces, perCase);

/// "1 case", "2 cases": the count with its noun in the right number.
String plural(num n, String one, [String? many]) => '${whole(n)} ${n == 1 ? one : (many ?? '${one}s')}';

/// "3 cases + 6 pcs" for stock screens.
String casesText(int pieces, int? perCase) {
  final per = perCase ?? 0;
  if (per <= 1) return '$pieces pcs';
  final c = pieces ~/ per, l = pieces % per;
  return l == 0 ? '$c cases' : '$c cases + $l pcs';
}

String titleCase(String? v) => v == null || v.isEmpty ? '—' : v[0] + v.substring(1).toLowerCase().replaceAll('_', ' ');

Tone toneFor(String? status) => switch (status) {
  'APPROVED' || 'PAID' || 'CLOSED' || 'REVIEWED' || 'DELIVERED' || 'COMPLETED' || 'IN_STOCK' || 'ACTIVE' || 'CONFIRMED' => Tone.good,
  'PENDING' || 'REQUESTED' || 'SUBMITTED' || 'PARTIALLY_PAID' || 'LOW' || 'AWAITING_REVIEW' || 'AWAITING_ADMIN' || 'PARTIALLY_DELIVERED' || 'SENT_BACK' => Tone.wait,
  'REJECTED' || 'CANCELLED' || 'OUT_OF_STOCK' || 'VOID' => Tone.bad,
  'ISSUED' || 'INVOICED' || 'DRAFT' => Tone.info,
  _ => Tone.neutral,
};
Widget chip(String? status) => StatusChip(titleCase(status), tone: toneFor(status));

/// Single-choice chips ("All", "Draft", ...). [value] null means no filter.
class ChoiceRow extends StatelessWidget {
  final List<(String?, String)> options; final String? value; final ValueChanged<String?> onChanged;
  const ChoiceRow({super.key, required this.options, required this.value, required this.onChanged});
  /// The segmented control the web uses for tabs and filters (kit.dart SegmentedTabs); keeps the old call sites unchanged.
  @override
  Widget build(BuildContext context) => Align(alignment: Alignment.centerLeft, child: SegmentedTabs<String?>(options: options, value: value, onChanged: onChanged));
}

/// A search field that waits for a pause in typing before it reports.
class SearchField extends StatefulWidget {
  final String hint; final ValueChanged<String> onChanged;
  const SearchField({super.key, required this.hint, required this.onChanged});
  @override State<SearchField> createState() => _SearchFieldState();
}
class _SearchFieldState extends State<SearchField> {
  Timer? _t; final _c = TextEditingController();
  @override void dispose() { _t?.cancel(); _c.dispose(); super.dispose(); }
  @override
  // container: true keeps this field its own semantics node. Without it Flutter merged the field with the neighbouring text of its card ("Products" + the empty-state message) into one tall node whose web <input> never reached the real text field, so a screen-reader or semantics-enabled browser could focus it but not type.
  Widget build(BuildContext context) => Semantics(container: true, child: TextField(controller: _c, textInputAction: TextInputAction.search,
    decoration: InputDecoration(hintText: widget.hint, prefixIcon: const Icon(Icons.search), isDense: true,
      suffixIcon: _c.text.isEmpty ? null : IconButton(tooltip: 'Clear search', icon: const Icon(Icons.close), onPressed: () { _c.clear(); widget.onChanged(''); setState(() {}); })),
    onChanged: (v) { setState(() {}); _t?.cancel(); _t = Timer(const Duration(milliseconds: 350), () => widget.onChanged(v.trim())); },
    onSubmitted: (v) { _t?.cancel(); widget.onChanged(v.trim()); }));
}

/// A server list with `{items, total, ...}`. Loads a page at a time, shows loading / empty / error with retry, and refetches when [query] changes.
class PagedList extends ConsumerStatefulWidget {
  final String path; final Json query; final Widget Function(BuildContext, Json) itemBuilder;
  final Widget Function(Json raw)? header; final String emptyTitle; final String? emptyBody; final int pageSize; final String itemsKey;
  /// Optionally merges the loaded rows before they are shown (the loading list keeps one row per vehicle trip).
  final List<Json> Function(List<Json>)? combine;
  /// Optionally replaces the large empty block.
  final Widget? empty;
  const PagedList({super.key, this.combine, this.empty, required this.path, this.query = const {}, required this.itemBuilder, this.header, this.emptyTitle = 'Nothing here yet', this.emptyBody, this.pageSize = 30, this.itemsKey = 'items'});
  @override ConsumerState<PagedList> createState() => PagedListState();
}
class PagedListState extends ConsumerState<PagedList> with PullRefresh {
  final List<Json> _items = []; Json _raw = {}; int _total = 0; Object? _error; bool _loading = true, _more = false; int _gen = 0;
  @override void initState() { super.initState(); _load(reset: true); }
  @override void didUpdateWidget(PagedList oldWidget) { super.didUpdateWidget(oldWidget); final old = oldWidget; if (old.path != widget.path || !mapEquals(old.query, widget.query)) _load(reset: true); }
  Future<void> reload() => _load(reset: true);
  /// Pull-to-refresh: the rows on screen stay until the fresh first page arrives, then they are replaced (the search, filters and query are kept).
  @override
  Future<void> onPullRefresh() async {
    final gen = ++_gen;
    try {
      final raw = await ref.read(apiProvider).map(widget.path, query: {...widget.query, 'limit': widget.pageSize, 'offset': 0});
      if (!mounted || gen != _gen) return;
      setState(() { _raw = raw; _items..clear()..addAll(rows(raw[widget.itemsKey])); _total = n(raw['total']); _loading = false; _more = false; _error = null; });
    } catch (_) { if (mounted && gen == _gen) rethrow; }
  }
  Future<void> _load({required bool reset}) async {
    final gen = ++_gen;
    setState(() { if (reset) { _loading = true; _items.clear(); } else { _more = true; } _error = null; });
    try {
      final raw = await ref.read(apiProvider).map(widget.path, query: {...widget.query, 'limit': widget.pageSize, 'offset': reset ? 0 : _items.length});
      if (!mounted || gen != _gen) return;
      setState(() { _raw = raw; _items.addAll(rows(raw[widget.itemsKey])); _total = n(raw['total']); _loading = false; _more = false; });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() { _error = e; _loading = false; _more = false; });
    }
  }
  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingPanel();
    if (_error != null && _items.isEmpty) return ErrorPanel(_error!, onRetry: () => _load(reset: true));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.header != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: widget.header!(_raw)),
      if (_items.isEmpty) widget.empty ?? EmptyState(title: widget.emptyTitle, body: widget.emptyBody)
      else for (final it in widget.combine?.call(_items) ?? _items) Padding(padding: const EdgeInsets.only(bottom: 10), child: widget.itemBuilder(context, it)),
      if (_error != null) ErrorPanel(_error!, onRetry: () => _load(reset: false)),
      if (_items.length < _total && _error == null) Center(child: OutlinedButton(onPressed: _more ? null : () => _load(reset: false), style: OutlinedButton.styleFrom(minimumSize: const Size(160, 44)),
        child: Text(_more ? 'Loading…' : 'Load more (${_items.length} of $_total)'))),
    ]);
  }
}

/// A tappable summary card used by every list.
class RecordCard extends StatelessWidget {
  final String title; final String? subtitle; final Widget? trailing; final List<Widget> chips; final VoidCallback? onTap; final List<String> lines;
  /// A picture shown before the title (opens full screen when tapped).
  final Widget? leading;
  const RecordCard({super.key, required this.title, this.subtitle, this.trailing, this.chips = const [], this.onTap, this.lines = const [], this.leading});
  @override
  Widget build(BuildContext context) => Card(margin: EdgeInsets.zero, child: InkWell(borderRadius: BorderRadius.circular(12), onTap: onTap, child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (leading != null) Padding(padding: const EdgeInsets.only(right: 12), child: leading!),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: InaivoColors.ink)),
        if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(subtitle!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))),
      ])),
      if (trailing != null) Padding(padding: const EdgeInsets.only(left: 10), child: trailing!),
    ]),
    for (final l in lines) Padding(padding: const EdgeInsets.only(top: 4), child: Text(l, style: const TextStyle(fontSize: 13, color: InaivoColors.inkMuted))),
    if (chips.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 6, runSpacing: 6, children: chips)),
  ]))));
}

/// Asks for a short reason (>= [min] characters) and returns it, or null when cancelled.
Future<String?> reasonDialog(BuildContext context, {required String title, String label = 'Reason', int min = 3, String confirm = 'Confirm', bool danger = false, String? body, bool optional = false, bool markOptional = true}) =>
  showDialog<String>(context: context, builder: (ctx) => _ReasonDialog(title: title, label: label, min: min, confirm: confirm, danger: danger, body: body, optional: optional, markOptional: markOptional));

/// Owns its text controller, so it is disposed only when the dialog has finished closing (never while it is still animating away).
class _ReasonDialog extends StatefulWidget {
  final String title, label, confirm; final int min; final bool danger, optional, markOptional; final String? body;
  const _ReasonDialog({required this.title, required this.label, required this.min, required this.confirm, required this.danger, required this.optional, required this.markOptional, this.body});
  @override State<_ReasonDialog> createState() => _ReasonDialogState();
}
class _ReasonDialogState extends State<_ReasonDialog> {
  final _c = TextEditingController();
  @override void dispose() { _c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final w = widget, v = _c.text.trim(), ok = w.optional ? true : v.length >= w.min;
    return AlertDialog(title: Text(w.title), scrollable: true, content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (w.body != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(w.body!)),
      TextField(controller: _c, autofocus: true, maxLines: 3, maxLength: 500, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: w.optional && w.markOptional ? '${w.label} (optional)' : w.label, helperText: w.optional ? null : 'At least ${w.min} characters')),
    ]), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(100, 44), backgroundColor: w.danger ? InaivoColors.brick : InaivoColors.forest), onPressed: ok ? () => Navigator.pop(context, v) : null, child: Text(w.confirm))]);
  }
}

/// Runs an action, reports the outcome in a snackbar, and calls [done] on success. Returns true on success.
Future<bool> runAction(BuildContext context, Future<dynamic> Function() action, {required String success, VoidCallback? done}) async {
  try { await action(); if (context.mounted) notify(context, success); done?.call(); return true; }
  catch (e) { if (context.mounted) notify(context, failureText(e), error: true); return false; }
}

/// Buttons that wrap on a narrow screen instead of overflowing.
class ActionRow extends StatelessWidget {
  final List<Widget> children;
  const ActionRow(this.children, {super.key});
  @override Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, children: children);
}

Widget actionButton(String label, VoidCallback? onTap, {IconData? icon, bool primary = false, bool danger = false, bool busy = false}) {
  final child = busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(label);
  const size = Size(96, 44);
  if (primary) return FilledButton.icon(style: FilledButton.styleFrom(minimumSize: size), onPressed: busy ? null : onTap, icon: Icon(icon ?? Icons.check, size: 18), label: child);
  return OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: size, foregroundColor: danger ? InaivoColors.brick : null, side: danger ? const BorderSide(color: InaivoColors.brick) : null),
    onPressed: busy ? null : onTap, icon: Icon(icon ?? Icons.circle_outlined, size: 18), label: child);
}

/// A small table that never overflows: on a phone each row becomes a stacked block.
class SimpleTable extends StatelessWidget {
  final List<String> headers; final List<List<String>> data; final Set<int> numeric; final void Function(int row)? onRowTap;
  const SimpleTable({super.key, required this.headers, required this.data, this.numeric = const {}, this.onRowTap});

  /// A first cell written "Name\nCODE" shows the code beneath the name in small muted type, as the web table's lead cell does.
  static Widget _lead(String v, {bool strong = true}) {
    final i = v.indexOf('\n');
    if (i < 0) return Text(v, style: TextStyle(fontWeight: strong ? FontWeight.w600 : FontWeight.w400));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(v.substring(0, i), style: TextStyle(fontWeight: strong ? FontWeight.w600 : FontWeight.w400)), Text(v.substring(i + 1), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12))]);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
    if (data.isEmpty) return const Padding(padding: EdgeInsets.all(8), child: Text('No rows', style: TextStyle(color: InaivoColors.inkMuted)));
    if (c.maxWidth < 560) {
      return Column(children: [for (var ri = 0; ri < data.length; ri++) InkWell(onTap: onRowTap == null ? null : () => onRowTap!(ri), borderRadius: BorderRadius.circular(10), child: Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _lead(data[ri].first),
          for (var i = 1; i < data[ri].length; i++) Padding(padding: const EdgeInsets.only(top: 2), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Flexible(child: Text(headers[i], style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))), const SizedBox(width: 8), Flexible(child: Text(data[ri][i], textAlign: TextAlign.end))])),
        ])))]);
    }
    // The web table: a pale header row in small upper-case type, 16 px cell padding, a hairline between rows.
    TextAlign al(int i) => numeric.contains(i) ? TextAlign.end : TextAlign.start;
    return ClipRRect(borderRadius: BorderRadius.circular(10), child: Table(columnWidths: {0: const FlexColumnWidth(2.4), for (var i = 1; i < headers.length; i++) i: const FlexColumnWidth(1)}, border: const TableBorder(horizontalInside: BorderSide(color: InaivoColors.line), bottom: BorderSide(color: InaivoColors.line)), children: [
      TableRow(decoration: const BoxDecoration(color: Color(0xFFFAF9F5)), children: [for (var i = 0; i < headers.length; i++) Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Text(headers[i].toUpperCase(), textAlign: al(i), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12, letterSpacing: .6, color: Color(0xFF6A776E))))]),
      for (var ri = 0; ri < data.length; ri++) TableRow(children: [for (var i = 0; i < data[ri].length; i++) InkWell(onTap: onRowTap == null ? null : () => onRowTap!(ri), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: i == 0 ? _lead(data[ri][i]) : Align(alignment: numeric.contains(i) ? Alignment.centerRight : Alignment.centerLeft, child: Text(data[ri][i], textAlign: al(i)))))]),
    ]));
  });
}

/// A date picker field returning yyyy-MM-dd.
Future<String?> pickIsoDate(BuildContext context, {String? initial}) async {
  final now = DateTime.now(), d = await showDatePicker(context: context, initialDate: DateTime.tryParse(initial ?? '') ?? now, firstDate: DateTime(now.year - 5), lastDate: DateTime(now.year + 1));
  return d == null ? null : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// A fresh idempotency key: a repeated request with the same key returns the same record instead of creating a second one.
String newKey() { final r = Random.secure(); return List.generate(24, (_) => r.nextInt(16).toRadixString(16)).join(); }

/// Shows [child] only to someone who holds one of [anyOf] (or any role not in [hideFor]); otherwise a plain "not available" page. The server enforces the real rule.
class Gate extends ConsumerWidget {
  final List<String> anyOf, hideFor; final Widget child;
  const Gate({super.key, this.anyOf = const [], this.hideFor = const [], required this.child});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(authUserProvider);
    final ok = u != null && (anyOf.isEmpty || anyOf.any(u.can)) && !hideFor.contains(u.role);
    return ok ? child : const PageScaffold(title: 'Not available', child: EmptyState(title: 'This page is not available for your role', body: 'Ask the administrator if you need access.', icon: Icons.lock_outline));
  }
}

/// "From date" / "To date" pickers. Inline pills (not full-width bars) so a date range stays one compact row on a tablet.
class DateRangeRow extends StatelessWidget {
  final String? from, to; final ValueChanged<String> onFrom, onTo; final VoidCallback onClear;
  const DateRangeRow({super.key, required this.from, required this.to, required this.onFrom, required this.onTo, required this.onClear});
  @override
  Widget build(BuildContext context) {
    final style = OutlinedButton.styleFrom(minimumSize: const Size(0, 44));
    Widget pick(String label, String? v, ValueChanged<String> set) => OutlinedButton.icon(style: style, icon: const Icon(Icons.event, size: 18), label: Text(v == null ? label : '${label.split(' ').first} $v'),
      onPressed: () async { final d = await pickIsoDate(context, initial: v); if (d != null) set(d); });
    return Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      pick('From date', from, onFrom), pick('To date', to, onTo),
      if (from != null || to != null) TextButton(onPressed: onClear, child: const Text('Clear dates')),
    ]);
  }
}

/// Tablet width and above: lists that are cards on a phone become aligned rows under a column header (the web table).
const double kTableMinWidth = 640;   // the width of the list itself (a 768 px tablet gives it about 700)
class TableCol {
  final String label; final int flex; final bool right;
  const TableCol(this.label, {this.flex = 2, this.right = false});
}
/// Column header; empty below [kTableMinWidth] so a phone keeps its cards.
class TableHead extends StatelessWidget {
  final List<TableCol> columns; final double minWidth;   // minWidth: a list with many columns can switch to cards earlier than the default
  const TableHead({super.key, required this.columns, this.minWidth = kTableMinWidth});
  /// The web's rich table header: a light-green band, small uppercase labels in deep green, columns in the same flex as the rows below.
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (c, k) => k.maxWidth < minWidth ? const SizedBox.shrink() : Container(
    margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.fromLTRB(16, 10, 16, 10), decoration: BoxDecoration(color: const Color(0xFFEEF5EF), borderRadius: BorderRadius.circular(10)),
    child: Row(children: [for (final col in columns) Expanded(flex: col.flex, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Text(col.label, textAlign: col.right ? TextAlign.right : TextAlign.left, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF1C3D2B), letterSpacing: .3))))])));
}
/// One record: the phone card ([narrow]) below [kTableMinWidth], one aligned row of [cells] (same order as the [TableHead] columns) above it.
class AdaptiveRow extends StatelessWidget {
  final List<TableCol> columns; final List<Widget> cells; final Widget narrow; final VoidCallback? onTap; final double minWidth;
  const AdaptiveRow({super.key, required this.columns, required this.cells, required this.narrow, this.onTap, this.minWidth = kTableMinWidth});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (c, k) => k.maxWidth < minWidth ? narrow : Card(margin: EdgeInsets.zero, child: InkWell(borderRadius: BorderRadius.circular(14), onTap: onTap,
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14), child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      for (var i = 0; i < cells.length; i++) Expanded(flex: columns[i].flex, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Align(alignment: columns[i].right ? Alignment.centerRight : Alignment.centerLeft, child: cells[i]))),
    ])))));
}
