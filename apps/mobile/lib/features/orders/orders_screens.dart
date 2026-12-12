import 'package:flutter/material.dart';
import '../common/location_name.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../common/qty_fields.dart';

const _typeLabel = {'CUSTOMER_ORDER': 'Customer order', 'FIELD_SALE': 'Field sale'};
const _orderTabs = <(String?, String)>[(null, 'All'), ('SUBMITTED', 'Submitted'), ('CONFIRMED', 'Confirmed'), ('INVOICED', 'Invoiced'), ('PARTIALLY_DELIVERED', 'Part delivered'), ('DELIVERED', 'Delivered'), ('CANCELLED', 'Cancelled')];

final orderProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) => ref.watch(apiProvider).map('/orders/$id'));

const _orderCols = [TableCol('Order', flex: 2), TableCol('Shop', flex: 3), TableCol('Date', flex: 2), TableCol('Progress', flex: 3), TableCol('Total', flex: 2, right: true), TableCol('Status', flex: 2)];
class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});
  @override ConsumerState<OrdersScreen> createState() => _OrdersState();
}
class _OrdersState extends ConsumerState<OrdersScreen> {
  String _view = 'orders'; String? _status, _resStatus = 'ACTIVE'; String _search = '';
  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'order:manage'), place = canDo(ref, 'order:place');
    return PageScaffold(title: manage ? 'Orders' : 'My orders', subtitle: manage ? 'Confirm orders to keep stock for them, then deliver. Stock leaves the godown only when you record the delivery.' : 'Your orders and their progress.',
      actions: [if (!manage && place) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/shop'), icon: const Icon(Icons.shopping_cart_outlined), label: const Text('New order'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (manage) ...[ChoiceRow(options: const [('orders', 'Orders'), ('reservations', 'Reservations')], value: _view, onChanged: (v) => setState(() => _view = v ?? 'orders')), const SizedBox(height: 12)],
        if (_view == 'orders') ...[
          SearchField(hint: 'Order number or shop', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 10),
          ChoiceRow(options: _orderTabs, value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 14),
          const TableHead(columns: _orderCols),
          PagedList(path: '/orders', query: {'status': _status, 'search': _search}..removeWhere((_, v) => v == null || v == ''), emptyTitle: 'No orders yet', emptyBody: !manage && place ? 'Place your first order from the shop.' : null,
            itemBuilder: (c, r) {
              final who = [s(r['shopName']), _typeLabel[r['orderType']]].whereType<String>().where((x) => x.isNotEmpty).join(' · ');
              final progress = '${plural(n(r['lineCount']), 'line')} · ${whole(r['fulfilledPieces'])}/${whole(r['pieces'])} pieces delivered${r['invoiceNumber'] != null ? ' · ${r['invoiceNumber']}' : ''}';
              void open() => context.go('/orders/${r['id']}');
              return AdaptiveRow(columns: _orderCols, onTap: open,
                cells: [Text(s(r['orderNumber']), style: const TextStyle(fontWeight: FontWeight.w700)), Text(who, overflow: TextOverflow.ellipsis), Text(dateText(r['orderDate'])), Text(progress, overflow: TextOverflow.ellipsis),
                  Text(money(r['grandTotal']), style: const TextStyle(fontWeight: FontWeight.w700)), chip(r['status'] as String?)],
                narrow: RecordCard(title: s(r['orderNumber']), subtitle: who, trailing: Text(money(r['grandTotal']), style: const TextStyle(fontWeight: FontWeight.w700)),
                  lines: ['${dateText(r['orderDate'])} · $progress'], chips: [chip(r['status'] as String?)], onTap: open));
            }),
        ] else ...[
          ChoiceRow(options: const [('ACTIVE', 'Active'), ('CONSUMED', 'Delivered'), ('RELEASED', 'Released'), (null, 'All')], value: _resStatus, onChanged: (v) => setState(() => _resStatus = v)), const SizedBox(height: 14),
          PagedList(key: ValueKey(_resStatus), path: '/orders/reservations', query: {'status': _resStatus}..removeWhere((_, v) => v == null), emptyTitle: 'No reservations',
            itemBuilder: (c, r) => RecordCard(title: s(r['productName']), subtitle: '${s(r['orderNumber'])} · ${s(r['shopName'])}', trailing: chip(r['status'] as String?),
              lines: ['Kept ${whole(r['reservedPieces'])} · Delivered ${whole(r['consumedPieces'])} · Released ${whole(r['releasedPieces'])} · Active ${whole(r['activePieces'])} pieces', '${locationLabel(r['location'])} · ${dateText(r['createdAt'])}'], onTap: () => context.go('/orders/${r['orderId']}'))),
        ],
      ]));
  }
}

class OrderDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const OrderDetailScreen({super.key, required this.id});
  @override ConsumerState<OrderDetailScreen> createState() => _OrderDetailState();
}
class _OrderDetailState extends ConsumerState<OrderDetailScreen> {
  String? _busy;
  void _refresh() { ref.invalidate(orderProvider(widget.id)); }
  Future<void> _confirm() async {
    setState(() => _busy = 'confirm');
    await runAction(context, () => ref.read(apiProvider).post('/orders/${widget.id}/confirm', {}), success: 'Order confirmed. Stock is now kept for it.', done: _refresh);
    if (mounted) { setState(() => _busy = null); _refresh(); }
  }
  Future<void> _cancel(Json o, bool manage) async {
    final reason = manage ? await reasonDialog(context, title: 'Cancel this order?', label: 'Reason', min: 3, confirm: 'Cancel order', danger: true, body: '${o['orderNumber']}: nothing has been delivered and any kept stock goes back on sale.')
        : (await confirmDialog(context, title: 'Cancel this order?', body: '${o['orderNumber']} will be cancelled.', confirm: 'Cancel order', danger: true) ? '' : null);
    if (reason == null || !mounted) return;
    await runAction(context, () => ref.read(apiProvider).post('/orders/${widget.id}/cancel', {'reason': reason.isEmpty ? null : reason}), success: 'Order cancelled. Any kept stock was released.');
    _refresh();
  }
  Future<void> _invoice() async {
    setState(() => _busy = 'invoice');
    try {
      final d = await ref.read(apiProvider).postWith('/invoices', {'orderId': widget.id}, headers: {'Idempotency-Key': newKey()}) as Json;
      _refresh();
      if (mounted) context.go('/invoices/${d['id']}');
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = null); }
  }
  @override
  Widget build(BuildContext context) => AsyncView<Json>(value: ref.watch(orderProvider(widget.id)), onRetry: _refresh, builder: (o) {
    final manage = canDo(ref, 'order:manage'), items = rows(o['items']), st = o['status'] as String, open = const ['CONFIRMED', 'INVOICED', 'PARTIALLY_DELIVERED'].contains(st);
    final canCancel = manage ? const ['SUBMITTED', 'CONFIRMED'].contains(st) : st == 'SUBMITTED' && o['orderType'] == 'CUSTOMER_ORDER', delivered = n(o['fulfilledPieces']) > 0, inv = (o['invoice'] as Map?)?.cast<String, dynamic>();
    return PageScaffold(title: s(o['orderNumber']), subtitle: [s(o['shopName']), _typeLabel[o['orderType']], dateText(o['orderDate'], time: true)].whereType<String>().where((x) => x.isNotEmpty).join(' · '),
      actions: [TextButton.icon(onPressed: () => context.go('/orders'), icon: const Icon(Icons.arrow_back), label: const Text('Orders'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [chip(st), if (o['sourceLocation'] != null) Text('${o['orderType'] == 'FIELD_SALE' ? 'Sold from' : 'Kept at'} ${o['sourceLocation']}'),
            if (inv != null && canDo(ref, 'invoice:read')) ActionChip(label: Text('Invoice ${inv['invoiceNumber']}'), onPressed: () => context.go('/invoices/${inv['id']}')), Text('Total ${money(o['grandTotal'])}', style: const TextStyle(fontWeight: FontWeight.w700))]),
          if (o['cancelReason'] != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text('Cancelled: ${o['cancelReason']}', style: const TextStyle(color: InaivoColors.brick))),
          if (o['notes'] != null && '${o['notes']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Note: ${o['notes']}', style: const TextStyle(color: InaivoColors.inkMuted))),
          const SizedBox(height: 12),
          ActionRow([
            if (manage && st == 'SUBMITTED') actionButton('Confirm and keep stock', _confirm, icon: Icons.check, primary: true, busy: _busy == 'confirm'),
            if (manage && open) actionButton('Record delivery', () async { final ok = await showDialog<bool>(context: context, builder: (_) => _FulfilDialog(order: o)); if (ok == true) _refresh(); }, icon: Icons.local_shipping_outlined, primary: true),
            if (manage && const ['CONFIRMED', 'PARTIALLY_DELIVERED', 'DELIVERED'].contains(st) && inv == null && canDo(ref, 'invoice:manage')) actionButton('Create invoice', _invoice, icon: Icons.description_outlined, busy: _busy == 'invoice'),
            if (!manage && delivered && o['orderType'] == 'CUSTOMER_ORDER' && canDo(ref, 'return:request')) actionButton('Request return', () => context.go('/returns?order=${o['id']}'), icon: Icons.undo),
            if (canCancel) actionButton('Cancel order', () => _cancel(o, manage), icon: Icons.block, danger: true),
          ]),
        ])),
        const SizedBox(height: 16),
        SectionCard(title: 'Items', child: SimpleTable(headers: const ['Product', 'Unit', 'Pieces', 'Delivered', 'Price', 'Total'], numeric: const {2, 3, 4, 5},
          data: [for (final i in items) [s(i['productName']), '${i['orderedQuantity']} × ${s(i['unitName'])}${n(i['unitPieces']) > 1 ? ' (${n(i['unitPieces'])} Qty / ${s(i['unitName'])})' : ''}', whole(i['quantityPieces']), whole(i['fulfilledPieces']), i['unitPrice'] == null ? 'To be confirmed' : money(i['unitPrice']), i['lineTotal'] == null ? '—' : money(i['lineTotal'])]])),
        if (rows(o['fulfilments']).isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Deliveries', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final f in rows(o['fulfilments'])) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('${dateText(f['createdAt'], time: true)} · ${whole(f['pieces'])} pieces from ${s(f['sourceLocation'], titleCase(f['sourceType'] as String?))} · ${s(f['createdByName'])}'))]))],
        if (manage && rows(o['reservationEvents']).isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Stock kept for this order', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final e in rows(o['reservationEvents'])) Padding(padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text('${dateText(e['createdAt'], time: true)} · ${e['event'] == 'RESERVED' ? 'Kept' : e['event'] == 'RELEASED' ? 'Released' : 'Delivered'} ${whole(e['pieces'])} × ${s(e['productName'])} · ${s(e['createdByName'])}'))]))],
      ]));
  });
}

