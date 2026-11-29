import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/hover.dart';
import '../../widgets/kit.dart';
import 'role_dashboards.dart';
import 'customer_dashboard.dart';
import '../admin/password_resets_screen.dart' show passwordResetCountProvider;
import '../shell/notifications.dart';

/// Real figures from GET /dashboard: nothing here is estimated or filled in by the app.
final dashboardProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) => ref.watch(apiProvider).map('/dashboard'));

String _greeting() { final h = DateTime.now().hour; return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening'; }
Map<String, dynamic> _m(Object? o) => (o as Map).cast<String, dynamic>();
List<Map<String, dynamic>> _l(Object? o) => ((o as List?) ?? const []).cast<Map<String, dynamic>>();

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider);
    if (user == null) return const SizedBox.shrink();   // the session just ended: the router is already sending the person to sign-in
    final first = user.fullName.split(' ').first;
    if (user.role == 'CUSTOMER') return const CustomerDashboardScreen();
    if (user.role == 'OFFICE_STAFF') return const OfficeDashboard();      // each role lands on its own dashboard, as on the web
    if (user.role == 'SALESMAN') return const SalesmanDashboard();
    if (!user.can('dashboard:read')) {
      return PageScaffold(title: '${_greeting()}, $first', subtitle: 'Browse the approved catalogue from the menu.', child: SectionCard(child: Column(children: [
        const EmptyState(title: 'Welcome to INAIVO', body: 'Your dashboard is for agency staff. You can browse the approved product catalogue.', icon: Icons.inventory_2_outlined),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(160, 46)), onPressed: () => context.go('/products'), child: const Text('View products')),
      ])));
    }
    final q = ref.watch(dashboardProvider);
    return PageScaffold(
      title: '${_greeting()}, $first', subtitle: 'Here is what is happening across your agency right now.',
      actions: [
        if (user.can('product:write')) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/products/new'), icon: const Icon(Icons.add), label: const Text('Add product')),
        if (user.can('user:create:staff') || user.can('user:create:customer')) OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/users/new'), icon: const Icon(Icons.group_add_outlined), label: const Text('Create user')),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (user.can('product:write')) const NotificationsCard(),
        AsyncView<Map<String, dynamic>>(value: q, onRetry: () => ref.invalidate(dashboardProvider), builder: (d) => _Body(d: d, user: user, resetCount: user.can('user:reset-password') ? (ref.watch(passwordResetCountProvider).valueOrNull ?? 0) : 0)),
      ]),
    );
  }
}

/// One colour treatment per metric: a soft tinted tile, a strong accent for the icon and the left edge. Same palette as the web dashboard.
class DashAccent {
  final Color fg, bg;
  const DashAccent(this.fg, this.bg);
  static const green = DashAccent(Color(0xFF1F7A3D), Color(0xFFE8F4EC));
  static const teal = DashAccent(Color(0xFF0F766E), Color(0xFFE3F3F1));
  static const violet = DashAccent(Color(0xFF6D4BC4), Color(0xFFEFEAFB));
  static const blue = DashAccent(Color(0xFF1F5FBF), Color(0xFFE6EFFB));
  static const rose = DashAccent(Color(0xFFBE3A5B), Color(0xFFFBE9EE));
  static const slate = DashAccent(Color(0xFF475569), Color(0xFFEAEFF4));
  static const amber = DashAccent(Color(0xFFB45309), Color(0xFFFDF1DC));
}

/// The smaller lines under the godown total: whole cases (each product in its own pack size) and the loose pieces left over.
List<String> godownSplitLines(Map<String, dynamic> stock) => [
  '${whole((stock['godownCases'] as num?) ?? 0)} Cases (mixed packs)',
  '${whole((stock['godownLoosePieces'] as num?) ?? 0)} Loose Pieces',
];

