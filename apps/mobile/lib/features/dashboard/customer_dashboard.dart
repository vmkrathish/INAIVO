import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/startup_timing.dart';
import '../../data/auth_repository.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

/// Customer palette (same values as the web `.x-cust` theme): every pair is at least 4.5:1 on its background.
class CustomerTheme {
  static const accent = Color(0xFF1D4ED8), accentDark = Color(0xFF1E3A8A), bar = Color(0xFF93C5FD), grid = Color(0xFFE2E8F0), muted = Color(0xFF475569), tint = Color(0xFFEFF6FF), settled = Color(0xFF166534);
  static const slices = [Color(0xFF1D4ED8), Color(0xFF0E7490), Color(0xFF7C3AED), Color(0xFFB45309), Color(0xFFBE185D), Color(0xFF4D7C0F), Color(0xFF475569)];
}

const _periods = <(String?, String)>[('7d', 'Last 7 days'), ('4w', 'Last 4 weeks'), ('2m', 'Last 2 months')];
final customerDashboardProvider = FutureProvider.autoDispose.family<Json, String>((ref, period) => ref.watch(apiProvider).map('/customer/dashboard?period=$period'));

String _greeting() { final h = DateTime.now().hour; return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening'; }
double _d(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

class CustomerDashboardScreen extends ConsumerStatefulWidget {
  const CustomerDashboardScreen({super.key});
  @override ConsumerState<CustomerDashboardScreen> createState() => _CustomerDashboardState();
}
class _CustomerDashboardState extends ConsumerState<CustomerDashboardScreen> {
  String _period = '7d';
  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authUserProvider)!, first = user.fullName.split(' ').first, q = ref.watch(customerDashboardProvider(_period));
    if (q.hasValue) startupMark('T8 dashboard figures loaded');
    return PageScaffold(title: '${_greeting()}, $first', subtitle: 'Your orders, invoices and what you owe SRS Agency.',
      actions: [FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44), backgroundColor: CustomerTheme.accent), onPressed: () => context.go('/shop'), icon: const Icon(Icons.shopping_cart_outlined), label: const Text('Order now'))],
      child: AsyncView<Json>(value: q, onRetry: () => ref.invalidate(customerDashboardProvider(_period)), builder: (d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _BalanceCard(b: Map<String, dynamic>.from(d['balance'] as Map)), const SizedBox(height: 16),
        const Text('Your purchases', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: CustomerTheme.accentDark)), const SizedBox(height: 8),
        ChoiceRow(options: _periods, value: _period, onChanged: (v) => setState(() => _period = v ?? '7d')), const SizedBox(height: 12),
        _Analytics(a: Map<String, dynamic>.from(d['analytics'] as Map)),
        const SizedBox(height: 10), const Text('Placed = requested by you. Confirmed = accepted by the agency. Delivered = handed over. Invoiced = billed. Cancelled and rejected orders are never counted as sales.', style: TextStyle(color: CustomerTheme.muted, fontSize: 12.5)),
      ])));
  }
}


/// A rounded card with a coloured strip on its left edge (a non-uniform Border cannot be combined with a radius).
class _Accented extends StatelessWidget {
  final Color accent, fill, edge; final double radius; final EdgeInsets padding; final Widget child;
  const _Accented({required this.accent, required this.fill, required this.edge, required this.radius, required this.padding, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(radius), border: Border.all(color: edge)),
    clipBehavior: Clip.antiAlias,
    child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Container(width: 5, color: accent), Expanded(child: Padding(padding: padding, child: child))])));
}

