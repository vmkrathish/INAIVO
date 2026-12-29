import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';

/// Shared dashboard building blocks: the administrator, office and salesman dashboards are all compositions of these, and they mirror the web
/// `dash-kit.tsx` (same names, same tones, same hierarchy). Colour carries meaning, never decoration:
/// blue = stock and catalogue, green = money in and success, purple = customers and people, amber = waiting or needing a decision,
/// red = money owed or a warning, grey = secondary. The tints are deliberately faint.
class DashTone {
  final Color fg, bg, iconBg, border;
  const DashTone(this.fg, this.bg, this.iconBg, this.border);
  static const green = DashTone(Color(0xFF0B6B45), Color(0xFFE8F6EF), Color(0xFFC7EADB), Color(0xFFBFE2D0));
  static const blue = DashTone(Color(0xFF1F5FA8), Color(0xFFEAF2FB), Color(0xFFCFE2F6), Color(0xFFC5DAF0));
  static const teal = DashTone(Color(0xFF0F6E72), Color(0xFFE5F5F5), Color(0xFFC2E7E8), Color(0xFFB6DFE0));
  static const purple = DashTone(Color(0xFF6B4AA3), Color(0xFFF2EDF9), Color(0xFFDDD0F0), Color(0xFFD8CCEC));
  static const amber = DashTone(Color(0xFF7A4F00), Color(0xFFFDF3DC), Color(0xFFF7DFA0), Color(0xFFF0D68E));
  static const red = DashTone(Color(0xFF9E2F1F), Color(0xFFFCEDE9), Color(0xFFF6CCC3), Color(0xFFF2C4BA));
  static const slate = DashTone(Color(0xFF475569), Color(0xFFEFF2F5), Color(0xFFD9DFE6), Color(0xFFD2D9E0));
  static const grey = slate;
  // product pages: the app's own white, warm cream and green only
  static const brand = DashTone(Color(0xFF0B6812), Color(0xFFFFFFFF), Color(0xFFF4EDDF), Color(0xFFE7E0D0));
  static const cream = DashTone(Color(0xFF56605A), Color(0xFFFAF6EC), Color(0xFFF4EDDF), Color(0xFFEBE3D1));
  static const leafSoft = DashTone(Color(0xFF0B6812), Color(0xFFEDF4E8), Color(0xFFE3EDDC), Color(0xFFC9DDBE));
}

const _dashLine = Color(0xFFE3E8E2);
const _forest900 = Color(0xFF0F3D1F);

String greeting() { final h = DateTime.now().hour; return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening'; }

/// One welcome-band action. The first (primary) one is filled; the rest are outlined.
class DashAction {
  final String label, to; final IconData icon; final bool primary;
  const DashAction(this.label, this.to, this.icon, {this.primary = false});
}

/// The welcome band: greeting, one line of context and at most two actions. Compact on a phone.
class DashHero extends StatelessWidget {
  final String? kicker; final String title; final String? sub; final List<DashAction> actions;
  const DashHero({super.key, this.kicker, required this.title, this.sub, this.actions = const []});
  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < 600;
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (kicker != null) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(kicker!.toUpperCase(), style: const TextStyle(color: Color(0xFFA9C9A9), fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .9))),
      Text(title, style: TextStyle(color: Colors.white, fontSize: phone ? 19 : 22, fontWeight: FontWeight.w700, height: 1.2)),
      if (sub != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(sub!, style: const TextStyle(color: Color(0xFFCFE0CF), fontSize: 14))),
    ]);
    final buttons = Wrap(spacing: 8, runSpacing: 8, children: [for (final a in actions)
      a.primary
        ? FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44), backgroundColor: Colors.white, foregroundColor: _forest900), onPressed: () => context.go(a.to), icon: Icon(a.icon, size: 18), label: Text(a.label))
        : OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: Colors.white, side: const BorderSide(color: Color(0x73FFFFFF))), onPressed: () => context.go(a.to), icon: Icon(a.icon, size: 18), label: Text(a.label))]);
    return Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 16), padding: EdgeInsets.symmetric(horizontal: phone ? 16 : 24, vertical: phone ? 16 : 20),
      decoration: BoxDecoration(color: _forest900, borderRadius: BorderRadius.circular(14)),
      child: phone || actions.isEmpty ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [text, if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: buttons)])
        : Row(crossAxisAlignment: CrossAxisAlignment.center, children: [Expanded(flex: 3, child: text), const SizedBox(width: 16), Flexible(flex: 4, child: Align(alignment: Alignment.centerRight, child: buttons))]));   // three actions wrap instead of overflowing
  }
}

