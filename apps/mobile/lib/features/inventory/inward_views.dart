import 'package:flutter/material.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../common/qty.dart';
import '../dashboard/dash_kit.dart' show DashTone;

/// How one inward looks in the list and on its own page. Quantities are cases first, then loose pieces.
({DashTone tone, IconData icon, String title, String body}) inwardState(String? status) => switch (status) {
  'APPROVED' => (tone: DashTone.green, icon: Icons.check_circle, title: 'Added to godown stock', body: 'This inward is approved. It cannot be changed.'),
  'REJECTED' => (tone: DashTone.red, icon: Icons.cancel, title: 'Rejected', body: 'Nothing was added to the godown stock.'),
  _ => (tone: DashTone.amber, icon: Icons.hourglass_top, title: 'Waiting for approval', body: 'Stock is added only after an administrator approves it.'),
};

class _Pill extends StatelessWidget {
  final IconData icon; final String text; final DashTone tone;
  const _Pill(this.icon, this.text, this.tone);
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: tone.bg, borderRadius: BorderRadius.circular(99)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 14, color: tone.fg), const SizedBox(width: 5), Flexible(child: Text(text, style: TextStyle(color: tone.fg, fontSize: 12.5, fontWeight: FontWeight.w700)))]));
}

class InwardListCard extends StatelessWidget {
  final Json r; final VoidCallback onTap;
  const InwardListCard(this.r, {super.key, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final state = inwardState(r['status'] as String?), t = state.tone;
    final cases = n(r['cases']), loose = n(r['loosePieces']);
    return Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(width: 42, height: 42, decoration: BoxDecoration(color: t.iconBg, borderRadius: BorderRadius.circular(12)), child: Icon(state.icon, color: t.fg)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(r['inwardNumber']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
          Text('${dateText(r['inwardDate'])} · ${s(r['supplier'], 'No supplier')}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13)),
        ])),
        const SizedBox(width: 8),
        chip(r['status'] as String?),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _Pill(Icons.inventory_2_outlined, plural(n(r['itemCount']), 'product'), DashTone.blue),
        _Pill(Icons.all_inbox_outlined, mixedText(cases, loose, r['totalPieces']), DashTone.teal),
        _Pill(Icons.person_outline, s(r['submittedByName']), DashTone.slate),
      ]),
    ]))));
  }
}

/// The top card of one inward: where it stands, what came in, who did what, and (when pending) the decision buttons.
class InwardOverview extends StatelessWidget {
  final Json d; final Widget? actions;
  const InwardOverview(this.d, {super.key, this.actions});

  Widget _figure(String label, String value, DashTone t) => Expanded(child: Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12), decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: t.border)),
    child: Column(children: [FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: t.fg))), Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))])));

  Widget _fact(IconData icon, String label, String value) => Padding(padding: const EdgeInsets.only(top: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(icon, size: 17, color: InaivoColors.inkMuted), const SizedBox(width: 8),
    SizedBox(width: 108, child: Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))),
    Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5))),
  ]));

  @override
  Widget build(BuildContext context) {
    final state = inwardState(d['status'] as String?), t = state.tone;
    final items = rows(d['items']);
    final q = mixedSplit([for (final i in items) (n(i['totalPieces']), (i['piecesPerCase'] as num?)?.toInt())]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: t.border)),
        child: Row(children: [
          Icon(state.icon, color: t.fg, size: 28), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(state.title, style: TextStyle(color: t.fg, fontWeight: FontWeight.w800, fontSize: 15.5)),
            Text(state.body, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          ])),
          const SizedBox(width: 8),
          chip(d['status'] as String?),
        ])),
      const SizedBox(height: 12),
      SectionCard(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _figure('Products', whole(items.length), DashTone.blue), const SizedBox(width: 8),
          _figure('Cases', whole(q.cases), DashTone.teal),
          if (n(q.loose) > 0) ...[const SizedBox(width: 8), _figure('Loose pieces', whole(q.loose), DashTone.purple)],
        ]),
        const SizedBox(height: 4),
        _fact(Icons.local_shipping_outlined, 'Supplier', s(d['supplier'], 'Not given')),
        _fact(Icons.receipt_long_outlined, 'Supplier invoice', s(d['supplierInvoiceNumber'], 'Not given')),
        _fact(Icons.person_outline, 'Submitted by', s(d['submittedByName'])),
        if (d['approvedByName'] != null) _fact(Icons.verified_outlined, 'Decided by', '${d['approvedByName']} · ${dateText(d['approvedAt'], time: true)}'),
        if (d['decisionNote'] != null) _fact(Icons.sticky_note_2_outlined, 'Note', s(d['decisionNote'])),
        if (d['notes'] != null) _fact(Icons.notes, 'Remarks', s(d['notes'])),
        if (actions != null) Padding(padding: const EdgeInsets.only(top: 16), child: actions!),
      ])),
    ]);
  }
}