class _BalanceCard extends StatelessWidget {
  final Json b;
  const _BalanceCard({required this.b});
  @override
  Widget build(BuildContext context) {
    final owes = _d(b['outstanding']) > 0, open = rows(b['openInvoices']), count = n(b['openInvoiceCount']);
    return _Accented(accent: CustomerTheme.accent, fill: CustomerTheme.tint, edge: const Color(0xFFBFDBFE), radius: 14, padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('OUTSTANDING BALANCE', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CustomerTheme.muted, letterSpacing: .5)),
        Semantics(label: 'Outstanding balance ${money(b['outstanding'])}', child: Text(money(b['outstanding']), key: const ValueKey('outstanding-balance'), style: TextStyle(fontSize: 36, fontWeight: FontWeight.w800, color: owes ? CustomerTheme.accentDark : CustomerTheme.settled))),
        Text(owes ? '$count unpaid ${count == 1 ? 'invoice' : 'invoices'}' : 'You are all settled. Thank you!', style: const TextStyle(color: CustomerTheme.muted)),
        const SizedBox(height: 12),
        Wrap(spacing: 28, runSpacing: 8, children: [_kv('Total billed', money(b['totalBilled'])), _kv('Paid', money(b['paid'])), _kv('Overdue', b['overdueTracked'] == true ? 'see invoices' : 'No due dates set')]),
        if (open.isNotEmpty) ...[const SizedBox(height: 12), Container(decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFDBEAFE))), child: Column(children: [
          for (final i in open) InkWell(onTap: () => context.go('/invoices/${i['id']}'), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(s(i['invoiceNumber'], 'Invoice'), style: const TextStyle(fontWeight: FontWeight.w600)), Text(s(i['invoiceDate']).split('T').first, style: const TextStyle(color: CustomerTheme.muted, fontSize: 12))])),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [Text(money(i['balance']), style: const TextStyle(fontWeight: FontWeight.w600)), Text('of ${money(i['total'])}', style: const TextStyle(color: CustomerTheme.muted, fontSize: 12))]),
          ]))),
        ]))],
        const SizedBox(height: 10), OutlinedButton.icon(onPressed: () => context.go('/invoices'), icon: const Icon(Icons.receipt_long_outlined, size: 18), label: const Text('All invoices & payments')),
      ]));
  }
  Widget _kv(String k, String v) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(k, style: const TextStyle(fontSize: 12, color: CustomerTheme.muted)), Text(v, style: const TextStyle(fontWeight: FontWeight.w600))]);
}

class _Analytics extends StatelessWidget {
  final Json a;
  const _Analytics({required this.a});
  @override
  Widget build(BuildContext context) {
    final t = Map<String, dynamic>.from(a['totals'] as Map), trend = rows(a['trend']), cats = rows(a['byCategory']), top = rows(a['topProducts']);
    final empty = trend.every((p) => _d(p['invoiced']) == 0 && _d(p['ordered']) == 0);
    final w = MediaQuery.of(context).size.width, tiles = [
      _tile('Invoiced sales', money(t['invoicedSales']), '${n(t['invoiceCount'])} invoices', CustomerTheme.accent),
      _tile('Orders placed', '${n(t['ordersPlaced'])}', 'worth ${money(t['ordersPlacedValue'])}', const Color(0xFF0E7490)),
      _tile('Confirmed', '${n(t['ordersConfirmed'])}', 'accepted by the agency', const Color(0xFF6D28D9)),
      _tile('Delivered', '${n(t['ordersDelivered'])}', n(t['ordersCancelled']) > 0 ? '${n(t['ordersCancelled'])} cancelled (not counted)' : 'completed deliveries', const Color(0xFF334155)),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 10, runSpacing: 10, children: [for (final x in tiles) SizedBox(width: w >= 700 ? (w - 80) / 4 : (w - 52) / 2, child: x)]), const SizedBox(height: 14),
      SectionCard(title: 'Purchase trend', subtitle: '${s(a['from'])} to ${s(a['to'])}', child: empty
        ? const Padding(padding: EdgeInsets.all(12), child: Text('No purchases in this period. Orders you place will appear here.', style: TextStyle(color: CustomerTheme.muted)))
        : Column(children: [
            SizedBox(height: 190, child: Semantics(label: 'Purchase trend chart', child: CustomPaint(size: Size.infinite, painter: TrendPainter([for (final p in trend) (s(p['label']), _d(p['invoiced']), _d(p['ordered']))])))),
            const SizedBox(height: 6), const Wrap(spacing: 16, children: [_Key(CustomerTheme.accent, 'Invoiced sales'), _Key(CustomerTheme.bar, 'Orders placed')]),
          ])), const SizedBox(height: 14),
      SectionCard(title: 'By category', subtitle: a['contributionSource'] == 'INVOICED' ? 'Share of invoiced sales' : 'Share of orders placed', child: cats.where((c) => _d(c['amount']) > 0).isEmpty
        ? const Padding(padding: EdgeInsets.all(12), child: Text('Your category mix appears after your first purchase.', style: TextStyle(color: CustomerTheme.muted)))
        : Column(children: [
            Row(children: [
              SizedBox(width: 120, height: 120, child: CustomPaint(painter: DonutPainter([for (final c in cats) _d(c['amount'])]))), const SizedBox(width: 16),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (var i = 0; i < cats.length; i++) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: CustomerTheme.slices[i % CustomerTheme.slices.length], borderRadius: BorderRadius.circular(3))), const SizedBox(width: 8),
                Expanded(child: Text(s(cats[i]['name']), overflow: TextOverflow.ellipsis)), Text(money(cats[i]['amount']), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5))]))])),
            ]),
            if (top.isNotEmpty) ...[const Divider(height: 24), for (final p in top) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [Expanded(child: Text(s(p['name']), overflow: TextOverflow.ellipsis)), Text(money(p['amount']), style: const TextStyle(fontWeight: FontWeight.w600))]))],
          ])),
    ]);
  }
  Widget _tile(String label, String value, String hint, Color c) => _Accented(accent: c, fill: Colors.white, edge: const Color(0xFFE2E8F0), radius: 12, padding: const EdgeInsets.all(14),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: const TextStyle(fontSize: 12.5, color: CustomerTheme.muted)), const SizedBox(height: 2), FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))), Text(hint, style: const TextStyle(fontSize: 11.5, color: CustomerTheme.muted))]));
}

