import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'my_stock_views.dart';
import '../common/location_name.dart';
import '../common/qty.dart';

typedef _Look = ({String label, IconData icon, Color ink});

/// One short name, icon and colour for each kind of stock change. Loading is blue, unloading orange, everywhere in the app.
const _looks = <String, _Look>{
  'INWARD_APPROVED': (label: 'Stock in', icon: Icons.move_to_inbox_outlined, ink: Color(0xFF2E6420)),
  'VEHICLE_LOAD_OUT': (label: 'Loaded', icon: Icons.north_rounded, ink: Color(0xFF1D5FA8)),
  'VEHICLE_LOAD_IN': (label: 'Loaded', icon: Icons.north_rounded, ink: Color(0xFF1D5FA8)),
  'VEHICLE_UNLOAD_OUT': (label: 'Unloaded', icon: Icons.south_rounded, ink: Color(0xFFB45309)),
  'VEHICLE_UNLOAD_IN': (label: 'Unloaded', icon: Icons.south_rounded, ink: Color(0xFFB45309)),
  'SALE_ORDER_OUT': (label: 'Order delivery', icon: Icons.local_shipping_outlined, ink: Color(0xFF0F766E)),
  'SALE_INVOICE_OUT': (label: 'Bill sale', icon: Icons.receipt_long_outlined, ink: Color(0xFF0F766E)),
  'SALE_OUT': (label: 'Line sale', icon: Icons.storefront_outlined, ink: Color(0xFF6D28A8)),
  'SALE_ORDER_REVERSAL': (label: 'Delivery reversed', icon: Icons.undo, ink: Color(0xFF3C5A78)),
  'RETURN_IN': (label: 'Return', icon: Icons.keyboard_return, ink: Color(0xFF4338CA)),
  'DAMAGE_WRITE_OFF': (label: 'Damage', icon: Icons.broken_image_outlined, ink: Color(0xFFB42318)),
  'SHORTAGE_WRITE_OFF': (label: 'Shortage', icon: Icons.remove_circle_outline, ink: Color(0xFFC2410C)),
  'CORRECTION_ADD': (label: 'Added by correction', icon: Icons.add_circle_outline, ink: Color(0xFF2E6420)),
  'CORRECTION_REMOVE': (label: 'Removed by correction', icon: Icons.do_not_disturb_on_outlined, ink: Color(0xFF52606D)),
};

/// The filter: one entry for each thing a person looks for.
const _filters = <(String?, String)>[(null, 'All'), ('INWARD_APPROVED', 'Stock in'), ('VEHICLE_LOAD_IN', 'Loaded'), ('VEHICLE_UNLOAD_OUT', 'Unloaded'), ('SALE_ORDER_OUT', 'Order delivery'),
  ('SALE_OUT', 'Line sale'), ('RETURN_IN', 'Return'), ('DAMAGE_WRITE_OFF', 'Damage'), ('SHORTAGE_WRITE_OFF', 'Shortage'), ('CORRECTION_ADD', 'Added'), ('CORRECTION_REMOVE', 'Removed')];

/// A load or unload is written twice by the server (out of one place, into the other). Show it once, with both places.
List<Json> mergeMovements(List<Json> items) {
  final out = <Json>[], open = <String, int>{};
  for (final r in items) {
    final type = '${r['movementType']}';
    if (!type.startsWith('VEHICLE_') || r['referenceId'] == null) { out.add(r); continue; }
    final into = type.endsWith('_IN');
    final key = '${r['referenceId']}|${r['productId'] ?? r['productName']}|${type.contains('UNLOAD')}|${n(r['quantityDeltaPieces']).abs()}';
    final at = open.remove(key);
    if (at == null || (out[at]['movementType'] as String).endsWith(into ? '_IN' : '_OUT')) { open[key] = out.length; out.add(r); continue; }
    final other = out[at];
    out[at] = {...other, 'from': locationLabel((into ? other : r)['location']), 'to': locationLabel((into ? r : other)['location'])};
  }
  return out;
}

