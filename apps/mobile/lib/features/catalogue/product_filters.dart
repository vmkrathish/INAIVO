import 'package:flutter/material.dart';
import '../../design/tokens.g.dart';

/// Category and brand filters work on the list already on screen: no request, any role, and the server's alphabetical order is kept.
class ProductFilters {
  final String categoryId, brandId;
  const ProductFilters({this.categoryId = '', this.brandId = ''});
  static const none = ProductFilters();
  bool get active => categoryId.isNotEmpty || brandId.isNotEmpty;
  ProductFilters copy({String? categoryId, String? brandId}) => ProductFilters(categoryId: categoryId ?? this.categoryId, brandId: brandId ?? this.brandId);
}

List<Map<String, dynamic>> filterProducts(List<Map<String, dynamic>> list, ProductFilters f) => [
  for (final p in list) if ((f.categoryId.isEmpty || p['categoryId'] == f.categoryId) && (f.brandId.isEmpty || p['brandId'] == f.brandId)) p,
];

/// Options (id -> name, alphabetical) for one filter: what exists in the list, narrowed by the OTHER filter so a combination never dead-ends, plus the current choice.
List<(String, String)> filterOptions(List<Map<String, dynamic>> list, {required bool category, required ProductFilters f}) {
  final idKey = category ? 'categoryId' : 'brandId', nameKey = category ? 'category' : 'brand', otherKey = category ? 'brandId' : 'categoryId';
  final other = category ? f.brandId : f.categoryId, current = category ? f.categoryId : f.brandId;
  final m = <String, String>{};
  for (final p in list) {
    final id = p[idKey], name = p[nameKey];
    if (id is String && name is String && name.isNotEmpty && (other.isEmpty || p[otherKey] == other)) m[id] = name;
  }
  if (current.isNotEmpty && !m.containsKey(current)) {
    for (final p in list) { if (p[idKey] == current && p[nameKey] is String) { m[current] = p[nameKey] as String; break; } }
  }
  return m.entries.map((e) => (e.key, e.value)).toList()..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
}

/// Two drop-downs (All categories / All brands), a Clear filters action and the chosen filters as removable chips.
class ProductFilterBar extends StatelessWidget {
  final List<Map<String, dynamic>> products; final ProductFilters value; final ValueChanged<ProductFilters> onChanged;
  const ProductFilterBar({super.key, required this.products, required this.value, required this.onChanged});

  Widget _drop(String hint, List<(String, String)> opts, String current, ValueChanged<String> set, Key key) => SizedBox(width: 210, child: DropdownButtonFormField<String>(
    key: key, initialValue: opts.any((o) => o.$1 == current) ? current : '', isDense: true, isExpanded: true, decoration: const InputDecoration(isDense: true),
    items: [DropdownMenuItem(value: '', child: Text(hint)), for (final o in opts) DropdownMenuItem(value: o.$1, child: Text(o.$2, overflow: TextOverflow.ellipsis))],
    onChanged: (v) => set(v ?? '')));

  @override
  Widget build(BuildContext context) {
    final cats = filterOptions(products, category: true, f: value), brands = filterOptions(products, category: false, f: value);
    String nameOf(List<(String, String)> o, String id) => o.firstWhere((x) => x.$1 == id, orElse: () => ('', '')).$2;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _drop('All categories', cats, value.categoryId, (v) => onChanged(value.copy(categoryId: v)), ValueKey('cat-${value.categoryId}')),
        _drop('All brands', brands, value.brandId, (v) => onChanged(value.copy(brandId: v)), ValueKey('brand-${value.brandId}')),
        if (value.active) TextButton.icon(onPressed: () => onChanged(ProductFilters.none), icon: const Icon(Icons.filter_alt_off_outlined, size: 18), label: const Text('Clear filters')),
      ]),
      if (value.active) Padding(padding: const EdgeInsets.only(top: 10), child: Wrap(spacing: 8, runSpacing: 6, children: [
        if (value.categoryId.isNotEmpty) InputChip(label: Text('Category: ${nameOf(cats, value.categoryId)}'), onDeleted: () => onChanged(value.copy(categoryId: '')), backgroundColor: InaivoColors.forestTint),
        if (value.brandId.isNotEmpty) InputChip(label: Text('Brand: ${nameOf(brands, value.brandId)}'), onDeleted: () => onChanged(value.copy(brandId: '')), backgroundColor: InaivoColors.forestTint),
      ])),
    ]);
  }
}

/// Two small Category / Brand buttons under a product search. They narrow the products already on screen.
class QuickFilters extends StatelessWidget {
  final List<Map<String, dynamic>> products; final ProductFilters value; final ValueChanged<ProductFilters> onChanged;
  const QuickFilters({super.key, required this.products, required this.value, required this.onChanged});

  Widget _button(String what, List<(String, String)> opts, String current, ValueChanged<String> set) {
    var label = 'All';
    for (final o in opts) { if (o.$1 == current) label = o.$2; }
    final on = current.isNotEmpty;
    return PopupMenuButton<String>(
      key: ValueKey('quick-${what.toLowerCase()}'), tooltip: 'Filter by ${what.toLowerCase()}', onSelected: set, position: PopupMenuPosition.under,
      itemBuilder: (_) => [const PopupMenuItem(value: '', child: Text('All')), for (final o in opts) PopupMenuItem(value: o.$1, child: Text(o.$2))],
      child: Container(
        constraints: const BoxConstraints(minHeight: 34, maxWidth: 210), padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(color: on ? InaivoColors.forestTint : Colors.white, borderRadius: BorderRadius.circular(99), border: Border.all(color: on ? InaivoColors.forest : InaivoColors.line)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: Text('$what: $label', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w700 : FontWeight.w500, color: on ? InaivoColors.forest : InaivoColors.ink))),
          Icon(Icons.arrow_drop_down, size: 20, color: on ? InaivoColors.forest : InaivoColors.inkMuted),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cats = filterOptions(products, category: true, f: value), brands = filterOptions(products, category: false, f: value);
    if (cats.isEmpty && brands.isEmpty) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(bottom: 10), child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (cats.isNotEmpty) _button('Category', cats, value.categoryId, (v) => onChanged(value.copy(categoryId: v))),
      if (brands.isNotEmpty) _button('Brand', brands, value.brandId, (v) => onChanged(value.copy(brandId: v))),
      if (value.active) TextButton(onPressed: () => onChanged(ProductFilters.none), child: const Text('Clear')),
    ]));
  }
}
