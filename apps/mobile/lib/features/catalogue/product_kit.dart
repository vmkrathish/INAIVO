import 'package:flutter/material.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../dashboard/dash_kit.dart' show DashGrid, DashTone;

/// Shared pieces of the product screens (edit form and details page); the same names, tones and hierarchy as the web `product-kit.tsx`.
/// The tones are the dashboard system's, so a colour means the same thing everywhere: blue = identity and quantities, purple = classification,
/// amber = HSN, tax and anything waiting, green = prices in force, teal = image, red = a warning, slate = general information.

/// A rounded icon container in a tone's stronger tint.
class ToneChip extends StatelessWidget {
  final IconData icon; final DashTone tone; final double size;
  const ToneChip(this.icon, this.tone, {super.key, this.size = 36});
  @override
  Widget build(BuildContext context) => Container(width: size, height: size, decoration: BoxDecoration(color: tone.iconBg, borderRadius: BorderRadius.circular(size / 3.2)), child: Icon(icon, size: size * .5, color: tone.fg));
}

/// A tinted, titled form section.
class ProdSection extends StatelessWidget {
  final DashTone tone; final IconData icon; final String title; final String? subtitle; final Widget child;
  const ProdSection({super.key, required this.tone, required this.icon, required this.title, this.subtitle, required this.child});
  @override
  Widget build(BuildContext context) => Semantics(container: true, explicitChildNodes: true, label: title, child: Container(width: double.infinity, padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: tone.bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: tone.border)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [ToneChip(icon, tone), const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: tone.fg)),
        if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(subtitle!, style: const TextStyle(fontSize: 13, color: InaivoColors.inkMuted))),
      ]))]),
      const SizedBox(height: 14), child,
    ])));
}

/// Brand → Manufacturer · Category, so the relationship reads at a glance.
class RelationStrip extends StatelessWidget {
  final String? brand, manufacturer, category;
  const RelationStrip({super.key, this.brand, this.manufacturer, this.category});
  @override
  Widget build(BuildContext context) {
    const t = DashTone.purple;
    Widget pill(String? v) => v == null || v.isEmpty ? const Text('—', style: TextStyle(color: InaivoColors.inkMuted)) : Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3), decoration: BoxDecoration(color: t.iconBg, borderRadius: BorderRadius.circular(99)), child: Text(v, style: TextStyle(color: t.fg, fontWeight: FontWeight.w600, fontSize: 13)));
    const lab = TextStyle(color: InaivoColors.inkMuted, fontSize: 13);
    return Container(key: const ValueKey('relation-strip'), width: double.infinity, margin: const EdgeInsets.only(bottom: 14), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.border)),
      child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        const Text('Brand', style: lab), pill(brand), Text('→', style: TextStyle(color: t.fg, fontWeight: FontWeight.w700)),
        const Text('Manufacturer', style: lab), pill(manufacturer), const Text('·', style: lab),
        const Text('Category', style: lab), pill(category),
      ]));
  }
}

/// One figure on a tinted tile. [big] makes it the prominent one.
class PTile extends StatelessWidget {
  final String label; final Object value; final String? hint; final DashTone tone; final bool big;
  const PTile(this.label, this.value, {super.key, required this.tone, this.hint, this.big = false});
  @override
  Widget build(BuildContext context) {
    final v = '$value';
    return Semantics(container: true, label: '$label: $v', child: Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: tone.bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: tone.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: tone.fg)), const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(v, style: TextStyle(fontSize: big ? 26 : 21, fontWeight: FontWeight.w700, height: 1.15, color: big ? tone.fg : InaivoColors.ink, fontFeatures: const [FontFeature.tabularFigures()]))),
        if (hint != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(hint!, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))),
      ])));
  }
}

/// A row of tiles, two to a row on a phone and [wide] on a wide screen, every tile in a row the same height.
class PTiles extends StatelessWidget {
  final List<Widget> children; final int wide;
  const PTiles(this.children, {super.key, this.wide = 4});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) => DashGrid(columns: c.maxWidth >= 640 ? wide : 2, children: children));
}

/// A titled group of labelled facts on the details page. Empty values are shown as a dash or the given muted text, never hidden.
class InfoGroup extends StatelessWidget {
  final DashTone tone; final IconData icon; final String title; final List<(String, Widget)> rows; final String? note;
  const InfoGroup({super.key, required this.tone, required this.icon, required this.title, required this.rows, this.note});
  @override
  Widget build(BuildContext context) => Semantics(container: true, explicitChildNodes: true, label: title, child: Container(width: double.infinity, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: tone.bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: tone.border)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [ToneChip(icon, tone), const SizedBox(width: 12), Expanded(child: Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: tone.fg)))]),
      const SizedBox(height: 12), FactList(rows),
      if (note != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(note!, style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted))),
    ])));
}