String _route(Json r) {
  if (r['from'] != null) return '${r['from']} → ${r['to']}';
  final at = locationLabel(r['location']);
  return switch ('${r['movementType']}') {
    'VEHICLE_LOAD_IN' || 'VEHICLE_UNLOAD_IN' => 'Into $at',
    'VEHICLE_LOAD_OUT' || 'VEHICLE_UNLOAD_OUT' => 'Out of $at',
    _ => at,
  };
}

class MovementsScreen extends ConsumerStatefulWidget {
  const MovementsScreen({super.key});
  @override ConsumerState<MovementsScreen> createState() => _MovementsState();
}

class _MovementsState extends ConsumerState<MovementsScreen> {
  String? _type, _from, _to; String _search = '';

  Widget _chip((String?, String) f) {
    final on = _type == f.$1, look = _looks[f.$1];
    final ink = look?.ink ?? InaivoColors.forest;
    return Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(key: Key('move-${f.$1 ?? 'ALL'}'), selected: on, showCheckmark: false,
      avatar: look == null ? null : Icon(look.icon, size: 16, color: on ? Colors.white : ink),
      label: Text(f.$2, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: on ? Colors.white : InaivoColors.ink)),
      selectedColor: ink, backgroundColor: Colors.white, side: BorderSide(color: on ? ink : InaivoColors.line), onSelected: (_) => setState(() => _type = f.$1)));
  }

  Widget _card(Json r) {
    if (r['nothing'] == true) return const QuietEmpty('No product matches your search.');
    final type = '${r['movementType']}';
    final look = _looks[type] ?? (label: titleCase(type), icon: Icons.swap_horiz, ink: InaivoColors.inkMuted);
    final d = n(r['quantityDeltaPieces']), moved = type.startsWith('VEHICLE_');
    final qty = describeQty(d.abs().toInt(), (r['casePieces'] as num?)?.toInt());
    final ink = moved ? look.ink : d < 0 ? InaivoColors.brick : InaivoColors.forest;
    return Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: 42, height: 42, decoration: BoxDecoration(color: look.ink.withValues(alpha: .1), borderRadius: BorderRadius.circular(12)), child: Icon(look.icon, color: look.ink, size: 22)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(s(r['productName']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
            const SizedBox(width: 8),
            Flexible(child: Text('${moved ? '' : d > 0 ? '+' : '-'}$qty', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: ink))),
          ]),
          const SizedBox(height: 4),
          Text.rich(TextSpan(children: [TextSpan(text: look.label, style: TextStyle(color: look.ink, fontWeight: FontWeight.w800)), TextSpan(text: '  ·  ${_route(r)}')]), style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 3),
          Text('${dateText(r['createdAt'], time: true)} · ${s(r['createdByName'])}${r['notes'] != null ? ' · ${r['notes']}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
        ])),
      ]));
  }

  @override
  Widget build(BuildContext context) => PageScaffold(title: 'Stock Movements', subtitle: 'Every change to stock, newest first. Entries are never edited or deleted.',
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(key: const Key('move-search'), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search product', isDense: true, filled: true, fillColor: Colors.white),
        onChanged: (v) => setState(() => _search = v.trim().toLowerCase())),
      const SizedBox(height: 8),
      SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [for (final f in _filters) _chip(f)])),
      const SizedBox(height: 8),
      DateRangeRow(from: _from, to: _to, onFrom: (d) => setState(() => _from = d), onTo: (d) => setState(() => _to = d), onClear: () => setState(() { _from = null; _to = null; })),
      const SizedBox(height: 12),
      PagedList(path: '/inventory/movements', pageSize: 100, query: {'type': _type, 'from': _from, 'to': _to}..removeWhere((_, v) => v == null), emptyTitle: 'No movements for these filters',
        combine: (items) {
          final shown = [for (final r in mergeMovements(items)) if (_search.isEmpty || '${r['productName']} ${r['productCode'] ?? ''}'.toLowerCase().contains(_search)) r];
          return shown.isEmpty ? [<String, dynamic>{'nothing': true}] : shown;
        },
        itemBuilder: (c, r) => _card(r)),
    ]));
}
