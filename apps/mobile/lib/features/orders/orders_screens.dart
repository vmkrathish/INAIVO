import 'package:flutter/material.dart';
import '../common/location_name.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../deliveries/delivery_screens.dart' show deliveryStatusLabel;
import 'order_filters.dart';
import 'order_prep.dart';

const _typeLabel = {'CUSTOMER_ORDER': 'Customer order', 'FIELD_SALE': 'Field sale'};
const _staffTabs = <(String?, String)>[(null, 'All'), ('SUBMITTED', 'Pending approval'), ('CONFIRMED', 'Approved'), ('ISSUED', 'Invoiced'), ('PARTIALLY_DELIVERED', 'Part delivered'), ('DELIVERED', 'Delivered'), ('CANCELLED', 'Cancelled'), ('REJECTED', 'Rejected')];
const _orderTabs = <(String?, String)>[(null, 'All'), ('SUBMITTED', 'Submitted'), ('CONFIRMED', 'Confirmed'), ('INVOICED', 'Invoiced'), ('PARTIALLY_DELIVERED', 'Part delivered'), ('DELIVERED', 'Delivered'), ('CANCELLED', 'Cancelled'), ('REJECTED', 'Rejected')];

final orderProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) => ref.watch(apiProvider).map('/orders/$id'));

const _orderColsRep = [TableCol('Shop', flex: 3), TableCol('Order', flex: 2), TableCol('Date', flex: 2), TableCol('Progress', flex: 3), TableCol('Status', flex: 4)];   // a salesman's own history: no money
const _orderCols = [TableCol('Order', flex: 2), TableCol('Shop', flex: 3), TableCol('Date', flex: 2), TableCol('Progress', flex: 3), TableCol('Total', flex: 2, right: true), TableCol('Status', flex: 4)];
/// Payment is its own state, derived by the server from the invoice and the ledger's CONFIRMED allocations. It is never part of the order status or the delivery progress.
const _paymentLabel = {'NOT_INVOICED': 'Not invoiced', 'UNPAID': 'Unpaid', 'PARTIALLY_PAID': 'Partly paid', 'PAID': 'Paid', 'PENDING_VERIFICATION': 'Payment awaiting verification'};
Widget paymentChip(Object? status, {Key? key}) {
  if (status == null) return const SizedBox.shrink();
  return Chip(key: key, visualDensity: VisualDensity.compact, label: Text('Payment: ${_paymentLabel['$status'] ?? status}', style: const TextStyle(fontSize: 12)));
}

const _source = {'CUSTOMER': 'Customer order', 'OFFICE': 'Office order', 'SALESMAN': 'Salesman order'};
/// Where an order came from and who placed it (staff screens).
String sourceText(Json o) => [if (o['origin'] != null) _source[o['origin']] ?? '${o['origin']}', if (o['createdByName'] != null) 'placed by ${o['createdByName']}'].join(' · ');