/// One figure on a faint tint of its own colour, with a coloured icon container. Tappable when [to] is given. [hot] gives it a stronger border and a coloured value
/// (needs attention). [hint] says in a few words what the figure counts and may be a [Widget] for rich content.
class KpiCard extends StatelessWidget {
  final String label; final Object value; final IconData icon; final DashTone tone; final String? to; final bool hot; final Object? hint; final Key? valueKey;
  const KpiCard(this.label, this.value, this.icon, {super.key, this.tone = DashTone.green, this.to, this.hot = false, this.hint, this.valueKey});
  @override
  Widget build(BuildContext context) {
    final valueText = value is num ? whole(value) : '$value';
    final card = Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: tone.bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: hot ? tone.fg : tone.border, width: hot ? 1.5 : 1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Padding(padding: const EdgeInsets.only(top: 2), child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: tone.fg)))),
          const SizedBox(width: 6), _Chip(icon, tone, size: 34),
        ]),
        const SizedBox(height: 4),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(valueText, key: valueKey, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, height: 1.1, color: hot ? tone.fg : InaivoColors.ink, fontFeatures: const [FontFeature.tabularFigures()]))),
        if (hint is Widget) Padding(padding: const EdgeInsets.only(top: 4), child: hint as Widget)
        else if (hint != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('$hint', style: TextStyle(fontSize: 12, color: tone.fg.withValues(alpha: .82)))),
      ]));
    return Semantics(label: '$label: $valueText', button: to != null, container: true, child: to == null ? card
      : InkWell(borderRadius: BorderRadius.circular(12), onTap: () => context.go(to!), child: card));
  }
}

class _Chip extends StatelessWidget {
  final IconData icon; final DashTone tone; final double size;
  const _Chip(this.icon, this.tone, {this.size = 26});
  @override
  Widget build(BuildContext context) => Container(width: size, height: size, decoration: BoxDecoration(color: tone.iconBg, borderRadius: BorderRadius.circular(size / 3)), child: Icon(icon, size: size * .55, color: tone.fg));
}

/// Cards laid out [columns] to a row, every card in a row the same height.
class DashGrid extends StatelessWidget {
  final List<Widget> children; final int columns; final double gap;
  const DashGrid({super.key, required this.children, this.columns = 2, this.gap = 10});
  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      final slice = children.sublist(i, (i + columns).clamp(0, children.length));
      rows.add(IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var j = 0; j < columns; j++) ...[if (j > 0) SizedBox(width: gap), Expanded(child: j < slice.length ? slice[j] : const SizedBox.shrink())],
      ])));
      if (i + columns < children.length) rows.add(SizedBox(height: gap));
    }
    return Column(children: rows);
  }
}

/// A titled group of related KPI cards on a white surface with a 3 px accent in the group's colour: two to a row on a phone, [wideColumns] on a wide screen.
/// An optional [footer] (a distribution bar) sits under the cards.
class MetricGroup extends StatelessWidget {
  final String title; final IconData icon; final DashTone tone; final List<Widget> children; final int wideColumns; final Widget? footer;
  const MetricGroup({super.key, required this.title, required this.icon, required this.tone, required this.children, this.wideColumns = 2, this.footer});
  @override
  Widget build(BuildContext context) {
    final cols = MediaQuery.sizeOf(context).width < 400 ? 2 : wideColumns;
    return Semantics(container: true, label: title, child: Container(width: double.infinity, decoration: BoxDecoration(color: _dashLine, borderRadius: BorderRadius.circular(14)),
      child: Container(margin: const EdgeInsets.only(top: 3), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: _dashLine)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [_Chip(icon, tone), const SizedBox(width: 8), Expanded(child: Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: tone.fg)))]),
        const SizedBox(height: 10),
        DashGrid(columns: cols, children: children),
        if (footer != null) Padding(padding: const EdgeInsets.only(top: 14), child: footer),
      ]))));
  }
}