class _FulfilDialog extends ConsumerStatefulWidget {
  final Json order;
  const _FulfilDialog({required this.order});
  @override ConsumerState<_FulfilDialog> createState() => _FulfilDialogState();
}
class _FulfilDialogState extends ConsumerState<_FulfilDialog> {
  String _source = 'GODOWN'; String? _vehicle, _error; bool _busy = false; late final String _key = newKey(); Future<List<Json>>? _vehicles;
  late final List<Json> _todo = rows(widget.order['items']).where((i) => n(i['quantityPieces']) - n(i['fulfilledPieces']) > 0).toList();
  late final Map<String, TextEditingController> _qty = {for (final i in _todo) '${i['id']}': TextEditingController(text: '${n(i['quantityPieces']) - n(i['fulfilledPieces'])}')};
  @override void dispose() { for (final c in _qty.values) { c.dispose(); } super.dispose(); }
  Future<void> _save() async {
    for (final i in _todo) { final q = int.tryParse(_qty['${i['id']}']!.text.trim()) ?? 0, max = n(i['quantityPieces']) - n(i['fulfilledPieces']); if (q > max) { setState(() => _error = '${s(i['productName'])}: at most $max pieces are left to deliver.'); return; } }
    final lines = [for (final i in _todo) if ((int.tryParse(_qty['${i['id']}']!.text.trim()) ?? 0) > 0) {'orderItemId': i['id'], 'pieces': int.parse(_qty['${i['id']}']!.text.trim())}];
    if (lines.isEmpty) { setState(() => _error = 'Enter how many pieces were delivered.'); return; }
    if (_source == 'VEHICLE' && _vehicle == null) { setState(() => _error = 'Choose the vehicle.'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).postWith('/orders/${widget.order['id']}/fulfil', {'source': _source, if (_source == 'VEHICLE') 'vehicleId': _vehicle, 'lines': lines}, headers: {'Idempotency-Key': _key});
      if (mounted) { notify(context, 'Delivery recorded. Stock deducted once.'); Navigator.pop(context, true); }
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('Record delivery'), scrollable: true, content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Text('Stock leaves exactly once, when you record the delivery. Delivering part of an order is fine.', style: TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 12),
    DropdownButtonFormField<String>(initialValue: _source, decoration: deco('Deliver from'), items: const [DropdownMenuItem(value: 'GODOWN', child: Text('Godown (reserved stock)')), DropdownMenuItem(value: 'VEHICLE', child: Text('A vehicle'))],
      onChanged: (v) => setState(() { _source = v ?? 'GODOWN'; if (_source == 'VEHICLE') { _vehicles ??= ref.read(apiProvider).list('/inventory/vehicles'); } })),
    if (_source == 'VEHICLE') Padding(padding: const EdgeInsets.only(top: 10), child: FutureBuilder<List<Json>>(future: _vehicles, builder: (c, snap) => DropdownButtonFormField<String>(initialValue: _vehicle, isExpanded: true, decoration: deco('Vehicle', help: snap.hasError ? 'Vehicles could not be loaded' : null),
      items: [for (final v in (snap.data ?? const <Json>[]).where((v) => v['active'] == true)) DropdownMenuItem(value: '${v['id']}', child: Text('${s(v['vehicleName'])} · ${s(v['registrationNumber'])} · ${n(v['totalPieces'])} pcs', overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _vehicle = v)))),
    for (final i in _todo) Padding(padding: const EdgeInsets.only(top: 10), child: TextField(controller: _qty['${i['id']}'], keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: deco('${s(i['productName'])} (${n(i['quantityPieces']) - n(i['fulfilledPieces'])} pieces left)'))),
    if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
  ])), actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')), FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(140, 44)), onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Record delivery'))]);
}