class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});
  @override ConsumerState<OrdersScreen> createState() => _OrdersState();
}
class _OrdersState extends ConsumerState<OrdersScreen> {
  String _view = 'orders'; String? _status, _resStatus = 'ACTIVE'; String _search = ''; OrderFilterMap _filters = {};
  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'order:manage'), place = canDo(ref, 'order:place'), flow = ref.watch(orderFlowProvider).valueOrNull ?? false, createFor = flow && canDo(ref, 'order:create'), rep = !manage && !place && canDo(ref, 'order:create'), cols = rep ? _orderColsRep : _orderCols;
    return PageScaffold(title: manage ? 'Orders' : rep ? 'Route orders' : 'My orders', subtitle: manage ? 'Confirm orders to keep stock for them, then deliver. Stock leaves the godown only when you record the delivery.' : rep ? 'Orders for all shops, plus orders you submitted or are delivering. View only: the agency reviews and prepares them.' : 'Your orders and their progress.',
      actions: [if (!manage && place) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/shop'), icon: const Icon(Icons.shopping_cart_outlined), label: const Text('New order')), if (createFor) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/create-bill'), icon: const Icon(Icons.add_shopping_cart), label: const Text('Create Bill'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (manage) ...[ChoiceRow(options: const [('orders', 'Orders'), ('reservations', 'Reservations')], value: _view, onChanged: (v) => setState(() => _view = v ?? 'orders')), const SizedBox(height: 12)],
        if (_view == 'orders') ...[
          SearchField(hint: 'Order number or shop', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(key: const Key('orders-filters'), onPressed: () async { final f = await showOrderFilters(context, current: _filters, manage: manage, rep: rep, flow: flow); if (f != null && mounted) setState(() => _filters = f); },
              icon: const Icon(Icons.tune), label: Text(_filters.isEmpty ? 'Filters' : 'Filters (${_filters.length})')),
            if (_filters.isNotEmpty) TextButton(key: const Key('orders-filters-clear'), onPressed: () => setState(() => _filters = {}), child: const Text('Clear filters'))]),
          const SizedBox(height: 10),
          ChoiceRow(options: manage ? _staffTabs : _orderTabs, value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 14),
          TableHead(columns: cols),
          PagedList(path: '/orders', query: {if (_status == 'ISSUED') 'invoiceStatus': 'ISSUED' else 'status': _status, 'search': _search, ..._filters}..removeWhere((_, v) => v == null || v == ''), emptyTitle: _filters.isEmpty ? 'No orders yet' : 'No orders match', emptyBody: _filters.isNotEmpty ? 'No order matches these filters. Clear them to see everything.' : !manage && place ? 'Place your first order from the shop.' : null,
            itemBuilder: (c, r) {
              final who = [s(r['shopName']), _typeLabel[r['orderType']]].whereType<String>().where((x) => x.isNotEmpty).join(' · ');
              final progress = '${plural(n(r['lineCount']), 'line')} · ${mixedText(r['cases'], r['loosePieces'], r['pieces'])} · ${whole(_deliveredOf(r))} of ${whole(r['pieces'])} pcs delivered${_deliveryState(r) != null ? ' (${_deliveryState(r)})' : ''}${r['invoiceNumber'] != null ? ' · ${r['invoiceNumber']}' : ''}';
              void open() => context.go('/orders/${r['id']}');
              // Order Schedule (staff): who to call, the route, what was ordered, the discount and who approved
              final items = [for (final x in (r['itemSummary'] as List?) ?? const []) '$x'];
              final off = (double.tryParse('${r['discountAmount'] ?? 0}') ?? 0) > 0;
              final contact = manage ? [s(r['customerPhone'], ''), s(r['routeName'], '')].where((x) => x.isNotEmpty).join(' · ') : '';
              final schedule = !manage ? <String>[if (off) 'Gross ${money(r['grossAmount'] ?? r['grandTotal'])} · Discount − ${money(r['discountAmount'])}'] : [
                if (contact.isNotEmpty) contact,
                if (sourceText(r).isNotEmpty) sourceText(r),
                if (items.isNotEmpty) '${items.take(3).join(', ')}${items.length > 3 ? ' +${items.length - 3} more' : ''}',
                if (off) 'Gross ${money(r['grossAmount'] ?? r['grandTotal'])} · Discount − ${money(r['discountAmount'])}',
                if (r['confirmedByName'] != null) 'Approved by ${r['confirmedByName']}${r['confirmedAt'] != null ? ' · ${dateText(r['confirmedAt'], time: true)}' : ''}',
              ];
              final total = money(r['payableAmount'] ?? r['finalAmount'] ?? r['grandTotal']);
              if (rep) {   // a salesman works shop by shop: the shop leads, then which order it is
                final shop = s(r['shopName'], 'Unnamed shop'), code = s(r['customerCode'], ''), route = s(r['routeName'], '');
                const muted = TextStyle(fontSize: 12, color: InaivoColors.inkMuted);
                final chips = [chip(r['status'] as String?), if (r['orderType'] == 'CUSTOMER_ORDER' && r['paymentStatus'] != null) paymentChip(r['paymentStatus'], key: Key('pay-${r['id']}'))];
                return AdaptiveRow(columns: cols, onTap: open,
                  cells: [Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [Text(shop, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)), if (code.isNotEmpty) Text(code, style: muted), if (route.isNotEmpty) Text(route, overflow: TextOverflow.ellipsis, style: muted)]),
                    Text(s(r['orderNumber'])), Text(dateText(r['orderDate'])), Text(progress, overflow: TextOverflow.ellipsis), Wrap(spacing: 6, runSpacing: 4, children: chips)],
                  narrow: RecordCard(title: shop, subtitle: [code, route].where((x) => x.isNotEmpty).join(' · '),
                    lines: [s(r['orderNumber']), '${dateText(r['orderDate'])} · $progress', ...schedule], chips: chips, onTap: open));
              }
              return AdaptiveRow(columns: cols, onTap: open,
                cells: [Text(s(r['orderNumber']), style: const TextStyle(fontWeight: FontWeight.w700)), Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [Text(who, overflow: TextOverflow.ellipsis), for (final x in schedule) Text(x, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))]), Text(dateText(r['orderDate'])), Text(progress, overflow: TextOverflow.ellipsis),
                  if (!rep) Text(total, style: const TextStyle(fontWeight: FontWeight.w700)), Wrap(spacing: 6, children: [chip(r['status'] as String?), if (r['orderType'] == 'CUSTOMER_ORDER') paymentChip(r['paymentStatus'], key: Key('pay-${r['id']}'))])],
                narrow: RecordCard(title: s(r['orderNumber']), subtitle: who, trailing: rep ? null : Text(total, style: const TextStyle(fontWeight: FontWeight.w700)),
                  lines: ['${dateText(r['orderDate'])} · $progress', ...schedule], chips: [chip(r['status'] as String?), if (r['orderType'] == 'CUSTOMER_ORDER' && r['paymentStatus'] != null) paymentChip(r['paymentStatus'], key: Key('pay-${r['id']}'))], onTap: open));
            }),
        ] else ...[
          ChoiceRow(options: const [('ACTIVE', 'Active'), ('CONSUMED', 'Delivered'), ('RELEASED', 'Released'), (null, 'All')], value: _resStatus, onChanged: (v) => setState(() => _resStatus = v)), const SizedBox(height: 14),
          PagedList(key: ValueKey(_resStatus), path: '/orders/reservations', query: {'status': _resStatus}..removeWhere((_, v) => v == null), emptyTitle: 'No reservations',
            itemBuilder: (c, r) => RecordCard(title: s(r['productName']), subtitle: '${s(r['orderNumber'])} · ${s(r['shopName'])}', trailing: chip(r['status'] as String?),
              lines: ['Kept ${describeQty(n(r['reservedPieces']), (r['casePieces'] as num?)?.toInt())} · Delivered ${describeQty(n(r['consumedPieces']), (r['casePieces'] as num?)?.toInt())} · Released ${describeQty(n(r['releasedPieces']), (r['casePieces'] as num?)?.toInt())} · Active ${describeQty(n(r['activePieces']), (r['casePieces'] as num?)?.toInt())}', '${locationLabel(r['location'])} · ${dateText(r['createdAt'])}'], onTap: () => context.go('/orders/${r['orderId']}'))),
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
    final flow = ref.watch(orderFlowProvider).valueOrNull ?? false, manage = canDo(ref, 'order:manage'), items = rows(o['items']), st = o['status'] as String, open = const ['CONFIRMED', 'INVOICED', 'PARTIALLY_DELIVERED'].contains(st);
    final canCancel = canDo(ref, 'order:cancel') && (manage ? const ['SUBMITTED', 'CONFIRMED'].contains(st) : st == 'SUBMITTED' && o['orderType'] == 'CUSTOMER_ORDER'), delivered = n(o['fulfilledPieces']) > 0, inv = (o['invoice'] as Map?)?.cast<String, dynamic>();
    final invoiced = inv != null && !const ['DRAFT', 'CANCELLED'].contains(inv['status']); // goods are handed over only against an issued invoice
    final prep = o['lockedAt'] == null && flow && manage && o['orderType'] == 'CUSTOMER_ORDER' && const ['CONFIRMED', 'INVOICED'].contains(st) && n(o['fulfilledPieces']) == 0, prepared = o['preparationStatus'] == 'PREPARED';
    return PageScaffold(title: s(o['orderNumber']), subtitle: [s(o['shopName']), s(o['customerPhone'], ''), s(o['routeName'], ''), _typeLabel[o['orderType']], dateText(o['orderDate'], time: true)].whereType<String>().where((x) => x.isNotEmpty).join(' · '),
      actions: [TextButton.icon(onPressed: () => context.go('/orders'), icon: const Icon(Icons.arrow_back), label: const Text('Orders'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [chip(st), if (o['orderType'] == 'CUSTOMER_ORDER' && o['paymentStatus'] != null) paymentChip(o['paymentStatus'], key: const Key('payment-status')), if (o['sourceLocation'] != null) Text('${o['orderType'] == 'FIELD_SALE' ? 'Sold from' : 'Kept at'} ${o['sourceLocation']}'),
            if (inv != null && canDo(ref, 'invoice:read')) ActionChip(label: Text('Invoice ${inv['invoiceNumber']}'), onPressed: () => context.go('/invoices/${inv['id']}')),
            if (o['deliveryProgress'] is Map) _deliveryChip(context, ref, o), if (o['grandTotal'] != null) OrderTotal(order: o)]),
          OrderProgress(order: o, manage: manage),
          if (manage && sourceText(o).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(sourceText(o), key: const Key('order-source'), style: const TextStyle(color: InaivoColors.inkMuted))),
          if (o['replacesOrderNumber'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Replaces ${o['replacesOrderNumber']}')),
          if (o['replacedByOrderNumber'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Replaced by ${o['replacedByOrderNumber']}')),
          if (manage && st == 'SUBMITTED' && o['pendingDiscountRequest'] is Map) Padding(padding: const EdgeInsets.only(top: 8), child: InfoBanner(tone: Tone.wait,
              text: 'A ${(o['pendingDiscountRequest'] as Map)['discountType'] == 'PERCENT' ? '${num.parse('${(o['pendingDiscountRequest'] as Map)['discountValue']}')}%' : money((o['pendingDiscountRequest'] as Map)['discountValue'])} discount is waiting for the administrator, who applies it by approving the order.')),
          if (manage && o['staffNote'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Internal note: ${o['staffNote']}', style: const TextStyle(color: InaivoColors.inkMuted))),
          if (st == 'REJECTED') Padding(padding: const EdgeInsets.only(top: 10), child: Text('Rejected${o['rejectionReason'] != null ? ': ${o['rejectionReason']}' : ''}', style: const TextStyle(color: InaivoColors.brick))),
          if (manage && (o['internal'] as Map?)?['internalRejectionNote'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Internal note: ${(o['internal'] as Map)['internalRejectionNote']}', style: const TextStyle(color: InaivoColors.inkMuted))),
          if (o['cancelReason'] != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text('Cancelled: ${o['cancelReason']}', style: const TextStyle(color: InaivoColors.brick))),
          if (o['notes'] != null && '${o['notes']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Note: ${o['notes']}', style: const TextStyle(color: InaivoColors.inkMuted))),
          const SizedBox(height: 12),
          ActionRow([
            if (manage && o['editable'] == true) actionButton('Edit order', () => context.go('/orders/${o['id']}/edit'), icon: Icons.edit_outlined),
            if (manage && st == 'SUBMITTED') actionButton('Approve order', () => approveOrder(context, ref, o, _refresh), icon: Icons.check, primary: true),
            if (manage && open) actionButton('Record delivery', !invoiced ? null : () async { final ok = await showDialog<bool>(context: context, builder: (_) => _FulfilDialog(order: o)); if (ok == true) _refresh(); }, icon: Icons.local_shipping_outlined, primary: true),
            if (flow && manage && st == 'SUBMITTED' && o['orderType'] == 'CUSTOMER_ORDER') actionButton('Reject order', () => rejectOrder(context, ref, o, _refresh), icon: Icons.block, danger: true),
            if (manage && !flow && const ['CONFIRMED', 'PARTIALLY_DELIVERED', 'DELIVERED'].contains(st) && inv == null && canDo(ref, 'invoice:manage')) actionButton('Create invoice', _invoice, icon: Icons.description_outlined, busy: _busy == 'invoice'),
            if (!manage && delivered && o['orderType'] == 'CUSTOMER_ORDER' && canDo(ref, 'return:request')) actionButton('Request return', () => context.go('/returns?order=${o['id']}'), icon: Icons.undo),
            if (canCancel) actionButton('Cancel order', () => _cancel(o, manage), icon: Icons.block, danger: true),
          ]),
          if (manage && open && !invoiced) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Issue the invoice first to record delivery.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        ])),
        if (manage && o['lockedAt'] != null && st != 'CANCELLED') ...[const SizedBox(height: 16), ApprovedOrderCard(key: ValueKey('approved-${o['id']}-${inv?['id']}'), order: o, onChanged: _refresh)],
        const SizedBox(height: 16),
        SectionCard(title: 'Items', child: SimpleTable(headers: ['Product', 'Unit', 'Pieces', if (prepared) 'Prepared', o['deliveryProgress'] is Map ? 'Released' : 'Delivered', 'Price', 'Total'], numeric: prepared ? const {2, 3, 4, 5, 6} : const {2, 3, 4, 5},
          data: [for (final i in items) [s(i['productName']), '${i['orderedQuantity']} × ${s(i['unitName'])}${n(i['unitPieces']) > 1 ? ' (${n(i['unitPieces'])} Qty / ${s(i['unitName'])})' : ''}', describeQty(n(i['quantityPieces']), (i['casePieces'] as num?)?.toInt()), if (prepared) describeQty(n(i['preparedPieces'] ?? i['quantityPieces']), (i['casePieces'] as num?)?.toInt()), describeQty(n(i['fulfilledPieces']), (i['casePieces'] as num?)?.toInt()), i['unitPrice'] == null ? 'To be confirmed' : money(i['unitPrice']), i['lineTotal'] == null ? '—' : money(i['lineTotal'])]])),
        if (!manage && canDo(ref, 'order:create')) RepAmounts(order: o),
        if (prep) PreparationCard(key: ValueKey('${o['id']}:${o['billingRev']}:${o['preparationStatus']}:${o['discountConfirmed']}:${inv?['id']}'), order: o, onChanged: _refresh) else BillSummary(order: o),
        if (manage && rows(o['editHistory']).isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Edit history', subtitle: 'Changes made before approval. Removed lines are kept here.', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final h in rows(o['editHistory'])) Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${dateText(h['at'], time: true)}${h['by'] != null ? ' · ${h['by']}' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
            for (final e in (h['entries'] as List? ?? const [])) Text('$e', style: const TextStyle(fontSize: 12.5)),
          ])),
        ]))],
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
  int _target(Json i) => n(i['preparedPieces'] ?? i['quantityPieces']);   // delivery follows the prepared quantity once the order is prepared
  late final List<Json> _todo = rows(widget.order['items']).where((i) => _target(i) - n(i['fulfilledPieces']) > 0).toList();
  late final Map<String, TextEditingController> _qty = {for (final i in _todo) '${i['id']}': TextEditingController(text: '${_target(i) - n(i['fulfilledPieces'])}')};
  @override void dispose() { for (final c in _qty.values) { c.dispose(); } super.dispose(); }
  Future<void> _save() async {
    for (final i in _todo) { final q = int.tryParse(_qty['${i['id']}']!.text.trim()) ?? 0, max = _target(i) - n(i['fulfilledPieces']); if (q > max) { setState(() => _error = '${s(i['productName'])}: at most $max pieces are left to deliver.'); return; } }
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
    for (final i in _todo) Padding(padding: const EdgeInsets.only(top: 10), child: TextField(controller: _qty['${i['id']}'], keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: deco('${s(i['productName'])} (${describeQty(_target(i) - n(i['fulfilledPieces']), (i['casePieces'] as num?)?.toInt())} left)'))),
    if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
  ])), actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')), FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(140, 44)), onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Record delivery'))]);
}