class _Stat extends StatelessWidget {
  final String label; final Object value; final IconData icon; final String hint; final String? to; final DashAccent accent; final List<String> extraLines;
  const _Stat(this.label, this.value, this.icon, this.hint, {this.to, this.accent = DashAccent.green, this.extraLines = const []});
  @override
  Widget build(BuildContext context) {
    final compact = Screen.isPhone(MediaQuery.sizeOf(context).width);
    return Semantics(label: '$label: ${value is num ? whole(value) : value}', child: HoverLift(enabled: to != null, radius: 14, lift: 1, shadow: kHoverShadowStat, child: Material(
      color: accent.bg, borderRadius: BorderRadius.circular(14), clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: to == null ? null : () => context.go(to!), child: Container(
        padding: EdgeInsets.fromLTRB(compact ? 12 : 16, compact ? 12 : 14, compact ? 10 : 14, compact ? 12 : 14),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: accent.fg, width: 4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Container(width: 34, height: 34, decoration: BoxDecoration(color: accent.fg, borderRadius: BorderRadius.circular(10)), child: Icon(icon, color: Colors.white, size: 19)),
            const SizedBox(width: 8),
            Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: accent.fg, fontSize: compact ? 12 : 13, fontWeight: FontWeight.w600, height: 1.2))),
          ]),
          const SizedBox(height: 10),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value is num ? whole(value) : '$value', style: TextStyle(fontSize: compact ? 26 : 30, fontWeight: FontWeight.w700, color: InaivoColors.ink, height: 1.05))),
          const SizedBox(height: 4),
          Text(hint, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11.5, height: 1.25)),
          for (final l in extraLines) Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 11, height: 1.25)),
        ]),
      )),
    )));
  }
}