// ---------------------------------------------------------------- Shop (customer)
/// "12 Qty / Case" (or "24 Qty / Tray"); empty when the product has no case size on record.
String packLabel(Json p) => (p['casePieces'] is num && (p['casePieces'] as num) > 0) ? '${p['casePieces']} Qty / ${s(p['caseLabel'], 'Case')}' : '';
String fullProductName(Json p) { final k = packLabel(p); return k.isEmpty ? s(p['name']) : '${s(p['name'])} – $k'; }

class CartLine { final String productId, name, code, unitId, unitName; final String? unitPrice; final int qty, pieces;
  const CartLine({required this.productId, required this.name, required this.code, required this.unitId, required this.unitName, required this.unitPrice, required this.qty, this.pieces = 1});
  CartLine withQty(int q) => CartLine(productId: productId, name: name, code: code, unitId: unitId, unitName: unitName, unitPrice: unitPrice, qty: q, pieces: pieces); }
final cartProvider = StateProvider<List<CartLine>>((_) => const []);
double _estimate(List<CartLine> c) => c.fold(0.0, (t, l) => t + (double.tryParse(l.unitPrice ?? '') ?? 0) * l.qty);

class ShopScreen extends ConsumerStatefulWidget {
  const ShopScreen({super.key});
  @override ConsumerState<ShopScreen> createState() => _ShopState();
}
class _ShopState extends ConsumerState<ShopScreen> {
  String _q = ''; final _notes = TextEditingController(); String? _error; bool _busy = false; String _key = newKey(); final _limits = <String, (int, int?)>{};   // productId -> (pieces per case, orderable pieces) from the catalogue on screen
  @override void dispose() { _notes.dispose(); super.dispose(); }
  /// Case quantity and loose pieces become two lines of the same product; each unit keeps its own conversion.
  void _add(Json p, List<(Json, int)> parts) {
    _key = newKey(); setState(() => _error = null);
    final cart = [...ref.read(cartProvider)];
    for (final (u, qty) in parts) {
      if (qty < 1) continue;
      final i = cart.indexWhere((l) => l.productId == '${p['productId']}' && l.unitId == '${u['id']}');
      if (i >= 0) { cart[i] = cart[i].withQty(cart[i].qty + qty); } else { cart.add(CartLine(productId: '${p['productId']}', name: fullProductName(p), code: s(p['productCode'], ''), unitId: '${u['id']}', unitName: s(u['displayName']), unitPrice: u['unitPrice'] as String?, qty: qty, pieces: (u['pieceQuantity'] as num?)?.toInt() ?? 1)); }
    }
    ref.read(cartProvider.notifier).state = cart;
  }
  int _inCart(List<CartLine> cart, String productId) => cart.where((l) => l.productId == productId).fold(0, (t, l) => t + l.qty * l.pieces);
  /// The first product whose cart quantity is more than the customer-orderable stock (immediate feedback; the server re-checks the order).
  String? _overLimit(List<CartLine> cart) {
    for (final id in cart.map((l) => l.productId).toSet()) {
      final lim = _limits[id]; if (lim == null || lim.$2 == null) continue;
      final have = _inCart(cart, id);
      if (have > lim.$2!) return '${cart.firstWhere((l) => l.productId == id).name}: only ${describeQty(lim.$2! < 0 ? 0 : lim.$2!, lim.$1)} available; your cart has ${describeQty(have, lim.$1)}.';
    }
    return null;
  }
  Future<void> _place() async {
    final cart = ref.read(cartProvider);
    if (cart.isEmpty) { setState(() => _error = 'Add at least one product.'); return; }
    final over = _overLimit(cart); if (over != null) { setState(() => _error = over); return; }
    setState(() { _busy = true; _error = null; });
    try {
      final o = await ref.read(apiProvider).postWith('/orders', {if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), 'items': [for (final l in cart) {'productId': l.productId, 'packagingOptionId': l.unitId, 'quantity': l.qty}]}, headers: {'Idempotency-Key': _key}) as Json;
      ref.read(cartProvider.notifier).state = const []; _key = newKey(); _notes.clear();
      if (mounted) { notify(context, 'Order ${o['orderNumber']} placed'); context.go('/orders/${o['id']}'); }
    } catch (e) { if (mounted) setState(() => _error = failureText(e)); }   // the same key stays, so a retry can never create a second order
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider), pending = cart.any((l) => l.unitPrice == null), over = _overLimit(cart);
    return PageScaffold(title: 'Shop', subtitle: 'Choose products and quantities. The agency confirms your order and keeps the stock for you.', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (cart.isNotEmpty) SectionCard(title: 'Your order', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < cart.length; i++) ListTile(contentPadding: EdgeInsets.zero, title: Text(cart[i].name), subtitle: Text('${cart[i].qty} × ${cart[i].unitName} (${cart[i].qty * cart[i].pieces} pcs) · ${cart[i].unitPrice == null ? 'price to be confirmed' : money(cart[i].unitPrice)}'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'Fewer ${cart[i].name}', icon: const Icon(Icons.remove_circle_outline), onPressed: () { final c = [...cart]; if (c[i].qty > 1) { c[i] = c[i].withQty(c[i].qty - 1); } else { c.removeAt(i); } ref.read(cartProvider.notifier).state = c; }),
            IconButton(tooltip: 'More ${cart[i].name}', icon: const Icon(Icons.add_circle_outline), onPressed: (_limits[cart[i].productId]?.$2 != null && _inCart(cart, cart[i].productId) + cart[i].pieces > _limits[cart[i].productId]!.$2!) ? null : () { final c = [...cart]; c[i] = c[i].withQty(c[i].qty + 1); ref.read(cartProvider.notifier).state = c; }),
          ])),
        const Divider(), Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(pending ? 'Estimated total (priced items)' : 'Estimated total', style: const TextStyle(fontWeight: FontWeight.w600)), Text(money(_estimate(cart)), style: const TextStyle(fontWeight: FontWeight.w700))]),
        Text(pending ? 'Some items have no price yet. The agency confirms the price when it confirms your order.' : 'The final total is calculated by the server when the order is placed.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        const SizedBox(height: 8), TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Note for the agency (optional)')),
        if (over != null) Text(over, key: const Key('cart-over-limit'), style: const TextStyle(color: InaivoColors.brick)),
        if (_error != null && _error != over) Text(_error!, style: const TextStyle(color: InaivoColors.brick)),
        const SizedBox(height: 8), Align(alignment: Alignment.centerLeft, child: FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(180, 48)), onPressed: _busy || over != null ? null : _place, icon: const Icon(Icons.check), label: Text(_busy ? 'Placing…' : 'Place order'))),
      ])),
      if (cart.isNotEmpty) const SizedBox(height: 16),
      SearchField(hint: 'Search products', onChanged: (v) => setState(() => _q = v)), const SizedBox(height: 12),
      _Catalogue(key: ValueKey(_q), search: _q, onAdd: _add, inCart: (id) => _inCart(cart, id), onLimits: (m) { _limits.addAll(m); }),
    ]));
  }
}

