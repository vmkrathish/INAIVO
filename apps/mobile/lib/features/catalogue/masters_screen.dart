import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import 'catalogue_api.dart';

const _kinds = {
  'categories': ('Categories', 'category', 'Group products so they are easy to find.', Icons.sell_outlined),
  'brands': ('Brands', 'brand', 'The brands you sell. A brand decides the Category and Manufacturer of its products.', Icons.workspace_premium_outlined),
  'manufacturers': ('Manufacturers', 'manufacturer', 'The companies that make the products.', Icons.factory_outlined),
};

/// Categories, brands and manufacturers share one screen: GET/POST /masters/{kind}, PUT /masters/{kind}/{id}.
class MastersScreen extends ConsumerStatefulWidget {
  final String kind;
  const MastersScreen({super.key, required this.kind});
  @override ConsumerState<MastersScreen> createState() => _MastersScreenState();
}

class _MastersScreenState extends ConsumerState<MastersScreen> {
  String _search = '';
  @override void didUpdateWidget(MastersScreen old) { super.didUpdateWidget(old); if (old.kind != widget.kind) _search = ''; }

  Future<void> _edit(Map<String, dynamic>? row) => showDialog<void>(context: context, builder: (_) => _MasterDialog(kind: widget.kind, row: row, parent: ref));

  Future<void> _toggle(Map<String, dynamic> r) async {
    final (_, one, _, _) = _kinds[widget.kind]!;
    final next = r['active'] != true;
    if (!next && !await confirmDialog(context, title: 'Deactivate this $one?', body: '${r['name']} will no longer be offered when adding products. Existing products keep it.', confirm: 'Deactivate', danger: true)) return;
    try {
      await ref.read(apiProvider).put('/masters/${widget.kind}/${r['id']}', {'name': r['name'], 'description': r['description'], 'manufacturerId': r['manufacturerId'], 'categoryId': r['categoryId'], 'active': next});
      refreshCatalogue(ref);
      if (mounted) notify(context, next ? 'Activated.' : 'Deactivated.');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    final (title, one, text, icon) = _kinds[widget.kind]!;
    if (!me.can('product:write')) return PageScaffold(title: title, child: const EmptyState(title: 'Not available', body: 'Only administrators and office staff can manage the catalogue lists.', icon: Icons.lock_outline));
    final canWrite = me.can('master:write'), q = ref.watch(mastersProvider(widget.kind));
    return PageScaffold(
      title: title, subtitle: text,
      actions: [if (canWrite) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => _edit(null), icon: const Icon(Icons.add), label: Text('Add $one'))],
      child: SectionCard(padding: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.all(14), child: SizedBox(width: 320, child: TextField(decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: 'Search $title'.toLowerCase().replaceFirst('s', 'S'), isDense: true), onChanged: (v) => setState(() => _search = v.trim().toLowerCase())))),
        const Divider(height: 1),
        AsyncView<List<Map<String, dynamic>>>(value: q, onRetry: () => ref.invalidate(mastersProvider(widget.kind)), builder: (all) {
          final rows = all.where((r) => _search.isEmpty || '${r['name']} ${r['manufacturer'] ?? ''}'.toLowerCase().contains(_search)).toList();
          if (rows.isEmpty) return EmptyState(title: _search.isNotEmpty ? 'Nothing matches' : 'No $title yet'.toLowerCase().replaceFirst('n', 'N'), body: _search.isNotEmpty ? 'Try a different search.' : (canWrite ? 'Add the first $one.' : null), icon: icon);
          return Column(children: [for (final r in rows) Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), decoration: BoxDecoration(border: r == rows.last ? null : const Border(bottom: BorderSide(color: InaivoColors.line))),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                Text([if (widget.kind == 'brands') (r['category'] != null ? '${r['category']}' : 'Category not set'), if (r['manufacturer'] != null) '${r['manufacturer']}' else if (widget.kind == 'brands') 'Manufacturer not set', if ((r['description'] ?? '') != '') '${r['description']}', '${r['productCount']} ${r['productCount'] == 1 ? 'product' : 'products'}'].join('  ·  '), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
              ])),
              StatusChip(r['active'] == true ? 'Active' : 'Inactive', tone: r['active'] == true ? Tone.good : Tone.neutral),
              if (canWrite) ...[
                IconButton(tooltip: 'Edit', onPressed: () => _edit(r), icon: const Icon(Icons.edit_outlined)),
                IconButton(tooltip: r['active'] == true ? 'Deactivate' : 'Activate', onPressed: () => _toggle(r), icon: Icon(r['active'] == true ? Icons.toggle_on : Icons.toggle_off_outlined, color: r['active'] == true ? InaivoColors.forest : InaivoColors.inkMuted, size: 30)),
              ],
            ]),
          )]);
        }),
      ])),
    );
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
            items: [for (final c in catOpts) DropdownMenuItem(value: c['id'] as String, child: Text(c['name'] as String, overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _cat = v), validator: (v) => v == null ? 'Choose a category' : null),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(key: const ValueKey('brand-manufacturer'), initialValue: opts.any((m) => m['id'] == _maker) ? _maker : null, isExpanded: true, decoration: deco('Manufacturer'),
            items: [for (final m in opts) DropdownMenuItem(value: m['id'] as String, child: Text(m['name'] as String, overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _maker = v), validator: (v) => v == null ? 'Choose a manufacturer' : null),
          const SizedBox(height: 8),
          Text(widget.row != null && (widget.row!['productCount'] ?? 0) > 0
            ? 'Every product of this brand takes this Category and Manufacturer. Saving a change updates the ${widget.row!['productCount']} ${widget.row!['productCount'] == 1 ? 'product' : 'products'} using it (prices, stock and images are untouched).'
            : 'Every product of this brand takes this Category and Manufacturer automatically.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        ],
        if (widget.row != null) SwitchListTile(contentPadding: EdgeInsets.zero, value: _active, onChanged: (v) => setState(() => _active = v), title: const Text('Active')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      ])))),
      actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(100, 44)), onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save'))],
    );
  }
}