class DashEmpty extends StatelessWidget {
  final IconData icon; final String title; final String? body;
  const DashEmpty({super.key, required this.icon, required this.title, this.body});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
    _Chip(icon, DashTone.slate, size: 36), const SizedBox(height: 8),
    Text(title, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
    if (body != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(body!, textAlign: TextAlign.center, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13.5))),
  ])));
}

class RankRow {
  final String label; final double value; final String? display, sub, to; final DashTone? tone;
  const RankRow(this.label, this.value, {this.display, this.sub, this.to, this.tone});
}

/// Ranked horizontal comparison bars. Names wrap instead of truncating; the bar sits under the name so it stays readable on a phone.
class RankBars extends StatelessWidget {
  final List<RankRow> rows; final String unit; final bool ranked; final DashTone tone; final double? max; final Widget? empty;
  const RankBars({super.key, required this.rows, this.unit = '', this.ranked = false, this.tone = DashTone.green, this.max, this.empty});
  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return empty ?? const SizedBox.shrink();
    final top = max ?? rows.fold<double>(1, (m, r) => r.value > m ? r.value : m);
    return Column(children: [for (var i = 0; i < rows.length; i++) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 12), child: _row(context, i, rows[i], top))]);
  }

  Widget _row(BuildContext context, int i, RankRow r, double top) {
    final t = r.tone ?? tone, frac = r.value <= 0 ? 0.0 : (r.value / top).clamp(0.02, 1.0);
    final row = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (ranked) Padding(padding: const EdgeInsets.only(right: 10), child: Container(width: 24, height: 24, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle, color: i == 0 ? DashTone.green.fg : DashTone.green.bg),
        child: Text('${i + 1}', semanticsLabel: 'Rank ${i + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: i == 0 ? Colors.white : DashTone.green.fg)))),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(r.label, style: const TextStyle(fontSize: 14)), if (r.sub != null) Text(r.sub!, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))])),
          const SizedBox(width: 10), Text(r.display ?? '${whole(r.value)}$unit', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 5),
        ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(value: frac.toDouble(), minHeight: 8, color: t.fg, backgroundColor: DashTone.slate.bg)),
      ])),
    ]);
    return r.to == null ? row : InkWell(onTap: () => context.go(r.to!), child: row);
  }
}

/// A stacked bar showing the parts of one whole, with a legend that names every part and its count (including empty parts). Segment widths are the counts themselves.
class SplitBar extends StatelessWidget {
  final List<(String, double, DashTone)> parts; final String label; final bool legend;
  const SplitBar({super.key, required this.parts, required this.label, this.legend = true});
  @override
  Widget build(BuildContext context) {
    final shown = parts.where((p) => p.$2 > 0).toList();
    final bar = ClipRRect(borderRadius: BorderRadius.circular(99), child: SizedBox(height: 10, child: Row(children: shown.isEmpty
      ? [Expanded(child: Container(color: DashTone.slate.bg))]
      : [for (var i = 0; i < shown.length; i++) ...[if (i > 0) const SizedBox(width: 2), Expanded(flex: (shown[i].$2 * 1000).round().clamp(1, 1 << 30), child: Container(color: shown[i].$3.fg))]])));
    return Semantics(label: label, container: true, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      bar,
      if (legend) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 16, runSpacing: 4, children: [for (final p in parts) Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(color: p.$3.fg, borderRadius: BorderRadius.circular(3))), const SizedBox(width: 6),
        Text('${p.$1} ', style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)), Text(whole(p.$2), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
      ])])),
    ]));
  }
}

/// One low-stock row: amber when running low, red when under one case.
class WarnRow {
  final String label, value, badge; final String? sub, to; final bool red;
  const WarnRow(this.label, this.value, this.badge, {this.sub, this.to, this.red = false});
}

