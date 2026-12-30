import '../data/live_providers.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../data/api_failure.dart';
import '../data/auth_repository.dart';
import '../design/tokens.g.dart';
import '../design/brand.dart';
import 'brand_loader.dart';
import 'hover.dart';

/// Screen-width classes. Desktop keeps the sidebar on screen; tablet and phone use a drawer behind a hamburger.
class Screen {
  static const double desktop = 1024, tablet = 640;
  static bool isDesktop(double w) => w >= desktop;
  static bool isTablet(double w) => w >= tablet && w < desktop;
  static bool isPhone(double w) => w < tablet;
  /// How many equal columns fit: 1 on a phone, 2 on a tablet, [max] on a desktop.
  static int columns(double w, {int max = 3}) => w >= desktop ? max : (w >= tablet ? 2 : 1);
}

String money(Object? v) {
  final n = v is num ? v : num.tryParse('${v ?? ''}');
  if (n == null) return '—';
  return NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2).format(n);
}

String whole(Object? v) => NumberFormat.decimalPattern('en_IN').format(v is num ? v : num.tryParse('${v ?? ''}') ?? 0);

String dateText(Object? iso, {bool time = false}) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '—';
  return DateFormat(time ? 'd MMM y, h:mm a' : 'd MMM y').format(d);
}

String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  return (parts.first[0] + (parts.length > 1 ? parts.last[0] : '')).toUpperCase();
}

void notify(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), backgroundColor: error ? InaivoColors.brick : InaivoColors.forestDeep, behavior: SnackBarBehavior.floating));
}

String failureText(Object e) => ApiFailure.from(e).message;

/// A page: title, optional subtitle and actions, then content. Scrolls, and keeps wide content readable on a big screen.
/// Pull down to reload (the only way to reload: there are no refresh buttons). What is on screen is read again and the old data stays visible meanwhile.
class PullToRefresh extends StatelessWidget {
  final Widget child; final bool enabled;
  const PullToRefresh({super.key, required this.child, this.enabled = true});
  @override
  Widget build(BuildContext context) => RefreshIndicator(
    notificationPredicate: (n) => enabled && n.depth == 0,
    onRefresh: () async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      try { await refreshScreen(context); } on Object { messenger?.showSnackBar(const SnackBar(content: Text('Could not refresh. Showing the saved data.'))); }
    },
    child: child,
  );
}

class PageScaffold extends StatelessWidget {
  final String title; final String? subtitle; final List<Widget> actions; final Widget child; final List<(String, String?)> crumbs;
  /// Pull down to reload. Off on forms, where reloading could discard what the person has typed.
  final bool refreshable;
  /// Replaces the standard title band with a page's own header (the customer profile). Null keeps the band.
  final Widget? header;
  /// Stays at the top while the page scrolls (a selector and tabs).
  final Widget? pinned;
  const PageScaffold({super.key, required this.title, this.subtitle, this.actions = const [], required this.child, this.crumbs = const [], this.refreshable = true, this.header, this.pinned});
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width, pad = Screen.isPhone(w) ? 16.0 : 28.0;
    final head = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: InaivoType.textTitle.copyWith(fontSize: Screen.isPhone(w) ? 20 : 24, fontWeight: FontWeight.w700, color: InaivoColors.forest)),
      if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle!, style: const TextStyle(color: InaivoColors.inkMuted))),
    ]);
    final phone = Screen.isPhone(w);
    final band = Container(
      width: double.infinity, padding: EdgeInsets.fromLTRB(phone ? 14 : 20, phone ? 14 : 16, phone ? 14 : 20, phone ? 14 : 16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line),
        boxShadow: const [BoxShadow(color: Color(0x0F142819), blurRadius: 4, offset: Offset(0, 1))]),
      foregroundDecoration: const BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(14)), border: Border(left: BorderSide(color: InaivoColors.forest, width: 4))),
      child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 12, spacing: 12, children: [
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: head),
        if (actions.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: actions),
      ]),
    );
    final scroller = PullToRefresh(
      enabled: refreshable,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(pad, phone ? 16 : 22, pad, 40),
        child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1480), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (pinned == null) ...[header ?? band, SizedBox(height: header == null ? 20 : 16)],
          child,
        ]))),
      ),
    );
    if (pinned == null) return scroller;
    return Column(children: [
      Material(color: Theme.of(context).scaffoldBackgroundColor, child: Container(width: double.infinity, padding: EdgeInsets.fromLTRB(pad, 12, pad, 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: InaivoColors.line))), child: pinned)),
      Expanded(child: scroller),
    ]);
  }
}

