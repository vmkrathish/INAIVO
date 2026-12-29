import '../../design/tag_colors.dart';
import '../../widgets/tags.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../catalogue/catalogue_api.dart';
import '../common/common.dart';
import '../common/location_name.dart';
import '../common/qty.dart';

/// Godown Stock presentation: product card, quantity tiles, status badge, summary and filters.
/// Presentation only. Every number comes from the server row and is formatted with the shared helpers in common/qty.dart; nothing is recalculated here.

/// One colour family per kind of stock, used for the tile, the legend and the web app: Physical blue, Reserved amber, Available green.
class StockTone {
  final Color fg, tint, edge; final IconData icon;
  const StockTone(this.fg, this.tint, this.edge, this.icon);
}
const kPhysicalTone = StockTone(Color(0xFF1D4E84), Color(0xFFE8F0FA), Color(0xFFC3D6EC), Icons.warehouse_outlined);
const kReservedTone = StockTone(Color(0xFF8A5300), Color(0xFFFCF0D6), Color(0xFFEBD29A), Icons.lock_outline);
const kAvailableTone = StockTone(Color(0xFF146236), Color(0xFFE5F3E8), Color(0xFFB9DDC2), Icons.check_circle_outline);

/// productId -> picture file id, from the product list the app already loads for the catalogue. The stock rows themselves carry no picture,
/// so this joins them; a card whose product has no picture (or a list that failed to load) shows the neutral placeholder.
final productImageIdsProvider = Provider.autoDispose<Map<String, String>>((ref) {
  final list = ref.watch(productsProvider(('ALL', '', ''))).valueOrNull ?? const <Map<String, dynamic>>[];
  return {for (final p in list) if (p['imageFileId'] != null && '${p['imageFileId']}'.isNotEmpty) '${p['id']}': '${p['imageFileId']}'};
});

/// How a quantity reads in a tile: the big line (cases, or pieces when there is no case size), an optional "+ loose pieces" line and the total in pieces.
/// Same arithmetic as [describeQty] (splitPieces); only the layout differs. 3,610 at 12 per case -> "300 cases", "+ 10 pieces", "3,610 pieces".
({String primary, String? loose, String? total}) qtyView(int total, int? perCase) {
  if (total == 0 || perCase == null || perCase < 1) return (primary: piecesText(total), loose: null, total: null);
  final sp = splitPieces(total, perCase);
  if (sp.cases == 0) return (primary: piecesText(sp.loose), loose: null, total: null);
  return (primary: caseCountText(sp.cases), loose: sp.loose > 0 ? '+ ${piecesText(sp.loose)}' : null, total: piecesText(total));
}

/// "1 case (12 pieces)", "2 cases + 4 pieces (28 pieces)": the alert threshold, in the same words as everywhere else.
String thresholdText(int pieces, int? perCase) => describeQty(pieces, perCase);

class StockStatusPill extends StatelessWidget {
  final String? status;
  const StockStatusPill(this.status, {super.key});
  @override
  Widget build(BuildContext context) {
    final (label, fg, bg, edge) = switch (status) {
      'IN_STOCK' => ('In stock', InaivoColors.forest, const Color(0xFFE5F3E8), const Color(0xFFB9DDC2)),
      'LOW' => ('Low stock', InaivoColors.amber, InaivoColors.amberTint, const Color(0xFFEBD29A)),
      'OUT_OF_STOCK' => ('Out of stock', InaivoColors.brick, InaivoColors.brickTint, const Color(0xFFE9B9AE)),
      _ => (titleCase(status), InaivoColors.inkMuted, InaivoColors.sunk, InaivoColors.line),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99), border: Border.all(color: edge)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: fg, shape: BoxShape.circle)), const SizedBox(width: 5),
        Text(label, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w700, height: 1.1)),
      ]),
    );
  }
}