class _Body extends StatelessWidget {
  final Map<String, dynamic> d; final AuthUser user; final int resetCount;
  const _Body({required this.d, required this.user, this.resetCount = 0});
  @override
  Widget build(BuildContext context) {
    final products = _m(d['products']), people = _m(d['people']), stock = _m(d['stock']), approvals = _m(d['approvals']), sales = _m(d['sales']);
    final low = _l(stock['lowStock']), cats = _l(stock['byCategory']), best = _l(d['bestSellers']);
    final activity = d['recentActivity'] == null ? null : _l(d['recentActivity']);
    final threshold = stock['lowStockThresholdCases'];
    final pendingTotal = approvals['total'] as int;
    final stats = <Widget>[
      _Stat('Total products', products['total'], Icons.inventory_2_outlined, '${products['pending']} pending · ${products['inactive']} inactive', to: '/products', accent: DashAccent.teal),
      _Stat('Active products', products['approved'], Icons.check_circle_outline, 'Approved and on sale', to: '/products', accent: DashAccent.green),
      _Stat('Customers', people['customers'], Icons.storefront_outlined, 'Active shops', to: '/customers', accent: DashAccent.violet),
      _Stat('Office staff', people['officeStaff'], Icons.badge_outlined, 'Active accounts', to: '/office-staff', accent: DashAccent.blue),
      _Stat('Salesmen', people['salesmen'], Icons.local_shipping_outlined, 'Active accounts', to: '/salesmen', accent: DashAccent.rose),
      _Stat('Godown stock', stock['godownPieces'], Icons.warehouse_outlined, 'Pieces on hand', accent: DashAccent.slate, extraLines: godownSplitLines(stock)),
      _Stat('Low-stock products', stock['lowStockCount'], Icons.warning_amber_outlined, 'Under $threshold cases in the godown', accent: (stock['lowStockCount'] as int) > 0 ? DashAccent.amber : DashAccent.green),
      _Stat('Pending approvals', pendingTotal, Icons.schedule, '${approvals['products']} products · ${approvals['prices']} prices · ${approvals['changeRequests']} changes', to: '/approvals', accent: pendingTotal > 0 ? DashAccent.amber : DashAccent.green),
    ];
    final categoryCard = SectionCard(title: 'Stock by category', subtitle: 'Pieces held in the godown', child: (stock['godownPieces'] as int) == 0
      ? const EmptyState(title: 'No stock recorded yet', body: 'Godown stock appears here once stock inward is approved.', icon: Icons.warehouse_outlined)
      : _Bars([for (final c in cats) (c['name'] as String, (c['pieces'] as num).toDouble())]));
    final lowCard = SectionCard(title: 'Low-stock products', subtitle: 'Below $threshold cases in the godown (default rule)', child: low.isEmpty
      ? EmptyState(title: 'Nothing is running low', body: 'Every approved product has at least $threshold cases.', icon: Icons.check_circle_outline)
      : Column(children: [for (final p in low) ListTile(dense: true, contentPadding: EdgeInsets.zero, onTap: () => context.go('/products/${p['productId']}'),
          title: Text(p['name'] as String, style: const TextStyle(fontWeight: FontWeight.w500)), subtitle: Text(p['productCode'] as String),
          trailing: Text('${whole(p['pieces'])} pcs · ${p['cases'] ?? '—'} cases', style: const TextStyle(fontSize: 13)))]));
    final quick = SectionCard(title: 'Quick actions', child: Column(children: [
      if (user.can('product:write')) _Quick(Icons.add, 'Add product', () => context.go('/products/new')),
      if (user.can('user:create:staff') || user.can('user:create:customer')) _Quick(Icons.group_add_outlined, 'Create user', () => context.go('/users/new')),
      if (user.can('user:create:customer')) _Quick(Icons.storefront_outlined, 'Add customer', () => context.go('/users/new?role=CUSTOMER')),
      const _Quick(Icons.move_to_inbox_outlined, 'Record stock inward', null, soon: true),
      _Quick(Icons.inventory_2_outlined, 'View products', () => context.go('/products')),
      _Quick(Icons.apartment_outlined, 'Manage agency profile', () => context.go('/agency')),
    ]));
    final donut = SectionCard(title: 'Product catalogue', subtitle: 'By approval status', child: _Donut([
      ('Approved', (products['approved'] as num).toDouble(), InaivoColors.forest), ('Pending', (products['pending'] as num).toDouble(), const Color(0xFFD49A1A)),
      ('Inactive', (products['inactive'] as num).toDouble(), const Color(0xFF9AA59D)), ('Rejected', (products['rejected'] as num).toDouble(), const Color(0xFFB4412B))]));
    final salesCard = SectionCard(title: 'Sales and collections', subtitle: 'From recorded orders and confirmed payments', child: sales['hasData'] != true
      ? const EmptyState(title: 'No sales recorded yet', body: 'Orders, invoices and payments will be summarised here as soon as they exist. Nothing is estimated.', icon: Icons.trending_up)
      : ResponsiveGrid(maxColumns: 2, phoneColumns: 2, gap: 12, children: [_kv('Orders', '${sales['orders']}'), _kv('Payments received', '${sales['payments']}'), _kv('Invoiced', money(sales['invoicedTotal'])), _kv('Collected', money(sales['collectedTotal']))]));
    final bestCard = SectionCard(title: 'Best-selling products', subtitle: 'By pieces ordered', child: best.isEmpty
      ? const EmptyState(title: 'No sales data yet', body: "The best sellers appear once customers' orders exist.", icon: Icons.emoji_events_outlined)
      : _Bars([for (final b in best) (b['name'] as String, (b['pieces'] as num).toDouble())], unit: ' pcs'));

    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 1000;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (resetCount > 0) Padding(padding: const EdgeInsets.only(bottom: 16), child: Container(
          width: double.infinity, padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: InaivoColors.amberTint, borderRadius: BorderRadius.circular(8)),
          child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('$resetCount password reset ${resetCount == 1 ? 'request is' : 'requests are'} waiting.', style: const TextStyle(color: InaivoColors.amber, fontWeight: FontWeight.w700)),
            TextButton(onPressed: () => context.go('/password-reset-requests'), child: const Text('Review them now'))]))),
        if (pendingTotal > 0 && user.can('product:approve')) Padding(padding: const EdgeInsets.only(bottom: 16), child: Container(
          width: double.infinity, padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: InaivoColors.amberTint, borderRadius: BorderRadius.circular(8)),
          child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('$pendingTotal ${pendingTotal == 1 ? 'item is' : 'items are'} waiting for approval.', style: const TextStyle(color: InaivoColors.amber, fontWeight: FontWeight.w700)),
            TextButton(onPressed: () => context.go('/approvals'), child: const Text('Review them now'))]))),
        ResponsiveGrid(maxColumns: 4, tabletColumns: 3, phoneColumns: 2, gap: 12, children: stats),
        const SizedBox(height: 18),
        if (wide) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 2, child: Column(children: [categoryCard, const SizedBox(height: 18), lowCard])), const SizedBox(width: 18),
          Expanded(child: Column(children: [quick, const SizedBox(height: 18), donut])),
        ]) else Column(children: [categoryCard, const SizedBox(height: 16), lowCard, const SizedBox(height: 16), quick, const SizedBox(height: 16), donut]),
        const SizedBox(height: 18),
        ResponsiveGrid(maxColumns: 2, gap: 18, children: [salesCard, bestCard]),
        if (user.can('audit:read')) ...[const SizedBox(height: 18), SectionCard(title: 'Recent activity', subtitle: 'The latest actions by your team', child: activity == null || activity.isEmpty
          ? const EmptyState(title: 'No activity yet', icon: Icons.schedule)
          : Column(children: [for (final a in activity) Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.only(top: 6, right: 10), child: CircleAvatar(radius: 4, backgroundColor: InaivoColors.forest)),
              Expanded(child: Text.rich(TextSpan(children: [TextSpan(text: '${a['actor']} ', style: const TextStyle(fontWeight: FontWeight.w700)), TextSpan(text: '${a['text']}')]))),
              Padding(padding: const EdgeInsets.only(left: 10), child: Text(dateText(a['at'], time: true), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12)))]))]))],
      ]);
    });
  }

  static Widget _kv(String k, String v) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(k, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), Text(v, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600))]);
}