class SectionCard extends StatelessWidget {
  final String? title; final String? subtitle; final Widget child; final Widget? trailing; final EdgeInsets padding;
  /// Give both to colour the card: a tinted header with an icon, so sections are told apart at a glance.
  final IconData? icon; final Color? accent;
  const SectionCard({super.key, this.title, this.subtitle, required this.child, this.trailing, this.padding = const EdgeInsets.all(18), this.icon, this.accent});
  @override
  Widget build(BuildContext context) {
    final head = title == null ? null : Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      if (accent != null) Container(width: 34, height: 34, margin: const EdgeInsets.only(right: 10), decoration: BoxDecoration(color: accent!.withValues(alpha: .14), borderRadius: BorderRadius.circular(9)), child: Icon(icon ?? Icons.circle, size: 19, color: accent)),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title!, style: InaivoType.textHeading.copyWith(fontSize: 16)),
        if (subtitle != null) Text(subtitle!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      ])),
      if (trailing != null) trailing!,
    ]);
    if (accent == null) {
      return Card(margin: EdgeInsets.zero, child: Padding(padding: padding, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (head != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: head), child])));
    }
    return Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (head != null) Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), decoration: BoxDecoration(color: accent!.withValues(alpha: .07), border: Border(bottom: BorderSide(color: accent!.withValues(alpha: .25)))), child: head),
      Padding(padding: const EdgeInsets.all(14), child: child)]));
  }
}

/// A list entry with a coloured edge that says at a glance what kind of record it is.
class StripCard extends StatelessWidget {
  final Color color; final Widget child; final VoidCallback? onTap;
  const StripCard({super.key, required this.color, required this.child, this.onTap});
  @override
  Widget build(BuildContext context) => Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: InkWell(onTap: onTap,
    child: Container(width: double.infinity, decoration: BoxDecoration(border: Border(left: BorderSide(color: color, width: 5))), padding: const EdgeInsets.fromLTRB(14, 12, 14, 12), child: child)));
}

/// Label over value, laid out in equal columns so figures line up from card to card. A null colour means normal ink.
class FactGrid extends StatelessWidget {
  final List<(String, String, Color?)> facts; final int maxColumns, narrowColumns;
  const FactGrid(this.facts, {super.key, this.maxColumns = 4, this.narrowColumns = 2});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
    final want = c.maxWidth >= 720 ? maxColumns : c.maxWidth >= 420 ? 3 : narrowColumns, cols = facts.length < want ? (c.maxWidth >= 720 ? want : facts.length.clamp(1, want)) : want;
    final w = (c.maxWidth - 12 * (cols - 1)) / cols;
    return Wrap(spacing: 12, runSpacing: 10, children: [for (final f in facts) SizedBox(width: w, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(f.$1, style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)),
      Text(f.$2, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: f.$3 ?? InaivoColors.ink)),
    ]))]);
  });
}

/// A small coloured label.
class Tag extends StatelessWidget {
  final String text; final Color color; final IconData? icon;
  const Tag(this.text, this.color, {super.key, this.icon});
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4), decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 4)], Flexible(child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 11.5)))]));
}

/// Big filter buttons in a row: icon, name and (optionally) how many. Two per line on a narrow phone.
class PickBoxes extends StatelessWidget {
  final List<(String, String, IconData, Color, int?)> options; final String value; final ValueChanged<String> onChanged;
  const PickBoxes({super.key, required this.options, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
    final cols = c.maxWidth >= 560 ? options.length : 2, w = (c.maxWidth - 8 * (cols - 1)) / cols;
    return Wrap(spacing: 8, runSpacing: 8, children: [for (final (key, label, icon, color, count) in options) SizedBox(width: w, child: Material(color: value == key ? color : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: color.withValues(alpha: value == key ? 1 : .35))),
      child: InkWell(key: Key('pick-$key'), borderRadius: BorderRadius.circular(12), onTap: () => onChanged(key), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), child: Row(children: [
        Icon(icon, size: 20, color: value == key ? Colors.white : color), const SizedBox(width: 8),
        Expanded(child: Text(label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: value == key ? Colors.white : InaivoColors.ink))),
        if (count != null) Text('$count', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: value == key ? Colors.white : color)),
      ])))))]);
  });
}

