import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/live_providers.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/location_name.dart';
import 'load_rounds.dart';
import 'vehicle_day_data.dart';
import 'vehicle_sheets.dart';
import '../reports/report_qty.dart';
import 'stock_screens.dart';

/// The load page with the vehicle already chosen; for unloading, what is left on it is filled in there.
String loadPagePath(Object? vehicleId, String direction) => '/inventory/loads/new?vehicle=$vehicleId&direction=$direction';

String _way(Json r) => r['direction'] == 'UNLOAD' ? 'Unload' : 'Load';

Widget _badge(Json r) {
  final way = wayLook(r['direction'] == 'UNLOAD');
  return Container(width: 48, height: 48, decoration: BoxDecoration(color: way.tint, borderRadius: BorderRadius.circular(12)),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(way.icon, color: way.ink, size: 22), Text(way.word, style: TextStyle(color: way.ink, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: .4))]));
}

/// Loading and unloading are told apart by colour, arrow and word everywhere.
({Color ink, Color tint, IconData icon, String word}) wayLook(bool unload) => unload
    ? (ink: const Color(0xFFB45309), tint: const Color(0xFFFDF0DF), icon: Icons.south_rounded, word: 'UNLOAD')
    : (ink: const Color(0xFF1D5FA8), tint: const Color(0xFFE6F0FB), icon: Icons.north_rounded, word: 'LOAD');

bool _canUnload(Json r) => r['direction'] != 'UNLOAD' && r['status'] == 'APPROVED' && r['vehicleId'] != null;

/// Cases and loose pieces of one request, each product by its own case size (the list itself carries pieces only).
final loadCasesProvider = FutureProvider.autoDispose.family<String, String>((ref, id) async {
  var cases = 0, loose = 0;
  for (final i in rows((await ref.watch(apiProvider).map('/inventory/loads/$id'))['items'])) {
    final per = n(i['piecesPerCase']), t = n(i['totalPieces']);
    if (per > 0) { cases += t ~/ per; loose += t % per; } else { loose += t; }
  }
  return reportCasesText(cases, loose);
});

/// One loading or unloading request in the list.
class LoadRequestCard extends ConsumerWidget {
  final Json r;
  const LoadRequestCard(this.r, {super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = n(r['itemCount']);
    final quantity = r['cases'] != null ? reportCasesText(n(r['cases']), n(r['loosePieces'])) : ref.watch(loadCasesProvider('${r['id']}')).valueOrNull ?? '…';
    return Padding(padding: const EdgeInsets.only(bottom: 10), child: Material(color: Colors.white, borderRadius: BorderRadius.circular(14), child: InkWell(
      key: ValueKey('load-${r['id']}'), borderRadius: BorderRadius.circular(14), onTap: () => context.go('/inventory/loads/${r['id']}'),
      child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: wayLook(r['direction'] == 'UNLOAD').ink.withValues(alpha: .45), width: 1.4)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            _badge(r), const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${s(r['loadNumber'], 'Load')} · ${_way(r)}', style: const TextStyle(fontWeight: FontWeight.w800)),
              Text('${s(r['vehicleName'])} · ${s(r['salesmanName'])}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
            ])),
            chip(r['status'] as String?),
          ]),
          const SizedBox(height: 10),
          Text(quantity, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: wayLook(r['direction'] == 'UNLOAD').ink)),
          Text('$products ${products == 1 ? 'product' : 'products'} · ${dateText(r['loadDate'])} · by ${s(r['createdByName'])}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          if (_canUnload(r) && canDo(ref, 'inventory:write')) Align(alignment: Alignment.centerRight, child: TextButton.icon(key: ValueKey('unload-${r['id']}'),
              onPressed: () => context.go(loadPagePath(r['vehicleId'], 'UNLOAD')), icon: const Icon(Icons.download_outlined), label: const Text('Unload this vehicle'))),
        ])))));
  }
}