class _Tag extends StatelessWidget {
  final IconData icon; final String text; final Color fg, bg;
  const _Tag(this.icon, this.text, this.fg, this.bg);
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 13, color: fg), const SizedBox(width: 4),
      Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600))),
    ]),
  );
}

/// A picture of the product, whole (contain, never cropped), on a light plate. A neutral icon when there is no picture or it cannot load.
class StockProductImage extends ConsumerWidget {
  final String productId, name; final double size; final String? imageFileId;
  const StockProductImage({super.key, required this.productId, required this.name, this.size = 84, this.imageFileId});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final own = imageFileId != null && imageFileId!.isNotEmpty ? imageFileId : null;                       // the stock row's own picture reference (same file the catalogue uses)
    final fileId = own ?? ref.watch(productImageIdsProvider.select((m) => m[productId]));                  // older servers: join the product list
    const pad = 4.0;
    return Container(
      width: size, height: size, padding: const EdgeInsets.all(pad),
      decoration: BoxDecoration(color: fileId == null ? InaivoColors.sunk : Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: InaivoColors.line)),
      child: StoredImage(fileId: fileId, name: name, size: size - 2 * pad - 2, fit: BoxFit.contain, neutralPlaceholder: true),
    );
  }
}

class _QtyTile extends StatelessWidget {
  final StockTone tone; final String label; final String primary; final String? loose, total; final Key? tileKey; final bool compact;
  const _QtyTile({required this.tone, required this.label, required this.primary, this.loose, this.total, this.tileKey, this.compact = false});
  Widget _fit(String t, TextStyle st) => Align(alignment: Alignment.centerLeft, child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(t, style: st, maxLines: 1)));
  /// Narrow phones: one full-width row per kind (label on the left, the quantity on the right), so nothing is ever squeezed or clipped.
  Widget _row() => Container(
    key: tileKey, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(color: tone.tint, borderRadius: BorderRadius.circular(10), border: Border.all(color: tone.edge)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Icon(tone.icon, size: 16, color: tone.fg), const SizedBox(width: 6),
      Expanded(flex: 5, child: Text(label, style: TextStyle(color: tone.fg, fontSize: 13, fontWeight: FontWeight.w700))),
      const SizedBox(width: 8),
      Expanded(flex: 6, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Wrap(alignment: WrapAlignment.end, spacing: 6, children: [
          Text(primary, style: TextStyle(color: tone.fg, fontSize: 17, fontWeight: FontWeight.w800, height: 1.15)),
          if (loose != null) Text(loose!, style: TextStyle(color: tone.fg, fontSize: 14, fontWeight: FontWeight.w700, height: 1.25)),
        ]),
        if (total != null) Text(total!, style: TextStyle(color: tone.fg.withValues(alpha: .75), fontSize: 12, height: 1.2)),
      ])),
    ]),
  );
  @override
  Widget build(BuildContext context) => Semantics(
    container: true, label: '$label: $primary${loose != null ? ' $loose' : ''}${total != null ? ', $total' : ''}',
    child: ExcludeSemantics(child: compact ? _row() : Container(
      key: tileKey, padding: const EdgeInsets.fromLTRB(9, 8, 8, 8),
      decoration: BoxDecoration(color: tone.tint, borderRadius: BorderRadius.circular(10), border: Border.all(color: tone.edge)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(tone.icon, size: 14, color: tone.fg), const SizedBox(width: 4), Expanded(child: _fit(label, TextStyle(color: tone.fg, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: .1)))]),
        const SizedBox(height: 6),
        _fit(primary, TextStyle(color: tone.fg, fontSize: 17, fontWeight: FontWeight.w800, height: 1.15)),
        if (loose != null) _fit(loose!, TextStyle(color: tone.fg, fontSize: 13, fontWeight: FontWeight.w700, height: 1.25)),
        if (total != null) Padding(padding: const EdgeInsets.only(top: 2), child: _fit(total!, TextStyle(color: tone.fg.withValues(alpha: .75), fontSize: 11.5, height: 1.2))),
      ]),
    )),
  );
}

