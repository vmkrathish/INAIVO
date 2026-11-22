import '../data/live_providers.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../data/api_failure.dart';
import '../data/auth_repository.dart';
import '../design/tokens.g.dart';
import 'brand_loader.dart';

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
class PageScaffold extends StatelessWidget {
  final String title; final String? subtitle; final List<Widget> actions; final Widget child; final List<(String, String?)> crumbs;
  /// Pull down to reload. Off on forms, where reloading could discard what the person has typed.
  final bool refreshable;
  const PageScaffold({super.key, required this.title, this.subtitle, this.actions = const [], required this.child, this.crumbs = const [], this.refreshable = true});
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
    return RefreshIndicator(
      notificationPredicate: (n) => refreshable && n.depth == 0,
      onRefresh: () async {                                        // pull down on any page: what is on screen is read again, the old data stays visible meanwhile
        final messenger = ScaffoldMessenger.maybeOf(context);
        try { await refreshScreen(context); } on Object { messenger?.showSnackBar(const SnackBar(content: Text('Could not refresh. Showing the saved data.'))); }
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(pad, phone ? 16 : 22, pad, 40),
        child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1480), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          band,
          const SizedBox(height: 20),
          child,
        ]))),
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  final String? title; final String? subtitle; final Widget child; final Widget? trailing; final EdgeInsets padding;
  const SectionCard({super.key, this.title, this.subtitle, required this.child, this.trailing, this.padding = const EdgeInsets.all(18)});
  @override
  Widget build(BuildContext context) => Card(margin: EdgeInsets.zero, child: Padding(padding: padding, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    if (title != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title!, style: InaivoType.textHeading.copyWith(fontSize: 16)),
        if (subtitle != null) Text(subtitle!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      ])),
      if (trailing != null) trailing!,
    ])),
    child,
  ])));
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
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(sessionProvider.notifier).expired());   // the session is over: back to sign-in
    }
    return Padding(padding: const EdgeInsets.all(28), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(f.isNetwork ? Icons.cloud_off_outlined : Icons.error_outline, size: 38, color: InaivoColors.brick), const SizedBox(height: 10),
      Text(f.message, textAlign: TextAlign.center), const SizedBox(height: 14),
      if (onRetry != null) OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Try again')),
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
    InputDecoration(labelText: label, hintText: hint, helperText: help, prefixText: prefix, helperMaxLines: 3, errorMaxLines: 4);   // errors wrap under the field instead of being cut to one line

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
      if (_stuck && widget.onRetry != null) Padding(padding: const EdgeInsets.only(top: 12), child: OutlinedButton.icon(onPressed: widget.onRetry, icon: const Icon(Icons.refresh), label: const Text('Try again'))),
    ])));
  }
}