class _Catalogue extends ConsumerStatefulWidget {
  final String search; final void Function(Json product, List<(Json, int)> parts) onAdd; final int Function(String productId) inCart; final void Function(Map<String, (int, int?)>) onLimits;
  const _Catalogue({super.key, required this.search, required this.onAdd, required this.inCart, required this.onLimits});
  @override ConsumerState<_Catalogue> createState() => _CatalogueState();
}
class _CatalogueState extends ConsumerState<_Catalogue> {
  late Future<List<Json>> _f = _go();
  Future<List<Json>> _go() => ref.read(apiProvider).list('/orders/catalogue', query: {'search': widget.search, 'inStockOnly': 'false'});
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
    if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _f = _go()));
    if (!snap.hasData) return const LoadingPanel();
    if (snap.data!.isEmpty) return const EmptyState(title: 'No products found', icon: Icons.search_off);
    widget.onLimits({for (final p in snap.data!) '${p['productId']}': ((p['casePieces'] as num?)?.toInt() ?? 0, (p['orderablePieces'] as num?)?.toInt())});
    return Column(children: [for (final p in snap.data!) Padding(padding: const EdgeInsets.only(bottom: 10), child: ProductTile(key: ValueKey('${p['productId']}'), p: p, onAdd: widget.onAdd, inCart: widget.inCart('${p['productId']}')))]);
  });
}

