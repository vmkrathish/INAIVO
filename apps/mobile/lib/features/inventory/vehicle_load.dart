import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../deliveries/delivery_screens.dart' show deliveriesRevProvider, deliveryStatusLabel, deliveryTone;
import 'my_stock_views.dart';

/// What a salesman's vehicle is carrying: the bills on its dispatches, added up per product, less what has been delivered.
/// Read only. It moves no stock: the godown stock left when the bills were dispatched, and each recorded delivery lowers what is left here.
class LoadLine {
  final String name;
  final int? perCase;
  int loaded = 0, delivered = 0;
  LoadLine(this.name, this.perCase);
  int get left => loaded - delivered;
}

class LoadBill {
  final Json shop;
  final Json? mine; // this salesman's own delivery record, when the bill is his
  final String dispatchNumber, salesman;
  int pieces = 0, cases = 0, loose = 0, delivered = 0;
  LoadBill(this.shop, this.mine, this.dispatchNumber, this.salesman);
  bool get done => shop['deliveryStatus'] == 'DELIVERED';
}

class VehicleLoad {
  final List<LoadLine> lines;
  final List<LoadBill> bills;
  final List<String> finished; // dispatch numbers completed today
  VehicleLoad(this.lines, this.bills, this.finished);
  int get billsDone => bills.where((b) => b.done).length;
  int get casesLeft => lines.fold(0, (a, x) => a + splitPieces(x.left, x.perCase).cases);
  int get looseLeft => lines.fold(0, (a, x) => a + splitPieces(x.left, x.perCase).loose);
}

String _today() {
  final d = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

final vehicleLoadProvider = FutureProvider.autoDispose.family<VehicleLoad, String>((ref, vehicleId) async {
  ref.watch(deliveriesRevProvider); // re-read after a delivery is recorded
  final api = ref.watch(apiProvider);
  final today = _today();
  final heads = <String, Json>{};
  for (final q in [{'status': 'OUT_FOR_DELIVERY', 'limit': 50}, {'dateFrom': today, 'dateTo': today, 'limit': 50}]) {
    final r = await api.map('/dispatches', query: q);
    for (final d in rows(r['items'])) {
      if ('${d['vehicleId']}' == vehicleId && d['status'] != 'CANCELLED') heads['${d['id']}'] = d;
    }
  }
  final live = [for (final d in heads.values) if (d['status'] == 'OUT_FOR_DELIVERY') d];
  final finished = [for (final d in heads.values) if (d['status'] == 'COMPLETED') '${d['dispatchNumber']}'];
  if (live.isEmpty) return VehicleLoad(const [], const [], finished);

  final full = await Future.wait([for (final d in live) api.map('/dispatches/${d['id']}')]);
  final mineList = rows((await api.map('/deliveries', query: {'limit': 200}))['items']);
  final mine = <String, Json>{};
  for (final d in mineList) {
    mine.putIfAbsent('${d['invoiceId']}', () => d); // open deliveries are listed first
  }

  final lines = <String, LoadLine>{};
  final bills = <LoadBill>[];
  for (final d in full) {
    final report = (d['report'] as Map?)?.cast<String, dynamic>() ?? {};
    for (final shop in rows(report['shops'])) {
      final own = mine['${shop['invoiceId']}'];
      final bill = LoadBill(shop, own, '${d['dispatchNumber']}', s(d['salesmanName'], ''));
      // part deliveries and door returns: the exact pieces per product come from the delivery record
      Map<String, int>? part;
      if (own != null && (n(own['returnedPieces']) > 0 || (n(own['deliveredPieces']) > 0 && n(own['outstandingPieces']) > 0))) {
        final detail = await api.map('/deliveries/${own['id']}');
        part = {};
        for (final i in rows(detail['items'])) {
          part['${i['productId']}'] = (part['${i['productId']}'] ?? 0) + n(i['deliveredQuantityPieces']).toInt();
        }
      }
      final perProduct = <String, int>{};
      for (final i in [...rows(shop['items']), ...rows(shop['complementaryItems'])]) {
        final id = '${i['productId']}', pieces = n(i['pieces']).toInt();
        final per = i['piecesPerCase'] == null ? null : n(i['piecesPerCase']).toInt();
        final line = lines.putIfAbsent(id, () => LoadLine(s(i['name']), per));
        line.loaded += pieces;
        perProduct[id] = (perProduct[id] ?? 0) + pieces;
        final q = splitPieces(pieces, per);
        bill.pieces += pieces;
        bill.cases += q.cases;
        bill.loose += q.loose;
      }
      perProduct.forEach((id, pieces) {
        var got = part == null ? (bill.done ? pieces : 0) : (part[id] ?? 0);
        if (got > pieces) got = pieces;
        lines[id]!.delivered += got;
        bill.delivered += got;
      });
      bills.add(bill);
    }
  }
  final sorted = lines.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return VehicleLoad(sorted, bills, finished);
});

String _cs(int cases) => caseCountText(cases);

/// Cases on one line and loose pieces on the next. A product with no case size shows pieces only.
class _Qty extends StatelessWidget {
  final String label;
  final int pieces;
  final int? perCase;
  final bool strong;
  const _Qty(this.label, this.pieces, this.perCase, {this.strong = false});
  @override
  Widget build(BuildContext context) {
    final q = splitPieces(pieces, perCase);
    final color = strong ? InaivoColors.forest : InaivoColors.ink;
    final style = TextStyle(fontWeight: strong ? FontWeight.w800 : FontWeight.w600, color: color, fontSize: 13.5);
    return Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5)),
      if (perCase != null && perCase! > 0) Text(_cs(q.cases), style: style),
      Text(piecesText(q.loose), style: style),
    ]));
  }
}