/// Cards laid out in [columns] equal columns (1 on a phone), without overflowing.
class ResponsiveGrid extends StatelessWidget {
  final List<Widget> children; final int maxColumns; final double gap; final int? phoneColumns, tabletColumns;
  const ResponsiveGrid({super.key, required this.children, this.maxColumns = 3, this.gap = 16, this.phoneColumns, this.tabletColumns});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
    final cols = c.maxWidth >= 900 ? maxColumns : (c.maxWidth >= 560 ? (tabletColumns ?? (maxColumns > 1 ? 2 : 1)) : (phoneColumns ?? 1));
    final w = (c.maxWidth - gap * (cols - 1)) / cols;
    return Wrap(spacing: gap, runSpacing: gap, children: [for (final ch in children) SizedBox(width: w, child: ch)]);
  });
}

enum Tone { neutral, good, wait, bad, info }

/// The one banner: web `Banner` / `.x-banner` (tinted ground, 1px border, 10px radius, leading icon). Replaces the hand-rolled boxes screens used to draw.
/// `bad` is announced as an alert, as on the web. Pass [child] for rich text; otherwise [text].
class InfoBanner extends StatelessWidget {
  final Tone tone; final String? text; final Widget? child; final EdgeInsetsGeometry margin;
  const InfoBanner({super.key, this.tone = Tone.info, this.text, this.child, this.margin = EdgeInsets.zero});
  @override
  Widget build(BuildContext context) {
    final (bg, border, fg, icon) = switch (tone) {
      Tone.wait => (const Color(0xFFFBF1DC), const Color(0xFFECD9A8), const Color(0xFF6B4A0C), Icons.error_outline),
      Tone.bad => (const Color(0xFFFBECE8), const Color(0xFFEFC7BE), const Color(0xFF8A2F1E), Icons.error_outline),
      Tone.good => (const Color(0xFFEAF4E8), const Color(0xFFC5DEB9), const Color(0xFF0B4D10), Icons.check_circle_outline),
      _ => (const Color(0xFFE6F0F7), const Color(0xFFC6DCEC), const Color(0xFF174A6B), Icons.info_outline) };
    return Semantics(liveRegion: tone == Tone.bad, container: true, child: Container(
      width: double.infinity, margin: margin, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(10)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 18, color: fg)), const SizedBox(width: 12),
        Expanded(child: DefaultTextStyle.merge(style: TextStyle(color: fg, fontSize: 13.5, height: 1.35), child: child ?? Text(text ?? ''))),
      ])));
  }
}

class StatusChip extends StatelessWidget {
  final String text; final Tone tone;
  const StatusChip(this.text, {super.key, this.tone = Tone.neutral});
  factory StatusChip.status(String s) => StatusChip(_title(s), tone: switch (s) {
    'ACTIVE' || 'APPROVED' => Tone.good, 'PENDING' => Tone.wait, 'REJECTED' || 'SUSPENDED' => Tone.bad, 'INACTIVE' => Tone.neutral, _ => Tone.info });
  static String _title(String s) => s.isEmpty ? s : s[0] + s.substring(1).toLowerCase().replaceAll('_', ' ');
  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      Tone.good => (InaivoColors.forestTint, InaivoColors.forest), Tone.wait => (InaivoColors.amberTint, InaivoColors.amber),
      Tone.bad => (InaivoColors.brickTint, InaivoColors.brick), Tone.info => (InaivoColors.slateTint, InaivoColors.slate), _ => (InaivoColors.sunk, InaivoColors.inkMuted) };
    return Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3), decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Text(text, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)));
  }
}

/// A label / value list that stacks on a phone and sits side by side on wider screens.
class FactList extends StatelessWidget {
  final List<(String, Widget)> rows;
  const FactList(this.rows, {super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
    final stacked = c.maxWidth < 380;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (k, v) in rows) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: stacked
      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(k, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), const SizedBox(height: 2), v])
      : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 140, child: Text(k, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))), Expanded(child: v)]))]);
  });
}

Widget txt(Object? v, {String empty = '—'}) => Text(v == null || '$v'.isEmpty ? empty : '$v');

class EmptyState extends StatelessWidget {
  final String title; final String? body; final IconData icon;
  const EmptyState({super.key, required this.title, this.body, this.icon = Icons.inbox_outlined});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(32), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
    Icon(icon, size: 40, color: InaivoColors.lineStrong), const SizedBox(height: 10),
    Text(title, style: InaivoType.textHeading.copyWith(fontSize: 16), textAlign: TextAlign.center),
    if (body != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(body!, style: const TextStyle(color: InaivoColors.inkMuted), textAlign: TextAlign.center)),
  ])));
}

