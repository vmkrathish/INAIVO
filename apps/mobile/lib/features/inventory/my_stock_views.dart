import 'package:flutter/material.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

/// The looks of the salesman's "My sales" and "Movement history": a green day summary, one card per bill and a day-by-day movement list.
BoxDecoration _card({Color border = InaivoColors.line}) => BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: border),
    boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 10, offset: Offset(0, 3))]);

Widget _iconTile(IconData icon, Color color, Color ground, {double size = 42}) => Container(width: size, height: size,
    decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(12)), child: Icon(icon, size: size * .5, color: color));

class LineSalesHero extends StatelessWidget {
  final String title, total, detail, cash, upi, credit, creditLabel;
  final IconData icon;
  const LineSalesHero({super.key, required this.title, required this.total, required this.detail, required this.cash, required this.upi, required this.credit, this.creditLabel = 'Credit', this.icon = Icons.storefront_outlined});

  Widget _part(String label, String value, IconData icon) => Container(
      padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(icon, size: 14, color: const Color(0xCCFFFFFF)), const SizedBox(width: 5), Expanded(child: Text(label, style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 11.5)))]),
        const SizedBox(height: 4),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15.5))),
      ]));

  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [InaivoColors.forest, InaivoColors.forestDeep]),
          boxShadow: const [BoxShadow(color: Color(0x330B6812), blurRadius: 14, offset: Offset(0, 6))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [Icon(icon, size: 18, color: Colors.white), const SizedBox(width: 8), Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)))]),
        const SizedBox(height: 8),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(total, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 32, height: 1.15))),
        Text(detail, style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 13)),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: _part('Cash', cash, Icons.payments_outlined)), const SizedBox(width: 8),
          Expanded(child: _part('UPI', upi, Icons.qr_code_2)), const SizedBox(width: 8),
          Expanded(child: _part(creditLabel, credit, Icons.schedule)),
        ]),
      ]));
}

class LineBillCard extends StatelessWidget {
  final String shop, number, who, status, total;
  final Tone tone;
  final bool cancelled;
  final VoidCallback? onTap;
  final IconData icon;
  final Color? totalColor;
  const LineBillCard({super.key, required this.shop, required this.number, required this.who, required this.status, required this.tone, required this.total, this.cancelled = false, this.onTap, this.icon = Icons.receipt_long_outlined, this.totalColor});

  @override
  Widget build(BuildContext context) => Container(decoration: _card(), child: Material(type: MaterialType.transparency, child: InkWell(
      borderRadius: BorderRadius.circular(16), onTap: onTap,
      child: Padding(padding: const EdgeInsets.all(13), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _iconTile(cancelled ? Icons.block : icon, cancelled ? InaivoColors.brick : InaivoColors.forest, cancelled ? InaivoColors.brickTint : InaivoColors.forestTint),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(shop, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
            const SizedBox(width: 8),
            Text(total, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: totalColor, decoration: cancelled ? TextDecoration.lineThrough : null)),
          ]),
          const SizedBox(height: 2),
          Text(number, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          Text(who, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          const SizedBox(height: 6),
          StatusChip(status, tone: tone),
        ])),
      ])))));
}

/// Marks the first movement of each day, so the list can put the date above it.
List<Json> markDays(List<Json> items) {
  String? last;
  return [for (final r in items) {...r, '_day': dateText(r['createdAt']) == last ? null : (last = dateText(r['createdAt']))}];
}

class MovementTile extends StatelessWidget {
  final String product, label, time, quantity;
  final String? day;
  final bool coming;
  const MovementTile({super.key, required this.product, required this.label, required this.time, required this.quantity, required this.coming, this.day});

  @override
  Widget build(BuildContext context) {
    final color = coming ? InaivoColors.forest : InaivoColors.brick, ground = coming ? InaivoColors.forestTint : InaivoColors.brickTint;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (day != null) Padding(padding: const EdgeInsets.fromLTRB(2, 6, 2, 8), child: Row(children: [
        const Icon(Icons.event_outlined, size: 15, color: InaivoColors.inkMuted), const SizedBox(width: 6),
        Text(day!, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: InaivoColors.inkMuted)),
        const SizedBox(width: 10), const Expanded(child: Divider(height: 1)),
      ])),
      Container(padding: const EdgeInsets.all(12), decoration: _card(), child: Row(children: [
        _iconTile(coming ? Icons.south_west : Icons.north_east, color, ground, size: 38),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(product, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
          Text(time, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)),
        ])),
        const SizedBox(width: 8),
        Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(99)),
            child: Text(quantity, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 13))),
      ])),
    ]);
  }
}

/// A small "nothing here" line, in place of a large empty block that pushes the real content off the screen.
class QuietEmpty extends StatelessWidget {
  final String text;
  const QuietEmpty(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.paper, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [const Icon(Icons.inbox_outlined, size: 20, color: InaivoColors.lineStrong), const SizedBox(width: 10), Expanded(child: Text(text, style: const TextStyle(color: InaivoColors.inkMuted)))]));
}