/// The quantity of one request in the list.
String _listQty(WidgetRef ref, Json r) => r['cases'] != null ? reportCasesText(n(r['cases']), n(r['loosePieces'])) : ref.watch(loadCasesProvider('${r['id']}')).valueOrNull ?? '…';

/// One vehicle trip that was loaded more than once: the full quantity on top and every round kept below it, always visible.
class LoadTripCard extends ConsumerWidget {
  final Json r;
  const LoadTripCard(this.r, {super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rounds = rows(r['rounds']), approved = [for (final x in rounds) if (x['status'] == 'APPROVED') x];
    final waiting = rounds.where((x) => x['status'] == 'PENDING').length;
    final known = approved.every((x) => x['cases'] != null);
    var cases = 0, loose = 0;
    if (known) { for (final x in approved) { cases += n(x['cases']); loose += n(x['loosePieces']); } }
    var index = 0;
    return Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: wayLook(false).ink.withValues(alpha: .45), width: 1.4)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _badge(r), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${s(r['vehicleName'])} · ${s(r['salesmanName'])}', style: const TextStyle(fontWeight: FontWeight.w800)),
            Text('Loading · ${dateText(r['loadDate'])}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          ])),
        ]),
        const SizedBox(height: 10),
        if (known) Text(reportCasesText(cases, loose), key: const Key('trip-total'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: wayLook(false).ink)),
        Text('On this vehicle from ${rounds.length} loadings${waiting > 0 ? ' · $waiting waiting for approval' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        const SizedBox(height: 4),
        for (final x in rounds) InkWell(key: ValueKey('load-${x['id']}'), onTap: () => context.go('/inventory/loads/${x['id']}'),
          child: Container(padding: const EdgeInsets.symmetric(vertical: 8), decoration: const BoxDecoration(border: Border(top: BorderSide(color: InaivoColors.line))),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${roundName(index++)} · ${_listQty(ref, x)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('${s(x['loadNumber'])} · ${x['approvedAt'] == null ? dateText(x['loadDate']) : dateText(x['approvedAt'], time: true)} · by ${s(x['createdByName'])}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
              ])),
              const SizedBox(width: 8),
              chip(x['status'] as String?),
            ]))),
        if (approved.isNotEmpty && _canUnload(approved.last) && canDo(ref, 'inventory:write')) Align(alignment: Alignment.centerRight, child: TextButton.icon(
            onPressed: () => context.go(loadPagePath(approved.last['vehicleId'], 'UNLOAD')), icon: const Icon(Icons.download_outlined), label: const Text('Unload this vehicle'))),
      ]));
  }
}

/// On the page of one loading: everything loaded for that trip, when there was more than one loading.
class _FullLoad extends StatelessWidget {
  final List<Json> rounds; final String currentId;
  const _FullLoad(this.rounds, {required this.currentId});
  @override
  Widget build(BuildContext context) {
    final products = tripProducts(rounds), total = tripTotal([for (final p in products) (p.total, p.per)]);
    return SectionCard(title: 'Full load on this vehicle · ${dateText(rounds.first['loadDate'])}', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(reportCasesText(total.cases, total.loose), key: const Key('full-total'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22, color: InaivoColors.forest)),
      Text('${products.length} ${products.length == 1 ? 'product' : 'products'} · ${rounds.length} loadings', style: const TextStyle(color: InaivoColors.inkMuted)),
      const SizedBox(height: 8),
      for (var k = 0; k < rounds.length; k++) Builder(builder: (context) {
        final r = rounds[k], q = tripTotal([for (final i in rows(r['items'])) (n(i['totalPieces']), n(i['piecesPerCase']))]);
        final here = '${r['id']}' == currentId;
        return InkWell(onTap: here ? null : () => context.go('/inventory/loads/${r['id']}'), child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
          Icon(k == 0 ? Icons.local_shipping_outlined : Icons.add_circle_outline, size: 18, color: InaivoColors.forest), const SizedBox(width: 8),
          Expanded(child: Text('${roundName(k)} · ${s(r['loadNumber'])}${here ? ' (this page)' : ''}${r['approvedAt'] == null ? '' : ' · ${dateText(r['approvedAt'], time: true)}'}', style: const TextStyle(fontSize: 13))),
          const SizedBox(width: 8),
          Text(reportCasesText(q.cases, q.loose), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        ])));
      }),
      const Divider(height: 20),
      for (final p in products) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (p.pieces.skip(1).any((x) => x > 0)) Text([for (var k = 0; k < rounds.length; k++) if (p.pieces[k] > 0) '${roundName(k)}: ${reportQtyText(p.pieces[k], p.per)}'].join(' · '),
              style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
        ])),
        const SizedBox(width: 10),
        Flexible(child: Text(reportQtyText(p.total, p.per), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, color: InaivoColors.forest))),
      ])),
    ]));
  }
}

class LoadDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const LoadDetailScreen({super.key, required this.id});
  @override ConsumerState<LoadDetailScreen> createState() => _LoadDetailState();
}

class _LoadDetailState extends ConsumerState<LoadDetailScreen> with PullRefresh {
  late Future<Json> _f = _load(); Json? _last;
  Future<Json> _load() async {
    final d = await ref.read(apiProvider).map('/inventory/loads/${widget.id}');
    try { _rounds = await fetchTrip(ref.read(apiProvider), d); } catch (_) { _rounds = [d]; /* the sheet reads them again and says if it cannot */ }
    return _last = d;
  }
  List<Json> _rounds = const [];
  @override Future<void> onPullRefresh() async { final d = await _load(); if (mounted) setState(() { _f = SynchronousFuture(d); }); }

  Widget _fact(IconData icon, String label, String value) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: InaivoColors.forest), const SizedBox(width: 10),
        SizedBox(width: 92, child: Text(label, style: const TextStyle(color: InaivoColors.inkMuted))),
        Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]));

  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(future: _f, initialData: _last, builder: (c, snap) {
        if (snap.hasError) return PageScaffold(title: 'Load', child: ErrorPanel(snap.error!, onRetry: () => setState(() { _f = _load(); })));
        if (!snap.hasData) return const PageScaffold(title: 'Load', child: LoadingPanel());
        final d = snap.data!, items = rows(d['items']), write = canDo(ref, 'inventory:write');
        var cases = 0, loose = 0;
        for (final i in items) { final per = n(i['piecesPerCase']), t = n(i['totalPieces']); if (per > 0) { cases += t ~/ per; loose += t % per; } else { loose += t; } }
        return PageScaffold(title: '${s(d['loadNumber'], 'Load')} · ${_way(d)}', subtitle: '${s(d['vehicleName'])} · ${dateText(d['loadDate'])}',
          actions: [TextButton.icon(onPressed: () => context.go('/inventory/vehicles'), icon: const Icon(Icons.arrow_back), label: const Text('Vehicles & loading'))],
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_rounds.length > 1) ...[_FullLoad(_rounds, currentId: widget.id), const SizedBox(height: 16)],
            SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                _badge(d), const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(reportCasesText(cases, loose), key: const Key('load-total'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19, color: InaivoColors.forest)),
                  Text('${items.length} ${items.length == 1 ? 'product' : 'products'}', style: const TextStyle(color: InaivoColors.inkMuted)),
                ])),
                chip(d['status'] as String?),
              ]),
              const Divider(height: 22),
              _fact(Icons.local_shipping_outlined, 'Vehicle', '${s(d['vehicleName'])} · ${s(d['registrationNumber'])}'),
              _fact(Icons.person_outline, 'Salesman', s(d['salesmanName'])),
              _fact(Icons.warehouse_outlined, 'Godown', locationLabel(d['godown'])),
              _fact(Icons.edit_outlined, 'Created by', s(d['createdByName'])),
              if (d['approvedByName'] != null) _fact(Icons.verified_outlined, 'Decided by', '${d['approvedByName']} · ${dateText(d['approvedAt'], time: true)}'),
              if (d['rejectionReason'] != null) _fact(Icons.info_outline, 'Reason', s(d['rejectionReason'])),
              if (d['notes'] != null) _fact(Icons.notes, 'Notes', s(d['notes'])),
              if (d['status'] == 'PENDING' && canDo(ref, 'inventory:approve')) Padding(padding: const EdgeInsets.only(top: 12),
                  child: decisionButtons(context, ref, '/inventory/loads/${widget.id}/decision', noun: 'load', effect: 'Approving moves this stock ${d['direction'] == 'UNLOAD' ? 'from the vehicle into the godown' : 'from the godown onto the vehicle'} now. It cannot be undone.', onDone: () => setState(() { _f = _load(); }))),
            ])),
            const SizedBox(height: 16),
            SectionCard(title: _rounds.length > 1 ? 'Added in this loading' : 'Products', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var k = 0; k < items.length; k++) ...[
                if (k > 0) const Divider(height: 1),
                Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(children: [
                  CircleAvatar(radius: 14, backgroundColor: InaivoColors.forestTint, child: Text('${k + 1}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: InaivoColors.forest))),
                  const SizedBox(width: 10),
                  Expanded(child: Text(s(items[k]['productName']), style: const TextStyle(fontWeight: FontWeight.w700))),
                  const SizedBox(width: 10),
                  Flexible(child: Text(reportQtyText(n(items[k]['totalPieces']), (items[k]['piecesPerCase'] as num?)?.toInt()), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, color: InaivoColors.forest))),
                ])),
              ],
            ])),
            const SizedBox(height: 16),
            SheetButtons(fileName: '${s(d['loadNumber'], 'load')}.pdf', build: (agency) async {
              final api = ref.read(apiProvider), trip = await fetchTrip(api, d), prices = await casePrices(api);
              return trip.length > 1 ? buildTripSheet(trip, prices, agency: agency) : buildLoadSheet(d, prices, agency: agency);
            }),
            if (d['direction'] == 'UNLOAD' && d['vehicleId'] != null && canDo(ref, 'closing:review')) ...[
              const SizedBox(height: 10),
              FilledButton.tonalIcon(key: const Key('day-summary'), style: FilledButton.styleFrom(minimumSize: const Size(0, 46)), icon: const Icon(Icons.calculate_outlined), label: const Text('Taken vs returned (value)'),
                  onPressed: () => context.go('/closing/vehicle-day?vehicle=${d['vehicleId']}')),
            ],
            if (write && d['vehicleId'] != null) ...[
              const SizedBox(height: 16),
              if (_canUnload(d)) ...[
                FilledButton.icon(key: const Key('unload-vehicle'), style: FilledButton.styleFrom(minimumSize: const Size(0, 48)), icon: const Icon(Icons.download_outlined), label: const Text('Unload this vehicle'),
                    onPressed: () => context.go(loadPagePath(d['vehicleId'], 'UNLOAD'))),
                const Padding(padding: EdgeInsets.only(top: 4, bottom: 8), child: Text('Opens with everything now left on the vehicle filled in.', textAlign: TextAlign.center, style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
              ],
              Material(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(16), child: InkWell(key: const Key('load-vehicle'), borderRadius: BorderRadius.circular(16),
                onTap: () => context.go(loadPagePath(d['vehicleId'], 'LOAD')),
                child: Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: InaivoColors.forest, width: 1.4)),
                  child: const Row(children: [
                    CircleAvatar(radius: 22, backgroundColor: InaivoColors.forest, child: Icon(Icons.add, color: Colors.white)),
                    SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Load extra stock', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: InaivoColors.forest)),
                      Text('See what is on this vehicle and add more', style: TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
                    ])),
                    Icon(Icons.chevron_right, color: InaivoColors.forest),
                  ])))),
            ],
          ]),
        );
      });
}