class _Tile extends StatelessWidget {
  final String label, value;
  const _Tile(this.label, this.value);
  @override
  Widget build(BuildContext context) => Expanded(child: Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: InaivoColors.line)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: InaivoColors.forest)),
      Text(label, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
    ]),
  ));
}

class VehicleLoadView extends ConsumerWidget {
  final String vehicleId;
  const VehicleLoadView({super.key, required this.vehicleId});
  @override
  Widget build(BuildContext context, WidgetRef ref) => AsyncView<VehicleLoad>(
    value: ref.watch(vehicleLoadProvider(vehicleId)),
    onRetry: () => ref.invalidate(vehicleLoadProvider(vehicleId)),
    builder: (load) {
      final done = [
        for (final number in load.finished) InfoBanner(tone: Tone.good, margin: const EdgeInsets.only(bottom: 12), text: 'Dispatch $number is finished.'),
      ];
      if (load.bills.isEmpty) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ...done,
          const SectionCard(title: 'Bills on vehicle', child: Text('No bills are out for delivery on this vehicle. They appear here when the office sends them out.')),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ...done,
        Row(children: [
          _Tile('Bills delivered', '${load.billsDone} of ${load.bills.length}'),
          const SizedBox(width: 8),
          _Tile('Cases left', '${load.casesLeft}'),
          const SizedBox(width: 8),
          _Tile('Loose pieces left', '${load.looseLeft}'),
        ]),
        const SizedBox(height: 14),
        SectionCard(title: 'Products on vehicle', subtitle: 'All bills added together', child: Column(children: [
          for (final (i, x) in load.lines.indexed) ...[
            if (i > 0) const Divider(height: 18),
            Align(alignment: Alignment.centerLeft, child: Text(x.name, style: const TextStyle(fontWeight: FontWeight.w700))),
            const SizedBox(height: 4),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Qty('Loaded', x.loaded, x.perCase),
              _Qty('Delivered', x.delivered, x.perCase),
              _Qty('Left', x.left, x.perCase, strong: true),
            ]),
          ],
        ])),
        const SizedBox(height: 14),
        SectionCard(title: 'Bills to deliver', subtitle: 'Tap a bill to mark it delivered and enter the money', child: Column(children: [
          for (final (i, b) in load.bills.indexed) ...[
            if (i > 0) const Divider(height: 1),
            _BillRow(b, onDone: () => ref.invalidate(vehicleLoadProvider(vehicleId))),
          ],
        ])),
      ]);
    },
  );
}