class ErrorPanel extends ConsumerWidget {
  final Object error; final VoidCallback? onRetry;
  const ErrorPanel(this.error, {super.key, this.onRetry});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ApiFailure.from(error);
    if (f.kind == FailureKind.unauthorized) {
      // One screen's 401 is not proof the session is over: sign out only when the saved session is gone, otherwise keep it and offer Try again.
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(sessionProvider.notifier).unauthorizedSeen());
    }
    return Padding(padding: const EdgeInsets.all(28), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(f.isNetwork ? Icons.cloud_off_outlined : Icons.error_outline, size: 38, color: InaivoColors.brick), const SizedBox(height: 10),
      Text(f.kind == FailureKind.unauthorized ? 'This screen could not be loaded just now. Please try again.' : f.message, textAlign: TextAlign.center), const SizedBox(height: 14),
      if (onRetry != null) OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: onRetry, child: const Text('Try again')),
    ])));
  }
}

/// Loading, failure (with retry) and data, in one place so every screen behaves alike.
class AsyncView<T> extends ConsumerWidget {
  final AsyncValue<T> value; final Widget Function(T data) builder; final VoidCallback? onRetry;
  const AsyncView({super.key, required this.value, required this.builder, this.onRetry});
  @override
  Widget build(BuildContext context, WidgetRef ref) => value.when(
    data: builder,
    loading: () => LoadingPanel(onRetry: onRetry),
    error: (e, _) => ErrorPanel(e, onRetry: onRetry),
  );
}

InputDecoration deco(String label, {String? hint, String? help, String? prefix, bool optional = false}) =>
    InputDecoration(labelText: label.endsWith(' *') ? null : label, label: label.endsWith(' *') ? Text.rich(TextSpan(text: label.substring(0, label.length - 1), children: const [TextSpan(text: '*', style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w800))])) : null,
      hintText: hint, helperText: help, prefixText: prefix, helperMaxLines: 3, errorMaxLines: 4);   // errors wrap under the field instead of being cut to one line

/// A confirm dialog; returns true when the person confirms.
Future<bool> confirmDialog(BuildContext context, {required String title, required String body, String confirm = 'Confirm', bool danger = false}) async =>
    (await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text(title), content: Text(body),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(100, 44), backgroundColor: danger ? InaivoColors.brick : InaivoColors.forest), onPressed: () => Navigator.pop(c, true), child: Text(confirm))],
    ))) ?? false;


/// The one waiting state: a centred INAIVO loader with a plain-language message. It explains a slow wait (the server may be waking up after being idle)
/// and, if the wait goes on, offers Try again, so a request that is not coming back never looks like an endless spinner. The request itself always ends in
/// an error after the client timeout, which replaces this panel with the error and its Retry.
class LoadingPanel extends StatefulWidget {
  final String label; final VoidCallback? onRetry; final Duration slowAfter;
  const LoadingPanel({super.key, this.label = 'Loading', this.onRetry, this.slowAfter = const Duration(seconds: 6)});
  @override State<LoadingPanel> createState() => _LoadingPanelState();
}

class _LoadingPanelState extends State<LoadingPanel> {
  bool _slow = false, _stuck = false;
  Timer? _a, _b;
  @override void initState() {
    super.initState();
    _a = Timer(widget.slowAfter, () { if (mounted) setState(() => _slow = true); });
    _b = Timer(widget.slowAfter * 3, () { if (mounted) setState(() => _stuck = true); });
  }
  @override void dispose() { _a?.cancel(); _b?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final text = _stuck ? 'Still waiting for the server. It may be waking up after being idle.' : _slow ? 'This is taking longer than usual. The server may be waking up…' : '${widget.label}…';
    return Padding(padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      BrandLoader(key: const ValueKey('loading-text'), size: 52, label: text),
      if (_stuck && widget.onRetry != null) Padding(padding: const EdgeInsets.only(top: 12), child: OutlinedButton(onPressed: widget.onRetry, child: const Text('Try again'))),
    ])));
  }
}

