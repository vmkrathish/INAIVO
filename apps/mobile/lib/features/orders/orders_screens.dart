import 'package:flutter/material.dart';
import '../../data/auth_repository.dart';
import '../share/document_share.dart';
import '../common/location_name.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../deliveries/delivery_screens.dart' show deliveryStatusLabel;
import '../inventory/vehicle_sheets.dart' show SheetButtons;
import 'delivery_bill.dart';
import 'order_filters.dart';
import 'order_prep.dart';
import 'record_delivery.dart';

const _typeLabel = {'CUSTOMER_ORDER': 'Customer order', 'FIELD_SALE': 'Field sale'};
const _staffTabs = <(String?, String)>[(null, 'All'), ('SUBMITTED', 'Pending approval'), ('CONFIRMED', 'Approved'), ('ISSUED', 'Invoiced'), ('PARTIALLY_DELIVERED', 'Part delivered'), ('DELIVERED', 'Delivered'), ('CANCELLED', 'Cancelled'), ('REJECTED', 'Rejected')];
const _orderTabs = <(String?, String)>[(null, 'All'), ('SUBMITTED', 'Submitted'), ('CONFIRMED', 'Confirmed'), ('INVOICED', 'Invoiced'), ('PARTIALLY_DELIVERED', 'Part delivered'), ('DELIVERED', 'Delivered'), ('CANCELLED', 'Cancelled'), ('REJECTED', 'Rejected')];

final orderProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) => ref.watch(apiProvider).map('/orders/$id'));