class _Quick extends StatelessWidget {
  final IconData icon; final String label; final VoidCallback? onTap; final bool soon;
  const _Quick(this.icon, this.label, this.onTap, {this.soon = false});
  @override
  Widget build(BuildContext context) => ListTile(dense: true, minTileHeight: 46, contentPadding: const EdgeInsets.symmetric(horizontal: 4), enabled: !soon, onTap: onTap,
    leading: Icon(icon, color: soon ? InaivoColors.lineStrong : InaivoColors.forest), title: Text(label), trailing: soon ? const StatusChip('Soon') : const Icon(Icons.chevron_right, size: 20));
}

class _Bars extends StatelessWidget {
  final List<(String, double)> rows; final String unit;
  const _Bars(this.rows, {this.unit = ''});
  @override
  Widget build(BuildContext context) {
    final max = rows.fold<double>(0, (m, r) => math.max(m, r.$2));
    return Column(children: [for (final (label, v) in rows) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
      SizedBox(width: 96, child: Text(label, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
      Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: max == 0 ? 0 : v / max, minHeight: 10, color: InaivoColors.forest, backgroundColor: InaivoColors.sunk))),
      SizedBox(width: 74, child: Text('${whole(v)}$unit', textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500))),
    ]))]);
  }
}

class _Donut extends StatelessWidget {
  final List<(String, double, Color)> parts;
  const _Donut(this.parts);
  @override
  Widget build(BuildContext context) {
    final total = parts.fold<double>(0, (s, p) => s + p.$2);
    return Row(children: [
      SizedBox(width: 120, height: 120, child: CustomPaint(painter: _DonutPainter(parts), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(whole(total), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)), const Text('products', style: TextStyle(fontSize: 11, color: InaivoColors.inkMuted))])))),
      const SizedBox(width: 18),
      Expanded(child: Column(children: [for (final p in parts) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: p.$3, borderRadius: BorderRadius.circular(3))), const SizedBox(width: 8),
        Expanded(child: Text(p.$1, style: const TextStyle(fontSize: 13))), Text(whole(p.$2), style: const TextStyle(fontWeight: FontWeight.w600))]))])),
    ]);
  }
}

class _DonutPainter extends CustomPainter {
  final List<(String, double, Color)> parts;
  _DonutPainter(this.parts);
  @override
  void paint(Canvas canvas, Size size) {
    final total = parts.fold<double>(0, (s, p) => s + p.$2);
    final rect = Offset.zero & size, stroke = 16.0, r = Rect.fromLTWH(stroke / 2, stroke / 2, rect.width - stroke, rect.height - stroke);
    final base = Paint()..style = PaintingStyle.stroke..strokeWidth = stroke..color = InaivoColors.sunk;
    canvas.drawArc(r, 0, math.pi * 2, false, base);
    if (total == 0) return;
    var start = -math.pi / 2;
    for (final p in parts) {
      if (p.$2 == 0) continue;
      final sweep = p.$2 / total * math.pi * 2;
      canvas.drawArc(r, start, sweep, false, Paint()..style = PaintingStyle.stroke..strokeWidth = stroke..color = p.$3);
      start += sweep;
    }
  }
  @override bool shouldRepaint(_DonutPainter o) => o.parts != parts;
}
