import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/brand.dart';
import '../../design/tag_colors.dart';
import '../../design/tokens.g.dart';
import '../../widgets/hover.dart';
import '../../widgets/kit.dart';
import 'catalogue_api.dart';

const _kinds = {
  'categories': ('Categories', 'category', 'Group products so they are easy to find and filter.', Icons.sell_outlined),
  'brands': ('Brands', 'brand', 'The brands you sell. A brand decides the Manufacturer of its products and is the default Category suggested for a new product.', Icons.workspace_premium_outlined),
  'manufacturers': ('Manufacturers', 'manufacturer', 'The companies that make the products.', Icons.factory_outlined),
};

/// Categories, brands and manufacturers share one screen: GET/POST /masters/{kind}, PUT /masters/{kind}/{id}.
class MastersScreen extends ConsumerStatefulWidget {
  final String kind;
  const MastersScreen({super.key, required this.kind});
  @override ConsumerState<MastersScreen> createState() => _MastersScreenState();
}

class _MastersScreenState extends ConsumerState<MastersScreen> {
  String _search = '', _state = 'ALL';
  String? _busyId;   // the row whose Activate / Deactivate request is in flight
  @override void didUpdateWidget(MastersScreen old) { super.didUpdateWidget(old); if (old.kind != widget.kind) { _search = ''; _state = 'ALL'; } }

  Future<void> _edit(Map<String, dynamic>? row) => showDialog<void>(context: context, builder: (_) => _MasterDialog(kind: widget.kind, row: row, parent: ref));

  Future<void> _toggle(Map<String, dynamic> r) async {
    if (_busyId != null) return;
    final (_, one, _, _) = _kinds[widget.kind]!;
    final next = r['active'] != true;
    if (!next && !await confirmDialog(context, title: 'Deactivate this $one?', body: 'Are you sure you want to deactivate ${r['name']}? It will no longer be available for new assignments. Existing products and historical records will remain unchanged. You can activate it again at any time.', confirm: 'Deactivate', danger: true)) return;
    setState(() => _busyId = '${r['id']}');
    try {
      await ref.read(apiProvider).put('/masters/${widget.kind}/${r['id']}', {'name': r['name'], 'description': r['description'], 'manufacturerId': r['manufacturerId'], 'categoryId': r['categoryId'], 'active': next});
      refreshCatalogue(ref);
      if (mounted) notify(context, next ? '${r['name']} activated. It can be used for new assignments again.' : '${r['name']} deactivated. It is no longer available for new assignments; existing products and records are unchanged.');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busyId = null); }
  }

  /// An ACTIVE brand whose category or manufacturer is inactive: the server refuses it for new products, so say so here.
  List<String> _blockedBy(Map<String, dynamic> r, List<Map<String, dynamic>>? cats, List<Map<String, dynamic>>? makers) {
    if (widget.kind != 'brands' || r['active'] != true) return const [];
    bool off(List<Map<String, dynamic>>? l, Object? id) => id != null && (l?.any((x) => x['id'] == id && x['active'] != true) ?? false);
    return [if (off(cats, r['categoryId'])) 'Category', if (off(makers, r['manufacturerId'])) 'Manufacturer'];
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    final cats = widget.kind == 'brands' ? ref.watch(mastersProvider('categories')).valueOrNull : null, makers = widget.kind == 'brands' ? ref.watch(mastersProvider('manufacturers')).valueOrNull : null;
    final (title, one, text, icon) = _kinds[widget.kind]!;
    if (!me.can('product:write')) return PageScaffold(title: title, child: const EmptyState(title: 'Not available', body: 'Only administrators and office staff can manage the catalogue lists.', icon: Icons.lock_outline));
    final canWrite = me.can('master:write'), q = ref.watch(mastersProvider(widget.kind));
    return PageScaffold(
      title: title, subtitle: text,
      actions: [if (canWrite) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => _edit(null), icon: const Icon(Icons.add), label: Text('Add $one'))],
      child: SectionCard(padding: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (q.valueOrNull != null) _Summary(rows: q.value!, one: one, title: title),
        Padding(padding: const EdgeInsets.all(14), child: Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(width: 320, child: TextField(decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: 'Search ${title.toLowerCase()}', isDense: true), onChanged: (v) => setState(() => _search = v.trim().toLowerCase()))),
          _StateTabs(value: _state, onChanged: (v) => setState(() => _state = v)),
        ])),
        const Divider(height: 1),
        AsyncView<List<Map<String, dynamic>>>(value: q, onRetry: () => ref.invalidate(mastersProvider(widget.kind)), builder: (all) {
          final rows = all.where((r) => (_search.isEmpty || '${r['name']} ${r['manufacturer'] ?? ''}'.toLowerCase().contains(_search)) && (_state == 'ALL' || (_state == 'ACTIVE') == (r['active'] == true))).toList();
          if (rows.isEmpty) return EmptyState(title: _search.isNotEmpty || _state != 'ALL' ? 'Nothing matches' : 'No ${title.toLowerCase()} yet', body: _search.isNotEmpty || _state != 'ALL' ? 'Try a different search or filter.' : (canWrite ? 'Add the first $one to get started.' : 'Nothing has been added yet.'), icon: icon);
          final maxCount = all.fold<int>(1, (m, r) => math.max(m, (r['productCount'] as num?)?.toInt() ?? 0));
          return Padding(padding: const EdgeInsets.all(14), child: Column(children: [for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: 10),
            child: _MasterRow(kind: widget.kind, icon: icon, r: r, maxCount: maxCount, canWrite: canWrite, canToggle: me.can('master:deactivate'), busy: _busyId == '${r['id']}', blockedBy: _blockedBy(r, cats, makers), onEdit: () => _edit(r), onToggle: () => _toggle(r)))]));
        }),
      ])),
    );
  }
}