const _orderColsRep = [TableCol('Shop', flex: 3), TableCol('Order', flex: 3), TableCol('Date', flex: 2), TableCol('Cases', flex: 2), TableCol('Invoice', flex: 3), TableCol('Status', flex: 2)];   // a salesman's own history: no money
const _orderCols = [TableCol('Order', flex: 3), TableCol('Shop', flex: 3), TableCol('Date', flex: 2), TableCol('Cases', flex: 2), TableCol('Invoice', flex: 3), TableCol('Total', flex: 2, right: true), TableCol('Status', flex: 2)];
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
  String _view = 'orders'; String? _status, _resStatus; String _search = ''; OrderFilterMap _filters = {};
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
              void open() => context.go('/orders/${r['id']}');
              // The list stays short: everything else (items, phone, route, who approved, payment, delivery) is inside the order.
              final shop = s(r['shopName'], 'Unnamed shop'), type = _typeLabel[r['orderType']] ?? titleCase(r['orderType'] as String?), date = dateText(r['orderDate']);
              final cases = mixedText(r['cases'], r['loosePieces'], r['pieces']), invoice = r['invoiceNumber'] == null ? null : '${r['invoiceNumber']}';
              final total = rep ? null : money(r['payableAmount'] ?? r['finalAmount'] ?? r['grandTotal']);
              // Released from stock is not the same as delivered: while a delivery record is still open, the card shows where the delivery is.
              final progress = r['deliveryProgress'] is Map ? '${(r['deliveryProgress'] as Map)['status']}' : null;
              final status = progress != null && progress != 'DELIVERED' && const ['DELIVERED', 'PARTIALLY_DELIVERED'].contains(r['status']) ? StatusChip(_deliveryState(r)!, tone: Tone.wait) : chip(r['status'] as String?);
              final number = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [Text(s(r['orderNumber']), style: const TextStyle(fontWeight: FontWeight.w700)), Text(type, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))]);
              final name = Text(shop, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600));
              return AdaptiveRow(columns: cols, onTap: open,
                cells: [if (rep) name, number, if (!rep) name, Text(date), Text(cases), Text(invoice ?? '—'), if (total != null) Text(total, style: const TextStyle(fontWeight: FontWeight.w700)), status],
                narrow: _OrderCard(key: Key('order-card-${r['id']}'), number: s(r['orderNumber']), shop: shop, type: type, date: date, cases: cases, invoice: invoice, total: total, status: status, onTap: open));
            }),
        ] else ...[
          ChoiceRow(options: const [(null, 'All'), ('ACTIVE', 'Active'), ('CONSUMED', 'Delivered'), ('RELEASED', 'Released')], value: _resStatus, onChanged: (v) => setState(() => _resStatus = v)), const SizedBox(height: 14),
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
            if (manage && open) actionButton('Record delivery', !invoiced ? null : () async { final ok = await Navigator.of(context, rootNavigator: true).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => RecordDeliveryPage(order: o))); if (ok == true && mounted) _refresh(); }, icon: Icons.local_shipping_outlined, primary: true),
            if (flow && manage && st == 'SUBMITTED' && o['orderType'] == 'CUSTOMER_ORDER') actionButton('Reject order', () => rejectOrder(context, ref, o, _refresh), icon: Icons.block, danger: true),
            if (manage && !flow && const ['CONFIRMED', 'PARTIALLY_DELIVERED', 'DELIVERED'].contains(st) && inv == null && canDo(ref, 'invoice:manage')) actionButton('Create invoice', _invoice, icon: Icons.description_outlined, busy: _busy == 'invoice'),
            if (!manage && delivered && o['orderType'] == 'CUSTOMER_ORDER' && canDo(ref, 'return:request')) actionButton('Request return', () => context.go('/returns?order=${o['id']}'), icon: Icons.undo),
            if (canCancel) actionButton('Cancel order', () => _cancel(o, manage), icon: Icons.block, danger: true),
          ]),
          if (manage && open && !invoiced) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Issue the invoice first to record delivery.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        ])),
        if (manage && o['lockedAt'] != null && st != 'CANCELLED') ...[const SizedBox(height: 16), ApprovedOrderCard(key: ValueKey('approved-${o['id']}-${inv?['id']}'), order: o, onChanged: _refresh)],
        const SizedBox(height: 16),
        SectionCard(title: 'Items', icon: Icons.inventory_2_outlined, accent: InaivoColors.forest, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final i in items) _ItemRow(item: i, prepared: prepared, released: o['deliveryProgress'] is Map,
            events: manage ? [for (final e in rows(o['reservationEvents'])) if (e['productName'] == i['productName']) e] : const [])])),
        if (deliveredLines(o).isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Delivery bill', subtitle: 'Products handed over, with date and who recorded it.', icon: Icons.receipt_long_outlined, accent: const Color(0xFF3C5A78), child: SheetButtons(fileName: 'Delivery-${o['orderNumber']}.pdf',
            customer: !const {'ADMIN', 'OFFICE_STAFF'}.contains(ref.read(authUserProvider)?.role) ? null :   // the order view gives the shop's number to the office only
            (company) => ShareTarget(phone: o['customerPhone'] as String?, kind: 'delivery bill', company: company), buildWith: (agency) async => buildDeliveryBill(o, agency: agency,
            bill: inv != null && canDo(ref, 'invoice:read') ? await ref.read(apiProvider).map('/invoices/${inv['id']}') : null)))],
        if (!manage && canDo(ref, 'order:create')) RepAmounts(order: o),
        if (prep) PreparationCard(key: ValueKey('${o['id']}:${o['billingRev']}:${o['preparationStatus']}:${o['discountConfirmed']}:${inv?['id']}'), order: o, onChanged: _refresh) else BillSummary(order: o),
        if (manage && rows(o['editHistory']).isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Edit history', subtitle: 'Changes made before approval. Removed lines are kept here.', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final h in rows(o['editHistory'])) Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${dateText(h['at'], time: true)}${h['by'] != null ? ' · ${h['by']}' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
            for (final e in (h['entries'] as List? ?? const [])) Text('$e', style: const TextStyle(fontSize: 12.5)),
          ])),
        ]))],
        if (rows(o['fulfilments']).isNotEmpty) ...[const SizedBox(height: 16), SectionCard(title: 'Deliveries', icon: Icons.local_shipping_outlined, accent: const Color(0xFF5B4B9A), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (x, f) in rows(o['fulfilments']).indexed) _HistoryRow(first: x == 0, tag: const Tag('Delivered', InaivoColors.forest, icon: Icons.check),
            title: 'From ${s(f['sourceLocation'], titleCase(f['sourceType'] as String?))}', note: '${dateText(f['createdAt'], time: true)} · ${s(f['createdByName'])}'),
        ]))],
      ]));
  });
}

/// One line of an order's history: what happened (coloured), to what, when and by whom, with the quantity on the right.
class _HistoryRow extends StatelessWidget {
  final bool first; final Widget tag; final String title, note;
  const _HistoryRow({required this.first, required this.tag, required this.title, required this.note});
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(vertical: 9), decoration: BoxDecoration(border: first ? null : const Border(top: BorderSide(color: InaivoColors.line))), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    SizedBox(width: 104, child: Align(alignment: Alignment.topLeft, child: tag)), const SizedBox(width: 8),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)), Text(note, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))])),
  ]));
}

/// One order in a narrow list: number, shop, kind of order, date, cases and invoice. Tap for the rest.
class _OrderCard extends StatelessWidget {
  final String number, shop, type, date, cases; final String? invoice, total; final Widget status; final VoidCallback onTap;
  const _OrderCard({super.key, required this.number, required this.shop, required this.type, required this.date, required this.cases, required this.invoice, required this.total, required this.status, required this.onTap});