/// One godown stock row as a card. [r] is the row exactly as the server sent it.
class StockProductCard extends StatelessWidget {
  final Json r; final VoidCallback? onTap;
  const StockProductCard({super.key, required this.r, this.onTap});
  @override
  Widget build(BuildContext context) {
    final per = r['piecesPerCase'] == null || n(r['piecesPerCase']) < 1 ? null : n(r['piecesPerCase']);
    final phys = qtyView(n(r['totalPieces']), per), avail = qtyView(n(r['availablePieces']), per), res = qtyView(n(r['reservedPieces']), null);
    final brand = r['brand'] == null || '${r['brand']}'.isEmpty ? null : '${r['brand']}', category = r['category'] == null || '${r['category']}'.isEmpty ? null : '${r['category']}';
    final damaged = n(r['damagedPieces']), incoming = n(r['pendingInwardPieces']);
    final name = s(r['productName']);
    return RepaintBoundary(child: Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: InkWell(onTap: onTap, child: Container(key: const ValueKey('stock-card-stripe'), foregroundDecoration: BoxDecoration(border: Border(left: BorderSide(color: brandTint(brand).accent, width: 4))), child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        StockProductImage(productId: '${r['productId']}', name: name, imageFileId: r['imageFileId'] == null ? null : '${r['imageFileId']}'),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5, height: 1.25, color: InaivoColors.ink))),
            const SizedBox(width: 8), StockStatusPill(r['status'] as String?),
          ]),
          const SizedBox(height: 2),
          Text(s(r['productCode']), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5, letterSpacing: .3)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (brand != null) BrandTag(brand),
            if (category != null) CategoryTag(category),
            _Tag(Icons.inventory_2_outlined, per == null ? 'Sold in pieces' : '$per pieces per case', InaivoColors.inkMuted, InaivoColors.sunk),
          ]),
        ])),
      ]),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (context, c) {
        final compact = c.maxWidth < 400;                                                                    // three side-by-side tiles need about 400 logical pixels; below that they stack
        final physical = _QtyTile(tileKey: const Key('tile-physical'), tone: kPhysicalTone, label: 'Physical Stock', primary: phys.primary, loose: phys.loose, total: phys.total, compact: compact);
        final reserved = _QtyTile(tileKey: const Key('tile-reserved'), tone: kReservedTone, label: 'Reserved Stock', primary: res.primary, compact: compact);
        final available = _QtyTile(tileKey: const Key('tile-available'), tone: kAvailableTone, label: 'Available Stock', primary: avail.primary, loose: avail.loose, total: avail.total, compact: compact);
        return compact
          ? Column(children: [physical, const SizedBox(height: 6), reserved, const SizedBox(height: 6), available])
          : IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: physical), const SizedBox(width: 8), Expanded(child: reserved), const SizedBox(width: 8), Expanded(child: available)]));
      }),
      if (damaged > 0 || incoming > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 12, runSpacing: 4, children: [
        if (damaged > 0) _Note(Icons.report_gmailerrorred_outlined, 'Damaged (kept apart, not sellable): ${describeQty(damaged, per)}', InaivoColors.brick),
        if (incoming > 0) _Note(Icons.move_to_inbox_outlined, 'Incoming: ${describeQty(incoming, per)}', InaivoColors.slate),
      ])),
      const SizedBox(height: 8),
      Container(padding: const EdgeInsets.only(top: 8), decoration: const BoxDecoration(border: Border(top: BorderSide(color: InaivoColors.line))), child: Wrap(spacing: 14, runSpacing: 3, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _Note(Icons.notifications_none, 'Alert threshold: ${thresholdText(n(r['lowStockAt']), per)} · ${r['lowStockCustom'] == true ? 'Custom' : 'Default'}', InaivoColors.inkMuted),
        if (locationLabel(r['location']).isNotEmpty) _Note(Icons.place_outlined, locationLabel(r['location']), InaivoColors.inkMuted),
      ])),
    ]))))));
  }
}