/// The soft-track segmented control used for tabs and filters (web `Segmented`): a sunk track, a raised white selected segment, optional count. Wraps on a narrow screen.
/// Selection is announced to screen readers; the animation is skipped when the system asks for reduced motion.
class SegmentedTabs<T> extends StatelessWidget {
  final List<(T, String)> options; final T value; final ValueChanged<T> onChanged; final Map<T, int> counts;
  const SegmentedTabs({super.key, required this.options, required this.value, required this.onChanged, this.counts = const {}});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3), decoration: BoxDecoration(color: InaivoColors.sunk, borderRadius: BorderRadius.circular(11), border: Border.all(color: InaivoColors.line)),
    child: Wrap(spacing: 2, runSpacing: 2, children: [for (final (v, l) in options) Semantics(selected: value == v, button: true, label: l, excludeSemantics: true, child: InkWell(
      borderRadius: BorderRadius.circular(8), onTap: () => onChanged(v),
      child: AnimatedContainer(duration: Motion.reduced(context) ? Duration.zero : Motion.fast, constraints: const BoxConstraints(minHeight: 40, minWidth: 64), padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(color: value == v ? Colors.white : Colors.transparent, borderRadius: BorderRadius.circular(8), boxShadow: value == v ? const [BoxShadow(color: Color(0x14000000), blurRadius: 3, offset: Offset(0, 1))] : null),
        child: Center(widthFactor: 1, child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(l, style: TextStyle(fontSize: 13.5, fontWeight: value == v ? FontWeight.w600 : FontWeight.w500, color: value == v ? InaivoColors.ink : InaivoColors.inkMuted)),
          if ((counts[v] ?? 0) > 0) Container(margin: const EdgeInsets.only(left: 6), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1), decoration: BoxDecoration(color: InaivoColors.amberTint, borderRadius: BorderRadius.circular(99)),
            child: Text('${counts[v]}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: InaivoColors.amber))),
        ]))),
    ))]),
  );
}


/// One colour treatment for a [StatTile]: the accent (left edge and icon glyph) and the soft tint of the whole tile. The same values as the web `.x-stat.t-*` tiles.
class StatTone {
  final Color fg, bg;
  const StatTone(this.fg, this.bg);
  static const green = StatTone(Color(0xFF0B6812), Color(0xFFF1F8EE));
  static const teal = StatTone(Color(0xFF0F766E), Color(0xFFEEF8F6));
  static const info = StatTone(Color(0xFF1F5F8B), Color(0xFFEEF5FA));
  static const violet = StatTone(Color(0xFF6D4AA8), Color(0xFFF4F0FA));
  static const rose = StatTone(Color(0xFFB0445F), Color(0xFFFBEFF2));
  static const amber = StatTone(Color(0xFFB7791F), Color(0xFFFDF6E7));
  static const warn = StatTone(Color(0xFFC2410C), Color(0xFFFDF0E8));
  static const slate = StatTone(Color(0xFF4B5D6B), Color(0xFFF0F3F5));
  static const danger = StatTone(Color(0xFFB4412B), Color(0xFFFBECE8));
  // The customers page uses its own, slightly stronger blue, cyan, violet and slate (web `.x-cust .x-stat.t-*`).
  static const custInfo = StatTone(Color(0xFF1D4ED8), Color(0xFFEFF6FF));
  static const custTeal = StatTone(Color(0xFF0E7490), Color(0xFFECFEFF));
}