class _Key extends StatelessWidget {
  final Color c; final String t;
  const _Key(this.c, this.t);
  @override Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))), const SizedBox(width: 6), Text(t, style: const TextStyle(fontSize: 12.5, color: CustomerTheme.muted))]);
}

/// Orders placed as bars, invoiced sales as a line. Points are (label, invoiced, ordered).
class TrendPainter extends CustomPainter {
  final List<(String, double, double)> pts;
  TrendPainter(this.pts);
  @override
  void paint(Canvas canvas, Size size) {
    const l = 40.0, b = 24.0, t = 8.0, r = 6.0;
    final maxV = math.max(1.0, pts.fold<double>(0, (m, p) => math.max(m, math.max(p.$2, p.$3))));
    double y(double v) => t + (size.height - t - b) * (1 - v / maxV);
    double x(int i) => pts.length > 1 ? l + i * (size.width - l - r) / (pts.length - 1) : l + (size.width - l - r) / 2;
    final grid = Paint()..color = CustomerTheme.grid..strokeWidth = 1;
    for (final f in [0.0, 0.5, 1.0]) { canvas.drawLine(Offset(l, y(f * maxV)), Offset(size.width - r, y(f * maxV)), grid); _text(canvas, f * maxV >= 1000 ? '${(f * maxV / 1000).round()}k' : '${(f * maxV).round()}', Offset(l - 6, y(f * maxV) - 6), right: true); }
    final bw = math.max(6.0, math.min(28.0, (size.width - l - r) / pts.length * 0.5)), barP = Paint()..color = CustomerTheme.bar;
    for (var i = 0; i < pts.length; i++) { canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x(i) - bw / 2, y(pts[i].$3), x(i) + bw / 2, size.height - b), const Radius.circular(3)), barP); }
    final path = Path(); for (var i = 0; i < pts.length; i++) { i == 0 ? path.moveTo(x(i), y(pts[i].$2)) : path.lineTo(x(i), y(pts[i].$2)); }
    canvas.drawPath(path, Paint()..color = CustomerTheme.accent..style = PaintingStyle.stroke..strokeWidth = 2.5..strokeJoin = StrokeJoin.round..strokeCap = StrokeCap.round);
    for (var i = 0; i < pts.length; i++) { canvas.drawCircle(Offset(x(i), y(pts[i].$2)), 3.5, Paint()..color = CustomerTheme.accent); if (pts.length <= 8 || i.isEven) _text(canvas, pts[i].$1, Offset(x(i), size.height - 16), center: true); }
  }
  void _text(Canvas c, String s, Offset o, {bool right = false, bool center = false}) {
    final tp = TextPainter(text: TextSpan(text: s, style: const TextStyle(fontSize: 10, color: CustomerTheme.muted)), textDirection: TextDirection.ltr)..layout();
    tp.paint(c, Offset(right ? o.dx - tp.width : center ? o.dx - tp.width / 2 : o.dx, o.dy));
  }
  @override bool shouldRepaint(TrendPainter o) => o.pts != pts;
}

class DonutPainter extends CustomPainter {
  final List<double> values;
  DonutPainter(this.values);
  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<double>(0, (a, b) => a + b); if (total <= 0) return;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: math.min(size.width, size.height) / 2 - 8);
    var start = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * 2 * math.pi;
      canvas.drawArc(rect, start, sweep, false, Paint()..color = CustomerTheme.slices[i % CustomerTheme.slices.length]..style = PaintingStyle.stroke..strokeWidth = 16);
      start += sweep;
    }
  }
  @override bool shouldRepaint(DonutPainter o) => o.values != values;
}