/// The products of one inward as compact rows, grouped by manufacturing company, with a search for long deliveries.
class InwardItemsList extends StatefulWidget {
  final List<Json> items;
  /// productId → company name. Empty while loading or when the catalogue cannot be read: the rows then show without headings.
  final Map<String, String> companies;
  const InwardItemsList({super.key, required this.items, this.companies = const {}});
  @override State<InwardItemsList> createState() => _InwardItemsState();
}
class _InwardItemsState extends State<InwardItemsList> {
  String _search = '';
  final Set<String> _closed = {};

  Widget _row(Json i, bool last) {
    final per = (i['piecesPerCase'] as num?)?.toInt();
    final cost = num.tryParse('${i['unitCost'] ?? ''}') ?? 0;
    final info = [if (per != null && per > 1) '$per per case', if (cost > 0) 'Unit cost ${money(cost)}'].join(' · ');
    return Container(padding: const EdgeInsets.symmetric(vertical: 10), decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: Color(0xFFE3E8E2)))),
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(i['productName']), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
          if (info.isNotEmpty) Text(info, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
        ])),
        const SizedBox(width: 10),
        Flexible(child: Text(casesText(n(i['totalPieces']).toInt(), per), textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: DashTone.teal.fg))),
      ]));
  }

  @override
  Widget build(BuildContext context) {
    final words = _search.trim().toLowerCase();
    final shown = [for (final i in widget.items) if (words.isEmpty || '${i['productName']} ${i['productCode']}'.toLowerCase().contains(words)) i];
    final groups = <String, List<Json>>{};
    for (final i in shown) { groups.putIfAbsent(widget.companies['${i['productId']}'] ?? (widget.companies.isEmpty ? '' : 'Other products'), () => []).add(i); }
    final names = groups.keys.toList()..sort();
    return SectionCard(title: 'Products (${widget.items.length})', padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.items.length > 8) Padding(padding: const EdgeInsets.only(bottom: 10), child: SearchField(hint: 'Search products', onChanged: (v) => setState(() => _search = v))),
      if (shown.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('No product matches.', style: TextStyle(color: InaivoColors.inkMuted))),
      for (final name in names) ...[
        if (name.isNotEmpty) InkWell(borderRadius: BorderRadius.circular(10), onTap: () => setState(() => _closed.contains(name) ? _closed.remove(name) : _closed.add(name)),
          child: Container(margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9), decoration: BoxDecoration(color: DashTone.blue.bg, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Expanded(child: Text(name, style: TextStyle(color: DashTone.blue.fg, fontWeight: FontWeight.w800, fontSize: 13))),
              const SizedBox(width: 8),
              Text(plural(groups[name]!.length, 'product'), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
              Icon(_closed.contains(name) && words.isEmpty ? Icons.expand_more : Icons.expand_less, size: 20, color: DashTone.blue.fg),
            ]))),
        if (!_closed.contains(name) || words.isNotEmpty || name.isEmpty)
          Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Column(children: [for (var k = 0; k < groups[name]!.length; k++) _row(groups[name]![k], k == groups[name]!.length - 1)])),
      ],
    ]));
  }
}