/// The web `StatCard`: a tinted tile with a 4 px accent edge, a white icon chip, the label, a large tabular value and a hint. Side by side (icon left) on a wide screen, stacked
/// (icon above) on a phone. Tappable when [to] is given.
class StatTile extends StatelessWidget {
  final String label; final Object value; final IconData icon; final String? hint; final String? to; final StatTone tone; final List<String> extraLines; final void Function(BuildContext)? onTap; final Color? valueColor;
  /// Opt-in: the tile fades in and a numeric value ("88", "₹639.00") counts up to its figure. Off by default, so every other screen is unchanged. Skipped when the device asks for reduced motion.
  final bool animate;
  /// Opt-in: a compact tile for two-up grids on a phone (smaller chip and padding, the value scales down instead of overflowing, hint limited to two lines). Off by default.
  final bool dense;
  /// Opt-in: how many lines the hint may use in a dense tile (default 2). Raise it where the hint must be read in full.
  final int? hintLines;
  const StatTile(this.label, this.value, this.icon, {super.key, this.hint, this.to, this.tone = StatTone.green, this.extraLines = const [], this.onTap, this.valueColor, this.animate = false, this.dense = false, this.hintLines});
  @override
  Widget build(BuildContext context) {
    final compact = dense || MediaQuery.sizeOf(context).width < 760;
    final valueText = value is num ? NumberFormat.decimalPattern('en_IN').format(value) : '$value';
    final chip = Container(width: dense ? 30 : compact ? 36 : 42, height: dense ? 30 : compact ? 36 : 42, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(dense ? 9 : compact ? 10 : 11),
      boxShadow: const [BoxShadow(color: Color(0x0D000000), spreadRadius: 1), BoxShadow(color: Color(0x0F142018), blurRadius: 2, offset: Offset(0, 1))]), child: Icon(icon, color: tone.fg, size: dense ? 16 : compact ? 18 : 21));
    final valueStyle = TextStyle(fontSize: dense ? 22 : compact ? 23 : 28, fontWeight: FontWeight.w600, height: 1.15, letterSpacing: -.01 * (dense ? 22 : compact ? 23 : 28), color: valueColor ?? const Color(0xFF17231C), fontFeatures: const [FontFeature.tabularFigures()]);
    final valueWidget = _CountUp(valueText, animate: animate, style: valueStyle);
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (dense) ConstrainedBox(constraints: const BoxConstraints(minHeight: 30), child: Align(alignment: Alignment.topLeft, child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, height: 1.25, fontWeight: FontWeight.w500, color: Color(0xFF3A4A40)))))
      else Text(label, style: TextStyle(fontSize: compact ? 12 : 12.5, fontWeight: FontWeight.w500, color: const Color(0xFF3A4A40))),
      Padding(padding: const EdgeInsets.only(top: 2), child: dense ? FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: valueWidget) : valueWidget),
      if (hint != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(hint!, maxLines: dense ? (hintLines ?? 2) : null, overflow: dense ? TextOverflow.ellipsis : null, style: TextStyle(fontSize: compact ? 11 : 12, height: dense ? 1.3 : null, color: const Color(0xFF6A776E)))),
      for (final l in extraLines) Text(l, style: TextStyle(fontSize: compact ? 11 : 12, color: const Color(0xFF6A776E))),
    ]);
    final body = compact
      ? Padding(padding: dense ? const EdgeInsets.fromLTRB(14, 12, 12, 12) : const EdgeInsets.fromLTRB(16, 14, 14, 14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [chip, SizedBox(height: dense ? 8 : 10), text]))
      : Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 18), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [chip, const SizedBox(width: 14), Expanded(child: text)]));
    final tappable = to != null || onTap != null;
    final tile = Semantics(label: '$label: $valueText', child: HoverLift(enabled: tappable, radius: 14, lift: 1, shadow: kHoverShadowStat, child: Material(
      color: tone.bg, clipBehavior: Clip.antiAlias, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Color(0xFFE4E1D6))),
      child: InkWell(onTap: !tappable ? null : () => onTap != null ? onTap!(context) : GoRouter.of(context).go(to!), child: Container(
        decoration: BoxDecoration(border: Border(left: BorderSide(color: tone.fg, width: 4))), child: body)))));
    if (!animate || Motion.reduced(context)) return tile;
    return TweenAnimationBuilder<double>(tween: Tween(begin: 0, end: 1), duration: const Duration(milliseconds: 360), curve: Motion.ease, child: tile,
      builder: (_, t, child) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 8 * (1 - t)), child: child)));
  }
}

/// A stat value. When [animate] is on and the text is a plain figure ("88", "1,234", "₹639.00"), it counts up from 0 (and from the old figure when the value changes, e.g. after a filter)
/// with the same Indian digit grouping and ₹ / decimals the text already had. Anything else ("—", "…") is shown as is.
class _CountUp extends StatelessWidget {
  final String text; final TextStyle style; final bool animate;
  const _CountUp(this.text, {required this.style, required this.animate});
  static final _figure = RegExp(r'^(₹)?([\d,]+)(\.(\d+))?$');
  @override
  Widget build(BuildContext context) {
    final m = _figure.firstMatch(text);
    if (!animate || m == null || Motion.reduced(context)) return Text(text, style: style);
    final target = double.parse(m.group(2)!.replaceAll(',', ''));
    final decimals = m.group(4)?.length ?? 0;
    final prefix = m.group(1) ?? '';
    final fmt = NumberFormat.currency(locale: 'en_IN', symbol: '', decimalDigits: decimals);
    return TweenAnimationBuilder<double>(tween: Tween(begin: 0.0, end: target + (m.group(4) == null ? 0 : double.parse('0.${m.group(4)}'))), duration: const Duration(milliseconds: 700), curve: Motion.ease,
      builder: (_, v, __) => Text('$prefix${decimals == 0 ? NumberFormat.decimalPattern('en_IN').format(v.round()) : fmt.format(v).trim()}', style: style));
  }
}