class _Note extends StatelessWidget {
  final IconData icon; final String text; final Color color;
  const _Note(this.icon, this.text, this.color);
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
    Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 14, color: color)), const SizedBox(width: 4),
    Flexible(child: Text(text, style: TextStyle(fontSize: 12.5, color: color, height: 1.3))),
  ]);
}

/// Products / pieces / low / out of stock. Two per row on a phone, four across on a wide screen.
class StockSummaryTiles extends StatelessWidget {
  final Json summary;
  const StockSummaryTiles(this.summary, {super.key});
  @override
  Widget build(BuildContext context) {
    final low = n(summary['low']), out = n(summary['outOfStock']);
    final items = <(IconData, String, String, Color, Color)>[
      (Icons.inventory_2_outlined, '${n(summary['products'])}', 'Total products', InaivoColors.forest, const Color(0xFFE5F3E8)),
      (Icons.warehouse_outlined, whole(summary['totalPieces']), 'Total pieces', kPhysicalTone.fg, kPhysicalTone.tint),
      (Icons.trending_down, '$low', 'Low stock', low > 0 ? InaivoColors.amber : InaivoColors.inkMuted, low > 0 ? InaivoColors.amberTint : InaivoColors.sunk),
      (Icons.remove_shopping_cart_outlined, '$out', 'Out of stock', out > 0 ? InaivoColors.brick : InaivoColors.inkMuted, out > 0 ? InaivoColors.brickTint : InaivoColors.sunk),
    ];
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 560 ? 4 : 2, w = (c.maxWidth - 8 * (cols - 1)) / cols;
      return Wrap(spacing: 8, runSpacing: 8, children: [for (final (icon, value, label, fg, bg) in items) SizedBox(width: w, child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9), decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Icon(icon, size: 20, color: fg), const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: fg, height: 1.1))),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: fg, fontWeight: FontWeight.w600)),
          ])),
        ]),
      ))]);
    });
  }
}

/// A single-choice filter chip row where the chosen chip is filled and ticked, so the active filter is obvious at a glance.
/// [scroll] keeps a long list (categories) on one swipeable line; short lists wrap.
class StockFilterChips extends StatelessWidget {
  final List<(String?, String)> options; final String? value; final ValueChanged<String?> onChanged; final bool scroll; final Color Function(String?)? accent;
  const StockFilterChips({super.key, required this.options, required this.value, required this.onChanged, this.scroll = false, this.accent});
  Widget _chip((String?, String) o) {
    final sel = value == o.$1, color = accent?.call(o.$1) ?? InaivoColors.forest;
    return Semantics(selected: sel, button: true, label: o.$2, child: ExcludeSemantics(child: Material(color: sel ? color : Colors.white, shape: StadiumBorder(side: BorderSide(color: sel ? color : InaivoColors.lineStrong, width: sel ? 1.5 : 1)),
      child: InkWell(customBorder: const StadiumBorder(), onTap: () => onChanged(o.$1), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (sel) const Padding(padding: EdgeInsets.only(right: 5), child: Icon(Icons.check, size: 15, color: Colors.white)),
        Text(o.$2, style: TextStyle(fontSize: 13.5, fontWeight: sel ? FontWeight.w700 : FontWeight.w500, color: sel ? Colors.white : InaivoColors.ink)),
      ]))))));
  }
  @override
  Widget build(BuildContext context) => scroll
    ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [for (final o in options) Padding(padding: const EdgeInsets.only(right: 8), child: _chip(o))]))
    : Wrap(spacing: 8, runSpacing: 8, children: [for (final o in options) _chip(o)]);
}

Color statusFilterAccent(String? status) => switch (status) {
  'IN_STOCK' => InaivoColors.forest, 'LOW' => const Color(0xFFB36B00), 'OUT_OF_STOCK' => InaivoColors.brick, _ => const Color(0xFF3B4B43),
};