/// A warning list: an icon, the product and its quantity, and a severity badge. The same amber / red rule as the web.
class WarnList extends StatelessWidget {
  final List<WarnRow> rows;
  const WarnList(this.rows, {super.key});
  @override
  Widget build(BuildContext context) => Column(key: const Key('low-stock-list'), children: [for (var i = 0; i < rows.length; i++) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: _row(context, rows[i]))]);

  Widget _row(BuildContext context, WarnRow r) {
    final t = r.red ? DashTone.red : DashTone.amber;
    final body = Container(decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.border)),
      child: ClipRRect(borderRadius: BorderRadius.circular(9), child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(width: 4, color: t.fg),
        Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), child: Row(children: [
          _Chip(r.red ? Icons.error_outline : Icons.warning_amber_outlined, t), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(r.label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)), if (r.sub != null) Text(r.sub!, style: const TextStyle(fontSize: 12, color: InaivoColors.inkMuted))])),
          const SizedBox(width: 8), Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(r.value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])), Text(r.badge.toUpperCase(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .3, color: t.fg))]),
        ]))),
      ]))));
    return Semantics(label: '${r.label}: ${r.value}, ${r.badge}', container: true, child: r.to == null ? body : InkWell(borderRadius: BorderRadius.circular(10), onTap: () => context.go(r.to!), child: body));
  }
}

/// The colour and icon of one activity event, decided only by its text, in a fixed order (the same rules as the web `activityKind`).
/// The backend's feed currently carries product, price, user, agency, file and catalogue events; payment, stock and deactivation rules apply if it ever records them.
({DashTone tone, IconData icon}) activityKind(String text) {
  final t = text.toLowerCase();
  bool has(String re) => RegExp(re).hasMatch(t);
  if (has(r'reject|declin|deactivat|cancel|revers|delet|block|disabled')) return (tone: DashTone.red, icon: Icons.error_outline);
  if (has(r'approved|for approval|approval')) return (tone: DashTone.amber, icon: Icons.task_alt);
  if (has(r'price|payment|invoice|collect|receipt|paid')) return (tone: DashTone.green, icon: Icons.currency_rupee);
  if (has(r'stock|inward|vehicle|\bload|godown|adjust|movement|dispatch')) return (tone: DashTone.teal, icon: Icons.warehouse_outlined);
  if (has(r'password')) return (tone: DashTone.purple, icon: Icons.key_outlined);
  if (has(r'user|customer|salesm|staff')) return (tone: DashTone.purple, icon: Icons.group_outlined);
  if (has(r'product|category|brand|manufactur|packaging')) return (tone: DashTone.blue, icon: Icons.inventory_2_outlined);
  if (has(r'agency')) return (tone: DashTone.slate, icon: Icons.apartment_outlined);
  if (has(r'file|upload|logo')) return (tone: DashTone.slate, icon: Icons.upload_file_outlined);
  return (tone: DashTone.slate, icon: Icons.schedule);
}

/// Who did what, and when, as a vertical timeline with a coloured marker per kind of event. Only events the system recorded.
class Timeline extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  const Timeline(this.items, {super.key});
  @override
  Widget build(BuildContext context) => Column(key: const Key('activity-timeline'), children: [for (var i = 0; i < items.length; i++) _item(items[i], i == items.length - 1)]);

  Widget _item(Map<String, dynamic> it, bool last) {
    final k = activityKind('${it['text']}');
    return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(width: 30, child: Column(children: [
        Container(width: 30, height: 30, decoration: BoxDecoration(shape: BoxShape.circle, color: k.tone.iconBg, border: Border.all(color: k.tone.border, width: 2)), child: Icon(k.icon, size: 15, color: k.tone.fg)),
        if (!last) Expanded(child: Container(width: 2, margin: const EdgeInsets.symmetric(vertical: 2), color: k.tone.border)),
      ])),
      const SizedBox(width: 12),
      Expanded(child: Padding(padding: EdgeInsets.only(top: 4, bottom: last ? 0 : 16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text.rich(TextSpan(children: [TextSpan(text: '${it['actor']} ', style: const TextStyle(fontWeight: FontWeight.w700)), TextSpan(text: '${it['text']}')]), style: const TextStyle(fontSize: 14)),
        Padding(padding: const EdgeInsets.only(top: 2), child: Text(dateText(it['at'], time: true), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12))),
      ]))),
    ]));
  }
}