/// One product with separate Case/Tray and Piece quantity boxes. Add is disabled only for a stated reason.
class ProductTile extends StatefulWidget {
  final Json p; final void Function(Json, List<(Json, int)>) onAdd; final int inCart;
  const ProductTile({super.key, required this.p, required this.onAdd, this.inCart = 0});
  @override State<ProductTile> createState() => _ProductTileState();
}
class _ProductTileState extends State<ProductTile> {
  final _cases = TextEditingController(), _loose = TextEditingController();
  @override void dispose() { _cases.dispose(); _loose.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final p = widget.p, units = rows(p['units']), out = p['availability'] == 'OUT_OF_STOCK';
    if (units.isEmpty) return RecordCard(title: fullProductName(p), subtitle: s(p['productCode']), lines: const ['Not available to order yet.']);
    Json? caseU, pieceU;
    for (final x in units) { if (x['unitCode'] == 'PIECE') { pieceU = x; } else { caseU ??= x; } }
    final per = (caseU?['pieceQuantity'] as num?)?.toInt() ?? (p['casePieces'] as num?)?.toInt() ?? 0, limit = (p['orderablePieces'] as num?)?.toInt(), left = limit == null ? null : (limit - widget.inCart < 0 ? 0 : limit - widget.inCart);
    // One shared rule (features/common/qty.dart, same as the server and the web app): extra loose pieces become whole cases.
    // Without a case unit the product can only be ordered in pieces, so nothing is folded into cases the order could not carry.
    final perQ = caseU != null && per > 0 ? per : null;
    final problem = checkQty(_cases.text, _loose.text, perQ, left, requireQty: false), norm = problem == null ? normalizeQty(_cases.text, _loose.text, perQ) : null, total = norm?.total ?? 0;
    final nCases = norm?.cases ?? 0, nLoose = norm?.loose ?? 0;
    final reason = out ? 'Out of stock' : problem ?? (total < 1 ? 'Enter a case or piece quantity' : (nLoose > 0 && pieceU == null ? 'Loose pieces cannot be ordered for this product' : ''));
    final priceNote = p['priced'] == true ? null : 'Price to be confirmed by the agency';
    return Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Expanded(child: Text(fullProductName(p), style: const TextStyle(fontWeight: FontWeight.w700))), if (out) const StatusChip('Out of stock', tone: Tone.bad) else const StatusChip('Available', tone: Tone.good)]),
      Text('${s(p['productCode'])}${p['brand'] != null ? ' · ${p['brand']}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      if (priceNote != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(priceNote, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))), const SizedBox(height: 10),
      QtyFields(cases: _cases, loose: _loose, perCase: perQ, available: left, where: 'to order', disabled: out, casesDisabled: caseU == null, looseDisabled: pieceU == null, hideSummary: true, onChanged: () => setState(() {}),
        casesLabel: caseU == null ? 'Cases' : '${s(caseU['displayName'])}s${caseU['unitPrice'] == null ? '' : ' · ${money(caseU['unitPrice'])}'}',
        looseLabel: pieceU == null ? 'Pieces' : 'Pieces${pieceU['unitPrice'] == null ? '' : ' · ${money(pieceU['unitPrice'])}'}'),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: Text(reason.isNotEmpty ? reason : '${piecesText(total)} in total${left != null && !out ? ' · up to ${describeQty(left, per > 0 ? per : null)} available' : ''}', key: const Key('shop-qty-note'), style: TextStyle(color: out || problem != null ? InaivoColors.brick : InaivoColors.inkMuted, fontSize: 12.5))),
        FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(100, 44)), onPressed: reason.isNotEmpty ? null : () {
          widget.onAdd(p, [if (caseU != null && nCases > 0) (caseU, nCases), if (pieceU != null && nLoose > 0) (pieceU, nLoose)]); _cases.clear(); _loose.clear(); setState(() {});
        }, icon: const Icon(Icons.add_shopping_cart, size: 18), label: const Text('Add')),
      ]),
    ])));
  }
}