/// "N brands · N active · N inactive", as the web summary strip.
class _Summary extends StatelessWidget {
  final List<Map<String, dynamic>> rows; final String one, title;
  const _Summary({required this.rows, required this.one, required this.title});
  @override
  Widget build(BuildContext context) {
    final active = rows.where((r) => r['active'] == true).length;
    Widget part(String n, String label, {Color? color}) => Text.rich(TextSpan(children: [TextSpan(text: n, style: TextStyle(fontWeight: FontWeight.w700, color: color ?? InaivoColors.ink)), TextSpan(text: ' $label', style: TextStyle(color: color ?? InaivoColors.inkMuted))]), style: const TextStyle(fontSize: 13.5));
    return Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 0), child: Wrap(spacing: 18, runSpacing: 4, children: [
      part('${rows.length}', rows.length == 1 ? one : title.toLowerCase()), part('$active', 'active', color: InaivoColors.forest), part('${rows.length - active}', 'inactive')]));
  }
}

/// All / Active / Inactive: the same soft-track segmented control the Products page uses.
class _StateTabs extends StatelessWidget {
  final String value; final ValueChanged<String> onChanged;
  const _StateTabs({required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3), decoration: BoxDecoration(color: InaivoColors.sunk, borderRadius: BorderRadius.circular(11), border: Border.all(color: InaivoColors.line)),
    child: Wrap(spacing: 2, children: [for (final (v, l) in const [('ALL', 'All'), ('ACTIVE', 'Active'), ('INACTIVE', 'Inactive')]) Semantics(selected: value == v, button: true, label: l, child: InkWell(
      borderRadius: BorderRadius.circular(8), onTap: () => onChanged(v),
      child: AnimatedContainer(duration: Motion.fast, constraints: const BoxConstraints(minHeight: 36, minWidth: 64), padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: value == v ? Colors.white : Colors.transparent, borderRadius: BorderRadius.circular(8), boxShadow: value == v ? const [BoxShadow(color: Color(0x14000000), blurRadius: 3, offset: Offset(0, 1))] : null),
        child: Center(widthFactor: 1, child: Text(l, style: TextStyle(fontSize: 13.5, fontWeight: value == v ? FontWeight.w600 : FontWeight.w500, color: value == v ? InaivoColors.ink : InaivoColors.inkMuted)))),
    ))]),
  );
}