// ---------------------------------------------------------------- Shop (customer)
/// "12 Qty / Case" (or "24 Qty / Tray"); empty when the product has no case size on record.
String packLabel(Json p) => (p['casePieces'] is num && (p['casePieces'] as num) > 0) ? '${p['casePieces']} Qty / ${s(p['caseLabel'], 'Case')}' : '';
String fullProductName(Json p) { final k = packLabel(p); return k.isEmpty ? s(p['name']) : '${s(p['name'])} – $k'; }


/// What reached the door comes from the delivery records (deliveryProgress); fulfilledPieces is only what the office released from stock.
int _deliveredOf(Map r) => r['deliveryProgress'] is Map ? n((r['deliveryProgress'] as Map)['deliveredPieces']) : n(r['fulfilledPieces']);
String? _deliveryState(Map r) => r['deliveryProgress'] is Map ? (deliveryStatusLabel[(r['deliveryProgress'] as Map)['status']] ?? '${(r['deliveryProgress'] as Map)['status']}') : null;

Widget _deliveryChip(BuildContext context, WidgetRef ref, Map o) {
  final d = o['deliveryProgress'] as Map, done = n(d['deliveredPieces']), pcs = n(o['pieces']), released = n(o['fulfilledPieces']);
  final text = 'Delivery ${d['deliveryNumber']}: ${_deliveryState(o)} · $done/$pcs pcs delivered${released != done ? ' · $released released from stock' : ''}';
  return canDo(ref, 'delivery:read') ? ActionChip(key: const Key('order-delivery-chip'), label: Text(text), onPressed: () => context.go('/deliveries/${d['deliveryId']}')) : Chip(key: const Key('order-delivery-chip'), label: Text(text));
}