  Widget _fact(IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 15, color: InaivoColors.forest), const SizedBox(width: 5), Flexible(child: Text(text, style: const TextStyle(fontSize: 13)))]);

  @override
  Widget build(BuildContext context) => Card(margin: EdgeInsets.zero, child: InkWell(borderRadius: BorderRadius.circular(12), onTap: onTap, child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(crossAxisAlignment: CrossAxisAlignment.center, children: [Expanded(child: Text(number, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: InaivoColors.forest))), const SizedBox(width: 8), status]),
    const SizedBox(height: 4),
    Text(shop, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: InaivoColors.ink)),
    Text(type, style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
    const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Divider(height: 1, color: InaivoColors.line)),
    Wrap(spacing: 16, runSpacing: 6, children: [_fact(Icons.event_outlined, date), _fact(Icons.inventory_2_outlined, cases)]),
    if (invoice != null || total != null) Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
      Expanded(child: invoice == null ? const SizedBox.shrink() : _fact(Icons.description_outlined, invoice!)),
      if (total != null) Text(total!, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
    ])),
  ]))));
}

/// One ordered product on the order page: quantities in cases, then the amount.
class _ItemRow extends StatelessWidget {
  final Json item; final bool prepared, released;
  /// When stock was kept, released or delivered for this line (staff only), oldest first.
  final List<Json> events;
  const _ItemRow({required this.item, required this.prepared, required this.released, this.events = const []});

  Widget _event(Json e, int? per) {
    final (label, icon, color) = switch (e['event']) { 'RESERVED' => ('Kept', Icons.lock_outline, const Color(0xFFB45309)), 'RELEASED' => ('Released', Icons.lock_open_outlined, const Color(0xFF3C5A78)), _ => ('Delivered', Icons.check, InaivoColors.forest) };
    return Padding(key: ValueKey('event-${e['id']}'), padding: const EdgeInsets.only(top: 3), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 14, color: color), const SizedBox(width: 6),
      Expanded(child: Text('$label ${describeQty(n(e['pieces']), per)} · ${dateText(e['createdAt'], time: true)} · ${s(e['createdByName'])}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color))),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final i = item, per = (i['casePieces'] as num?)?.toInt();
    return Container(margin: const EdgeInsets.only(bottom: 8), decoration: BoxDecoration(color: Colors.white, border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5))), const SizedBox(width: 8),
          Text(i['lineTotal'] == null ? 'Price to be confirmed' : money(i['lineTotal']), style: const TextStyle(fontWeight: FontWeight.w800, color: InaivoColors.forest))])),
        Container(color: const Color(0xFFF5F7F1), padding: const EdgeInsets.fromLTRB(12, 8, 12, 8), child: FactGrid(maxColumns: 3, narrowColumns: 3, [
          ('Ordered', describeQty(n(i['quantityPieces']), per), null),
          if (prepared) ('Prepared', describeQty(n(i['preparedPieces'] ?? i['quantityPieces']), per), const Color(0xFFB45309)),
          (released ? 'Released' : 'Delivered', describeQty(n(i['fulfilledPieces']), per), n(i['fulfilledPieces']) > 0 ? InaivoColors.forest : InaivoColors.inkMuted),
        ])),
        if (events.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(12, 5, 12, 8), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final e in events) _event(e, per)])),
      ]));
  }
}

// ---------------------------------------------------------------- Shop (customer)
/// "12 Qty / Case" (or "24 Qty / Tray"); empty when the product has no case size on record.
String packLabel(Json p) => (p['casePieces'] is num && (p['casePieces'] as num) > 0) ? '${p['casePieces']} Qty / ${s(p['caseLabel'], 'Case')}' : '';
String fullProductName(Json p) { final k = packLabel(p); return k.isEmpty ? s(p['name']) : '${s(p['name'])} – $k'; }


/// What reached the door comes from the delivery records (deliveryProgress); fulfilledPieces is only what the office released from stock.
String? _deliveryState(Map r) => r['deliveryProgress'] is Map ? (deliveryStatusLabel[(r['deliveryProgress'] as Map)['status']] ?? '${(r['deliveryProgress'] as Map)['status']}') : null;

Widget _deliveryChip(BuildContext context, WidgetRef ref, Map o) {
  final d = o['deliveryProgress'] as Map, done = n(d['deliveredPieces']), pcs = n(o['pieces']), released = n(o['fulfilledPieces']);
  final text = 'Delivery ${d['deliveryNumber']}: ${_deliveryState(o)} · $done/$pcs pcs delivered${released != done ? ' · $released released from stock' : ''}';
  return canDo(ref, 'delivery:read') ? ActionChip(key: const Key('order-delivery-chip'), label: Text(text), onPressed: () => context.go('/deliveries/${d['deliveryId']}')) : Chip(key: const Key('order-delivery-chip'), label: Text(text));
}