/// One category / brand / manufacturer: a coloured icon tile (the brand's or category's own colour, as on the web), the name and status, what it belongs to,
/// and how many products use it with a proportional bar. Inactive rows sit on the quieter surface. Hover lifts the card on a pointer; a phone gets the ripple.
class _MasterRow extends StatelessWidget {
  final String kind; final IconData icon; final Map<String, dynamic> r; final int maxCount; final bool canWrite, canToggle, busy; final List<String> blockedBy; final VoidCallback onEdit, onToggle;
  const _MasterRow({required this.kind, required this.icon, required this.r, required this.maxCount, required this.canWrite, required this.canToggle, required this.onEdit, required this.onToggle, this.busy = false, this.blockedBy = const []});
  @override
  Widget build(BuildContext context) {
    final active = r['active'] == true, n = (r['productCount'] as num?)?.toInt() ?? 0;
    final t = kind == 'brands' ? brandTint('${r['name']}') : kind == 'categories' ? categoryTint('${r['name']}') : const Tint(InaivoColors.forestTint, InaivoColors.forest, InaivoColors.forest);
    Widget meta(IconData i, String k, Widget v) => Row(mainAxisSize: MainAxisSize.min, children: [Icon(i, size: 14, color: InaivoColors.inkMuted), const SizedBox(width: 5), Flexible(child: Text.rich(TextSpan(children: [TextSpan(text: '$k: ', style: const TextStyle(color: InaivoColors.inkMuted)), WidgetSpan(alignment: PlaceholderAlignment.middle, child: v)]), style: const TextStyle(fontSize: 13.5)))]);
    Widget bold(String v) => Text(v, style: const TextStyle(fontWeight: FontWeight.w600, color: InaivoColors.ink, fontSize: 13.5));
    const notSet = StatusChip('Not set', tone: Tone.wait);
    Widget countW(bool wide) {
      final txt = Text.rich(TextSpan(children: [TextSpan(text: '$n', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: InaivoColors.ink)), TextSpan(text: ' ${n == 1 ? 'product' : 'products'}')]), style: const TextStyle(fontSize: 13, color: InaivoColors.inkMuted));
      final bar = ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(minHeight: 6, value: n == 0 ? 0 : math.max(.06, n / maxCount), color: t.accent, backgroundColor: InaivoColors.sunk));
      return wide ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [txt, const SizedBox(height: 5), bar]) : Row(children: [txt, const SizedBox(width: 12), Expanded(child: bar)]);
    }
    Widget wrapBtn(bool wide, Widget b) => wide ? b : Expanded(child: b);
    Widget actionsW(bool wide) => Row(mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max, children: [   // the action line is its own row: on a 360px phone the Edit button is full width, as on the web
          wrapBtn(wide, OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: Size(0, wide ? 38 : 44), padding: wide ? const EdgeInsets.symmetric(horizontal: 12) : null), onPressed: onEdit, icon: const Icon(Icons.edit_outlined, size: 17), label: Text('Edit', semanticsLabel: 'Edit ${r['name']}'))),
          if (canToggle) const SizedBox(width: 8),
          if (canToggle) wrapBtn(wide, OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: Size(0, wide ? 38 : 44), padding: wide ? const EdgeInsets.symmetric(horizontal: 12) : null, foregroundColor: active ? InaivoColors.brick : InaivoColors.forest), onPressed: busy ? null : onToggle,
            icon: busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(active ? Icons.pause_circle_outline : Icons.check_circle_outline, size: 17),
            label: Text(active ? 'Deactivate' : 'Activate', semanticsLabel: '${active ? 'Deactivate' : 'Activate'} ${r['name']}')))]);
    return LayoutBuilder(builder: (context, box) { final wide = box.maxWidth >= 640; return Semantics(container: true, label: '${r['name']}, ${active ? 'active' : 'inactive'}, $n ${n == 1 ? 'product' : 'products'}', child: HoverLift(radius: 14, shadow: kHoverShadowCard, child: Container(
      key: const ValueKey('master-row'), padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: active ? Colors.white : const Color(0xFFFAF9F5), borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
      foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border(left: BorderSide(color: t.accent, width: 4))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 42, height: 42, decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(12)), child: Icon(icon, size: 20, color: t.fg)), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('${r['name']}', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, height: 1.25, color: active ? InaivoColors.ink : const Color(0xFF3A4A40))),
              StatusChip(active ? 'Active' : 'Inactive', tone: active ? Tone.good : Tone.neutral), for (final b in blockedBy) StatusChip('$b inactive', tone: Tone.wait)]),
            if (!active) const Padding(padding: EdgeInsets.only(top: 4), child: Text('Not available for new assignments. Existing products keep it.', style: TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted))),
            if (blockedBy.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('New products cannot use this brand until its ${blockedBy.join(' and ').toLowerCase()} is active again.', style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted))),
            const SizedBox(height: 4),
            if (kind == 'brands') Wrap(spacing: 18, runSpacing: 4, children: [
              meta(Icons.sell_outlined, 'Category', r['category'] != null ? bold('${r['category']}') : notSet),
              meta(Icons.factory_outlined, 'Manufacturer', r['manufacturer'] != null ? bold('${r['manufacturer']}') : notSet)])
            else if (kind == 'categories') Text('${r['description'] ?? ''}'.isEmpty ? 'No description' : '${r['description']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, height: 1.4, color: '${r['description'] ?? ''}'.isEmpty ? InaivoColors.inkMuted : const Color(0xFF3A4A40))),
          ])),
          if (wide) ...[const SizedBox(width: 14), SizedBox(width: 130, child: countW(true)), if (canWrite) ...[const SizedBox(width: 14), actionsW(true)]],
        ]),
        if (!wide) ...[const SizedBox(height: 10), countW(false), if (canWrite) ...[const SizedBox(height: 10), actionsW(false)]],
      ]),
    ))); });
  }
}