class _BillRow extends StatelessWidget {
  final LoadBill b;
  final VoidCallback onDone;
  const _BillRow(this.b, {required this.onDone});
  @override
  Widget build(BuildContext context) {
    final own = b.mine;
    final status = b.done ? 'DELIVERED' : '${own?['status'] ?? 'OUT_FOR_DELIVERY'}';
    final size = [if (b.cases > 0) _cs(b.cases), if (b.loose > 0) piecesText(b.loose)].join(' + ');
    return InkWell(
      key: ValueKey('load-bill-${b.shop['invoiceId']}'),
      onTap: own == null ? null : () async {
        await context.push('/deliveries/${own['id']}');
        onDone();
      },
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(b.shop['shopName']), style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('${s(b.shop['invoiceNumber'])} · ${money(b.shop['total'])}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          Text(size, style: const TextStyle(fontSize: 12.5)),
          if (own == null && b.salesman.isNotEmpty) Text('Delivery by ${b.salesman}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        ])),
        const SizedBox(width: 8),
        StatusChip(deliveryStatusLabel[status] ?? titleCase(status), tone: deliveryTone(status)),
        if (own != null) const Icon(Icons.chevron_right, color: InaivoColors.inkMuted),
      ])),
    );
  }
}

/// Bills this salesman delivered, newest first. In movement history each shows the pieces that left the vehicle; in my sales, the money.
class DeliveredList extends ConsumerWidget {
  final bool movements;
  const DeliveredList({super.key, required this.movements});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rev = ref.watch(deliveriesRevProvider);
    return SectionCard(
      title: movements ? 'Delivered to shops' : 'Bills delivered',
      subtitle: movements ? 'Goods that left your vehicle, newest first' : 'What you delivered and what is paid',
      child: PagedList(
        key: ValueKey('delivered-$movements-$rev'),
        path: '/deliveries',
        query: const {'stage': 'delivered'},
        emptyTitle: 'Nothing delivered yet',
        empty: const QuietEmpty('Nothing delivered yet'),
        itemBuilder: (c, d) {
          num amt(Object? v) => num.tryParse('${v ?? ''}') ?? 0; // amounts arrive as text with paise
          final paid = amt(d['paidTotal']), waiting = amt(d['collectedPending']), total = amt(d['invoiceTotal']);
          final pending = total - paid - waiting;
          if (!movements) return _SoldBill(d, total: total, collected: paid + waiting, pending: pending > 0 ? pending : 0);
          return RecordCard(
            title: s(d['shopName']),
            subtitle: '${s(d['invoiceNumber'], '')} · ${dateText(d['deliveredAt'] ?? d['closedAt'], time: true)}',
            trailing: Text('-${mixedText(d['deliveredCases'], d['deliveredLoosePieces'], d['deliveredPieces'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
            onTap: () => context.push('/deliveries/${d['id']}'),
          );
        },
      ),
    );
  }
}

/// A delivered bill in My sales: shop on top, then Bill, Collected and Pending side by side, each in its own colour.
class _SoldBill extends StatelessWidget {
  final Map<String, dynamic> d;
  final num total, collected, pending;
  const _SoldBill(this.d, {required this.total, required this.collected, required this.pending});

  Widget _amount(String label, num value, Color color) => Expanded(child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(10)),
        child: Column(children: [
          Text(label, style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)),
          FittedBox(fit: BoxFit.scaleDown, child: Text(money(value.toStringAsFixed(2)), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: color))),
        ]),
      ));

  @override
  Widget build(BuildContext context) {
    final extra = collected - total;
    return Card(
      key: ValueKey('sold-${d['id']}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/deliveries/${d['id']}'),
        child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(s(d['shopName']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
            const SizedBox(width: 8),
            StatusChip(pending > 0 ? (collected > 0 ? 'Part paid' : 'Not paid') : 'Paid', tone: pending > 0 ? Tone.bad : Tone.good),
          ]),
          Text('${s(d['invoiceNumber'], '')} · ${dateText(d['deliveredAt'] ?? d['closedAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          const SizedBox(height: 10),
          Row(children: [
            _amount('Bill', total, Theme.of(context).colorScheme.onSurface),
            const SizedBox(width: 8),
            _amount('Collected', collected, Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            _amount('Pending', pending, pending > 0 ? InaivoColors.brick : InaivoColors.inkMuted),
          ]),
          if (extra > 0) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${money(extra.toStringAsFixed(2))} extra: for old bills or credit', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        ])),
      ),
    );
  }
}