class _MasterDialog extends ConsumerStatefulWidget {
  final String kind; final Map<String, dynamic>? row; final WidgetRef parent;
  const _MasterDialog({required this.kind, required this.row, required this.parent});
  @override ConsumerState<_MasterDialog> createState() => _MasterDialogState();
}

class _MasterDialogState extends ConsumerState<_MasterDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: '${widget.row?['name'] ?? ''}'), _desc = TextEditingController(text: '${widget.row?['description'] ?? ''}');
  late String? _maker = widget.row?['manufacturerId'] as String?, _cat = widget.row?['categoryId'] as String?;
  late bool _active = widget.row?['active'] != false;
  bool _busy = false; String? _error;
  @override void dispose() { _name.dispose(); _desc.dispose(); super.dispose(); }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (widget.row != null && widget.row!['active'] == true && !_active && !await confirmDialog(context, title: 'Deactivate this ${_kinds[widget.kind]!.$2}?', body: 'Are you sure you want to deactivate ${widget.row!['name']}? It will no longer be available for new assignments. Existing products and historical records will remain unchanged. You can activate it again at any time.', confirm: 'Deactivate', danger: true)) return;
    setState(() { _busy = true; _error = null; });
    final body = {'name': _name.text.trim(), 'description': _desc.text.trim().isEmpty ? null : _desc.text.trim(), 'manufacturerId': _maker, if (widget.kind == 'brands') 'categoryId': _cat, 'active': _active};
    try {
      final api = ref.read(apiProvider);
      if (widget.row == null) { await api.post('/masters/${widget.kind}', body); } else { await api.put('/masters/${widget.kind}/${widget.row!['id']}', body); }
      refreshCatalogue(widget.parent);
      if (!mounted) return;
      Navigator.pop(context);
      notify(context, widget.row == null ? 'Added.' : 'Saved.');
    } catch (e) { if (mounted) setState(() { _busy = false; _error = failureText(e); }); }
  }

  @override
  Widget build(BuildContext context) {
    final (_, one, _, _) = _kinds[widget.kind]!;
    final makers = widget.kind == 'brands' ? ref.watch(mastersProvider('manufacturers')).valueOrNull ?? const <Map<String, dynamic>>[] : const <Map<String, dynamic>>[];
    final cats = widget.kind == 'brands' ? ref.watch(mastersProvider('categories')).valueOrNull ?? const <Map<String, dynamic>>[] : const <Map<String, dynamic>>[];
    final catOpts = [for (final c in cats) if (c['active'] == true || c['id'] == _cat) c];
    final opts = [for (final m in makers) if (m['active'] == true || m['id'] == _maker) m];
    return AlertDialog(
      title: Text(widget.row == null ? 'Add $one' : 'Edit $one'),
      content: SizedBox(width: 420, child: Form(key: _form, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(controller: _name, autofocus: true, decoration: deco('Name'), validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter a name' : null),
        const SizedBox(height: 14),
        TextFormField(controller: _desc, maxLines: 2, decoration: deco('Description (optional)')),
        if (widget.kind == 'brands') ...[
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(key: const ValueKey('brand-category'), initialValue: catOpts.any((c) => c['id'] == _cat) ? _cat : null, isExpanded: true, decoration: deco('Category'),
            items: [for (final c in catOpts) DropdownMenuItem(value: c['id'] as String, child: Text(c['name'] as String, overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() { _cat = v; }), validator: (v) => v == null ? 'Choose a category' : null),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(key: const ValueKey('brand-manufacturer'), initialValue: opts.any((m) => m['id'] == _maker) ? _maker : null, isExpanded: true, decoration: deco('Manufacturer'),
            items: [for (final m in opts) DropdownMenuItem(value: m['id'] as String, child: Text(m['name'] as String, overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _maker = v), validator: (v) => v == null ? 'Choose a manufacturer' : null),
          const SizedBox(height: 8),
          Text(widget.row != null && (widget.row!['productCount'] ?? 0) > 0
            ? 'Every product of this brand takes this Manufacturer; the Category is only the default suggested for a new product, and a product keeps the category it has. Saving a changed Manufacturer updates the ${widget.row!['productCount']} ${widget.row!['productCount'] == 1 ? 'product' : 'products'} using it (prices, stock and images are untouched).'
            : 'Every product of this brand takes this Manufacturer automatically; the Category is only the default suggested when a new product is added.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        ],
        if (widget.row != null && ref.read(authUserProvider)!.can('master:deactivate')) SwitchListTile(contentPadding: EdgeInsets.zero, value: _active, onChanged: (v) => setState(() => _active = v), title: const Text('Active'), subtitle: const Text('An inactive one cannot be chosen for new products. Existing products keep it.')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      ])))),
      actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(100, 44)), onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save'))],
    );
  }
}
