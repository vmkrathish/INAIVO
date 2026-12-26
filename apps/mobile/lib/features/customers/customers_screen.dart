import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../data/auth_repository.dart';
import '../../design/brand.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import 'phone_dial.dart';
import '../users/discount_policy_card.dart';

/// Turns a failed Customers request into something the person can act on (same wording and rules as the web app's customerError):
///  - code NOT_FOUND  -> the customer does not exist, or is not on a route this person may see;
///  - HTTP_ERROR 404  -> the SERVER has no such endpoint (an older API is still running);
///  - FORBIDDEN       -> this account has no access.
/// Network, timeout and server failures keep their own wording.
String customerErrorText(Object e) {
  final f = ApiFailure.from(e);
  if (f.kind != FailureKind.other) return f.message;
  switch (f.code) {
    case 'NOT_FOUND': return 'This customer was not found, or is not on a route you can see.';
    case 'FORBIDDEN': return 'You do not have access to Customers with this account.';
    case 'HTTP_ERROR':
      if (f.message.toLowerCase().contains('not found')) return 'The Customers service is not available on this server yet: it is running an older version of the INAIVO API. Ask the administrator to update the API, then pull down to try again.';
  }
  return f.message;
}

class _CustomerError extends StatelessWidget {
  final Object error; final VoidCallback onRetry;
  const _CustomerError(this.error, this.onRetry);
  @override
  Widget build(BuildContext context) => ErrorPanel(ApiFailure.from(error).kind == FailureKind.other ? ApiFailure(FailureKind.other, customerErrorText(error)) : error, onRetry: onRetry);
}

const _limit = 25, _histLimit = 10;

/// One request, keyed by path + query so every section pages and filters on its own.
final _customerData = FutureProvider.autoDispose.family<Json, (String, String)>((ref, k) =>
    ref.watch(apiProvider).map(k.$1, query: (jsonDecode(k.$2) as Map).cast<String, dynamic>()));
(String, String) _key(String path, Map<String, dynamic> q) => (path, jsonEncode(Map.fromEntries(q.entries.where((e) => e.value != null && '${e.value}'.isNotEmpty).toList()..sort((a, b) => a.key.compareTo(b.key)))));

final _routesProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final r = await ref.watch(apiProvider).list('/routes');
  return rows(r);
});

const _kRouteRetry = '__retry-routes', _kRouteInfo = '__routes-info';   // notes inside the Route list; choosing one never becomes a filter

/// What the Route dropdown offers: All routes, "No route assigned" (staff only: a salesman never sees unrouted customers) and the real ACTIVE routes by id.
/// A failed or slow routes request says so (and can be retried) instead of silently leaving only the first two choices.
List<(String, String)> _routeOptions(AsyncValue<List<Json>> async, bool staff) {
  final routes = (async.valueOrNull ?? const <Json>[]).where((r) => r['active'] != false).toList();
  return [
    ('', 'All routes'),
    if (staff) ('none', 'No route assigned'),
    for (final r in routes) ('${r['id']}', '${r['name']}'),
    if (async.hasError && !async.hasValue) (_kRouteRetry, "Couldn't load routes — tap to retry")
    else if (async.isLoading && !async.hasValue) (_kRouteInfo, 'Loading routes…')
    else if (routes.isEmpty) (_kRouteInfo, 'No routes available'),
  ];
}

const _balanceOptions = <(String, String)>[('', 'All balances'), ('outstanding', 'Outstanding dues'), ('zero', 'Zero balance'), ('credit', 'Credit balance')];

bool _isStaff(WidgetRef ref) => ref.watch(authUserProvider)?.role != 'SALESMAN';

/// Money owed (red) always carries a word as well as a colour.
class _Amount extends StatelessWidget {
  final Object? value;
  const _Amount(this.value);
  @override
  Widget build(BuildContext context) {
    if (value == null) return const Text('—', style: TextStyle(color: InaivoColors.inkMuted));
    final has = (num.tryParse('$value') ?? 0) > 0;
    final color = !has ? InaivoColors.ink : InaivoColors.brick;
    return Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(money(value), style: TextStyle(fontWeight: FontWeight.w600, color: color)),
      if (has) Text('Due', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
    ]);
  }
}

class _Pager extends StatelessWidget {
  final int offset, limit, total; final ValueChanged<int> onPage;
  const _Pager({required this.offset, required this.limit, required this.total, required this.onPage});
  @override
  Widget build(BuildContext context) {
    if (total <= limit) return const SizedBox.shrink();
    final to = (offset + limit).clamp(0, total);
    return Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 8, spacing: 12, children: [
      Text('${offset + 1}–$to of $total', style: const TextStyle(color: InaivoColors.inkMuted)),
      Row(mainAxisSize: MainAxisSize.min, children: [
        OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(100, 44)), onPressed: offset == 0 ? null : () => onPage((offset - limit).clamp(0, total)), child: const Text('Previous')), const SizedBox(width: 8),
        OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(100, 44)), onPressed: offset + limit >= total ? null : () => onPage(offset + limit), child: const Text('Next')),
      ]),
    ]));
  }
}

String _human(String? v) => v == null || v.isEmpty ? '—' : v[0] + v.substring(1).toLowerCase().replaceAll('_', ' ');

// ───────────────────────── List ─────────────────────────

class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({super.key});
  @override ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  String _search = '', _route = '', _status = 'ACTIVE', _balance = '';
  int _offset = 0, _routeNonce = 0;
  Timer? _t;
  final _box = TextEditingController();
  @override void dispose() { _t?.cancel(); _box.dispose(); super.dispose(); }
  Json? _last;   // the last page that loaded, kept on screen (dimmed) while the next filter or page loads
  bool get _filtered => _search.isNotEmpty || _route.isNotEmpty || _balance.isNotEmpty || _status != 'ACTIVE';
  void _clear() => setState(() { _search = _route = _balance = ''; _box.clear(); _status = 'ACTIVE'; _offset = 0; });

  @override
  Widget build(BuildContext context) {
    final staff = _isStaff(ref);
    final canAdd = ref.watch(authUserProvider)?.can('user:create:customer') ?? false;
    final key = _key('/customers', {'limit': _limit, 'offset': _offset, 'search': _search, 'routeId': _route, 'status': _status, 'balance': staff ? _balance : ''});
    final data = ref.watch(_customerData(key));
    if (data.valueOrNull != null) _last = data.valueOrNull;
    final routesAsync = ref.watch(_routesProvider);
    final summary = data.valueOrNull?['summary'] as Map?;
    String stat(String k, {bool moneyValue = false}) => data.hasError ? '—' : summary == null ? '…' : (moneyValue ? money(summary[k]) : whole(summary[k] ?? 0));
    return PageScaffold(
      title: 'Customers', subtitle: 'Manage customer accounts, routes, outstanding balances and transaction history.',
      actions: [if (canAdd) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go('/users/new?role=CUSTOMER'), icon: const Icon(Icons.add), label: const Text('Add customer'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _StatGrid(tiles: (dense) => [
          StatTile('Total active customers', stat('activeCustomers'), Icons.storefront_outlined, hint: summary == null ? null : '${summary['allCustomers'] ?? 0} customers in all', animate: true, dense: dense),
          if (staff) StatTile('Total outstanding balance', stat('totalOutstanding', moneyValue: true), Icons.currency_rupee, hint: 'Owed to the agency on issued invoices', tone: StatTone.danger, animate: true, dense: dense),
          if (staff) StatTile('Total customer credit', stat('totalCredit', moneyValue: true), Icons.account_balance_wallet_outlined, hint: 'Held for customers, owed to them', tone: StatTone.custInfo, animate: true, dense: dense),
          if (staff) StatTile('Customers with outstanding dues', stat('customersWithDues'), Icons.warning_amber_outlined, hint: 'At least one unpaid issued invoice', tone: StatTone.amber, animate: true, dense: dense),
        ]),
        const SizedBox(height: 16),
        SectionCard(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: _box, decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: MediaQuery.sizeOf(context).width < 420 ? 'Search customers' : 'Search name, shop, phone or customer ID'),
            onChanged: (v) { _t?.cancel(); _t = Timer(const Duration(milliseconds: 300), () { if (mounted) setState(() { _search = v.trim(); _offset = 0; }); }); }),
          const SizedBox(height: 10),
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            _drop('Route', _route, _routeOptions(routesAsync, staff), (v) {
              if (v == _kRouteRetry) { ref.invalidate(_routesProvider); setState(() => _routeNonce++); return; }
              if (v == _kRouteInfo) { setState(() => _routeNonce++); return; }   // a note in the list, never a filter: the field shows the real choice again
              setState(() { _route = v; _offset = 0; });
            }, nonce: _routeNonce),
            _drop('Status', _status, const [('', 'All statuses'), ('ACTIVE', 'Active'), ('INACTIVE', 'Inactive'), ('SUSPENDED', 'Suspended')], (v) => setState(() { _status = v; _offset = 0; })),
            if (_filtered) TextButton(onPressed: _clear, child: const Text('Clear filters')),
          ]),
          if (staff) Padding(padding: const EdgeInsets.only(top: 10), child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: SegmentedTabs<String>(
            options: _balanceOptions, value: _balance, onChanged: (v) => setState(() { _balance = v; _offset = 0; })))),
        ])),
        const SizedBox(height: 12),
        _SoftAsync(value: data, last: _last, onRetry: () => ref.invalidate(_customerData(key)), builder: (d) {
          final items = rows(d['items']);
          if (items.isEmpty) {
            return EmptyState(icon: Icons.storefront_outlined, title: _filtered ? 'No customers match these filters' : 'No customers yet',
              body: _filtered ? 'Try a different search, route or status. Filters work together.' : 'Customers added by the agency appear here.');
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _CardGrid(items: items, staff: staff),
            _Pager(offset: _offset, limit: _limit, total: n(d['total']), onPage: (o) => setState(() => _offset = o)),
          ]);
        }),
      ]),
    );
  }

  Widget _drop(String label, String value, List<(String, String)> options, ValueChanged<String> on, {int nonce = 0}) => ConstrainedBox(
    constraints: const BoxConstraints(minWidth: 150, maxWidth: 260),
    child: DropdownButtonFormField<String>(key: ValueKey('$label|$value|$nonce'), isExpanded: true, initialValue: options.any((o) => o.$1 == value) ? value : '', decoration: InputDecoration(labelText: label),
      items: [for (final (v, l) in options) DropdownMenuItem(value: v, child: Text(l, overflow: TextOverflow.ellipsis))], onChanged: (v) => on(v ?? '')));
}

/// The street address and city as saved on the customer, or '' when the customer has none (nothing is invented).
String _addressOf(Map c) => [c['address'], c['city']].map(_real).whereType<String>().join(', ');

/// A record imported without a value can hold a placeholder dash. That is "not recorded", not a name or an address, so it is never shown as one.
String? _real(Object? v) { final t = '${v ?? ''}'.trim(); return t.isEmpty || RegExp(r'^[-–—.\s]+$').hasMatch(t) ? null : t; }

/// Where this customer stands on payment, read only from the two figures the server already sent (nothing is calculated here): dues, credit, settled, or no invoice yet.
/// Null balances (not available) show a dash rather than a made-up "settled".
class _PaymentChip extends StatelessWidget {
  final Map c;
  const _PaymentChip(this.c);
  @override
  Widget build(BuildContext context) {
    if (c['outstanding'] == null) return const Text('—', style: TextStyle(color: InaivoColors.inkMuted));
    if ((num.tryParse('${c['outstanding']}') ?? 0) > 0) return const StatusChip('Dues pending', tone: Tone.bad);
    if ((num.tryParse('${c['creditBalance']}') ?? 0) > 0) return const StatusChip('In credit', tone: Tone.good);
    if (c['lastInvoiceDate'] == null) return const StatusChip('No invoices');
    return const StatusChip('Settled', tone: Tone.good);
  }
}

/// Grey placeholder rows shown while the first page loads (no spinner flash); the real rows replace them.
class _ListSkeleton extends StatelessWidget {
  const _ListSkeleton();
  @override
  Widget build(BuildContext context) => Semantics(label: 'Loading customers', child: Column(children: [
    for (var i = 0; i < 6; i++) Padding(padding: const EdgeInsets.only(bottom: 10), child: Container(height: 64, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFE4E1D6))),
      padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: [
        for (final w in const [.18, .22, .3, .18]) Expanded(flex: (w * 100).round(), child: Padding(padding: const EdgeInsets.only(right: 18), child: Container(height: 12, decoration: BoxDecoration(color: const Color(0xFFEDEBE3), borderRadius: BorderRadius.circular(6))))),
      ]))),
  ]));
}

/// The list area: first load shows a skeleton; a later filter or page change keeps the previous rows on screen, dimmed and not tappable, instead of flashing a spinner;
/// a failure always shows the error (never stale rows); the list and the empty state cross-fade. Reduced motion turns the fades off.
class _SoftAsync extends StatelessWidget {
  final AsyncValue<Json> value; final Json? last; final VoidCallback onRetry; final Widget Function(Json) builder;
  const _SoftAsync({required this.value, required this.last, required this.onRetry, required this.builder});
  @override
  Widget build(BuildContext context) {
    if (value.hasError) return _CustomerError(value.error!, onRetry);
    final d = value.valueOrNull ?? last;
    if (d == null) return const _ListSkeleton();
    final d0 = Motion.reduced(context) ? Duration.zero : Motion.base;
    return AnimatedOpacity(opacity: value.isLoading ? .5 : 1, duration: d0, child: IgnorePointer(ignoring: value.isLoading,
      child: AnimatedSwitcher(duration: d0, child: KeyedSubtree(key: ValueKey(rows(d['items']).isEmpty), child: builder(d)))));
  }
}


// ───────────────────────── List: summary grid and customer cards ─────────────────────────

/// The four summary tiles: two per row on a phone (one only when two genuinely cannot fit), four on a wide screen. Tiles in a row share one height.
class _StatGrid extends StatelessWidget {
  final List<Widget> Function(bool dense) tiles; final int wideCols;
  const _StatGrid({required this.tiles, this.wideCols = 4});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final w = box.maxWidth, cols = w < 240 ? 1 : (w < 860 ? 2 : wideCols), gap = w < 600 ? 10.0 : 14.0;
    final items = tiles(cols == 2);
    return Column(children: [
      for (var i = 0; i < items.length; i += cols) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : gap), child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var k = 0; k < cols; k++) ...[if (k > 0) SizedBox(width: gap), Expanded(child: i + k < items.length ? items[i + k] : const SizedBox())],
      ]))),
    ]);
  });
}

/// Customer cards: one column on a phone, two from 760 px, three on a very wide screen; cards in a row share one height.
class _CardGrid extends StatelessWidget {
  final List<Json> items; final bool staff;
  const _CardGrid({required this.items, required this.staff});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final w = box.maxWidth, cols = w >= 1700 ? 3 : (w >= 760 ? 2 : 1), gap = w < 480 ? 10.0 : 12.0, cardWidth = (w - gap * (cols - 1)) / cols;
    return Column(children: [
      for (var i = 0; i < items.length; i += cols) Padding(padding: EdgeInsets.only(bottom: gap), child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var k = 0; k < cols; k++) ...[if (k > 0) SizedBox(width: gap), Expanded(child: i + k < items.length ? _CustomerCard(items[i + k], staff, cardWidth) : const SizedBox())],
      ]))),
    ]);
  });
}

/// The first letter of the customer or store name, upper-cased; null when there is no name to take it from.
String? customerInitial(Object? name) {
  final t = _real(name?.toString());
  if (t == null) return null;
  final cleaned = t.replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '');
  final src = cleaned.isEmpty ? t : cleaned;
  return String.fromCharCode(src.runes.first).toUpperCase();
}

/// One of four greens, fixed by the initial itself, so a customer keeps the same colour on every rebuild and every device.
int avatarTone(String? initial) => initial == null ? 0 : initial.runes.first % 4;
const _avatarColors = [Color(0xFF0D6E49), Color(0xFF0B6812), Color(0xFF0F766E), Color(0xFF3F7D2A)];

class _Avatar extends StatelessWidget {
  final String? name; final double size;
  const _Avatar(this.name, {this.size = 42});
  @override
  Widget build(BuildContext context) {
    final i = customerInitial(name);
    return ExcludeSemantics(child: Container(key: const ValueKey('customer-avatar'), width: size, height: size, alignment: Alignment.center,
      decoration: BoxDecoration(color: _avatarColors[avatarTone(i)], shape: BoxShape.circle),
      child: i == null ? Icon(Icons.storefront_outlined, size: size * .48, color: Colors.white) : Text(i, style: TextStyle(color: Colors.white, fontSize: size * .43, fontWeight: FontWeight.w700, height: 1))));
  }
}

const _cardLine = Color(0xFFE4E1D6);

/// A labelled value with a small icon: Owner, Phone, Route, Address. A missing value reads "Not recorded", never a blank.
class _Info extends StatelessWidget {
  final IconData icon; final String label; final String? value;
  const _Info(this.icon, this.label, this.value);
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
    Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 13, color: const Color(0xFF5E8A68)), const SizedBox(width: 5),
      Flexible(child: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: .2, color: InaivoColors.inkMuted)))]),
    const SizedBox(height: 3),
    Text(value ?? 'Not recorded', style: value == null ? const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: InaivoColors.inkMuted) : const TextStyle(fontSize: 13.5, height: 1.35, color: InaivoColors.ink)),
  ]);
}

/// One figure in the financial strip. Money owed or held gets a soft tint and a word ("Due" / "Credit"); a zero balance stays neutral.
class _Fin extends StatelessWidget {
  final String label; final Widget value; final Color bg, border, labelColor;
  const _Fin(this.label, this.value, {this.bg = Colors.white, this.border = _cardLine, this.labelColor = InaivoColors.inkMuted});
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9), decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(10)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: .2, color: labelColor)), const SizedBox(height: 4), value]));
}

class _Money extends StatelessWidget {
  final Object? value; final bool credit;
  const _Money(this.value, {this.credit = false});
  @override
  Widget build(BuildContext context) {
    if (value == null) return const Text('—', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 15));
    final has = (num.tryParse('$value') ?? 0) > 0;
    final color = !has ? const Color(0xFF334139) : credit ? const Color(0xFF067647) : const Color(0xFFB42318);
    return Wrap(spacing: 6, runSpacing: 0, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(money(value), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
      if (has) Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1), decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(99)),
        child: Text(credit ? 'Credit' : 'Due', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: .2, color: color))),
    ]);
  }
}

class _CustomerCard extends StatelessWidget {
  final Json c; final bool staff; final double width;   // the card's outer width, from the grid (a LayoutBuilder cannot sit inside the grid's equal-height rows)
  const _CustomerCard(this.c, this.staff, this.width);
  @override
  Widget build(BuildContext context) {
    final name = _real(c['shopName']) ?? _real(c['ownerName']);
    final owes = (num.tryParse('${c['outstanding']}') ?? 0) > 0, credit = (num.tryParse('${c['creditBalance']}') ?? 0) > 0;
    final address = _addressOf(c), inner = width - 30;   // minus the 14 px padding on each side and the 1 px border
    final owner = _Info(Icons.person_outline, 'Owner', _real(c['ownerName'])), phone = _Info(Icons.phone_outlined, 'Phone', _real(c['phone']));
    final route = _Info(Icons.alt_route, 'Route', s(c['routeName'], 'No route')), addr = _Info(Icons.location_on_outlined, 'Address', address.isEmpty ? null : address);
    final out = _Fin('Outstanding', _Money(c['outstanding']), bg: owes ? const Color(0xFFFDF4F2) : Colors.white, border: owes ? const Color(0xFFF3D3CC) : _cardLine, labelColor: owes ? const Color(0xFF9A3A2B) : InaivoColors.inkMuted);
    final cred = _Fin('Credit balance', _Money(c['creditBalance'], credit: true), bg: credit ? const Color(0xFFF1F8F3) : Colors.white, border: credit ? const Color(0xFFCFE6D5) : _cardLine, labelColor: credit ? const Color(0xFF2F6B45) : InaivoColors.inkMuted);
    final lastInvoice = c['lastInvoiceDate'] == null ? 'No invoice yet' : 'Last invoice ${dateText(c['lastInvoiceDate'])}';
    return Semantics(container: true, child: Material(color: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: _cardLine)), clipBehavior: Clip.antiAlias,
      child: InkWell(key: ValueKey('customer-card-${c['id']}'), onTap: () => context.go('/customers/${c['id']}'), child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          _Avatar(name), const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name ?? 'Unnamed customer', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5, height: 1.25)),
            const SizedBox(height: 2), Text(s(c['customerCode']), style: const TextStyle(fontSize: 11.5, color: InaivoColors.inkMuted)),
          ])),
          const SizedBox(width: 8), Align(alignment: Alignment.topRight, child: StatusChip.status(s(c['status'], ''))),
        ]),
        const SizedBox(height: 12),
        Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFFF7F6F0), borderRadius: BorderRadius.circular(10)), child: Builder(builder: (context) {
          if (inner - 24 < 280) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [owner, const SizedBox(height: 10), phone, const SizedBox(height: 10), route, const SizedBox(height: 10), addr]);
          return Column(children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: owner), const SizedBox(width: 14), Expanded(child: phone)]),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: route), const SizedBox(width: 14), Expanded(child: addr)]),
          ]);
        })),
        if (staff) Padding(padding: const EdgeInsets.only(top: 12), child: Builder(builder: (context) {
          final pay = _Fin('Payment', Align(alignment: Alignment.centerLeft, child: _PaymentChip(c)));
          if (inner >= 359) return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: out), const SizedBox(width: 8), Expanded(child: cred), const SizedBox(width: 8), Expanded(child: pay)]));
          return Column(children: [
            IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: out), const SizedBox(width: 8), Expanded(child: cred)])), const SizedBox(height: 8),
            _Fin('Payment', Row(children: [_PaymentChip(c)])),
          ]);
        })),
        const SizedBox(height: 10), const Divider(height: 1, color: _cardLine), const SizedBox(height: 10),
        Row(children: [const Icon(Icons.calendar_today_outlined, size: 13, color: Color(0xFF5E8A68)), const SizedBox(width: 6), Expanded(child: Text(lastInvoice, style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)))]),
      ])))));
  }
}

// ───────────────────────── Profile ─────────────────────────

const _invStatus = {'DRAFT': 'Draft (not issued)', 'ISSUED': 'Issued', 'REVISION_PENDING': 'Revision pending', 'ACKNOWLEDGED': 'Acknowledged', 'CANCELLED': 'Cancelled'};
const _payStatus = <String, (String, Tone)>{'PAID': ('Paid', Tone.good), 'PART_PAID': ('Part paid', Tone.wait), 'UNPAID': ('Unpaid', Tone.bad)};
const _verify = <String, (String, Tone)>{'CONFIRMED': ('Verified', Tone.good), 'PENDING': ('Pending verification', Tone.wait), 'REJECTED': ('Rejected', Tone.bad), 'REVERSED': ('Reversed', Tone.bad)};
const _method = {'CASH': 'Cash', 'UPI': 'UPI', 'BANK_TRANSFER': 'Bank transfer', 'CHEQUE': 'Cheque', 'CARD': 'Card'};
Tone _invTone(String s) => switch (s) { 'ISSUED' => Tone.good, 'DRAFT' || 'REVISION_PENDING' => Tone.wait, 'CANCELLED' => Tone.bad, _ => Tone.info };

// ---- Customer details: profile header, identity tiles, click-to-call -------------------------------------------------------------------------

String _fullAddress(Map u) => [u['address'], u['city'], u['state'], u['postalCode']].map(_real).whereType<String>().join(', ');

/// One labelled, softly green-tinted value: an icon, a secondary-colour label and the value. A missing value is shown by the caller as "Not recorded", never a blank.
class _Tile extends StatelessWidget {
  final IconData icon; final String label; final Widget child;
  const _Tile(this.icon, this.label, this.child);
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(color: const Color(0xFFF4F9F1), border: Border.all(color: const Color(0xFFE1EEDB)), borderRadius: BorderRadius.circular(12)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 13, color: const Color(0xFF5E8A68)), const SizedBox(width: 6),
        Flexible(child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: InaivoColors.inkMuted)))]),
      const SizedBox(height: 3),
      child,
    ]));
}

Widget _tileText(String? v, {String none = 'Not recorded'}) => v == null
  ? Text(none, style: const TextStyle(fontSize: 14, fontStyle: FontStyle.italic, color: InaivoColors.inkMuted))
  : Text(v, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, height: 1.4, color: InaivoColors.ink));

/// The phone number as a tap target that opens the phone's dialler with the number filled in. It never places the call itself.
/// A number that cannot be dialled stays plain text; a missing one reads "Not recorded".
class PhoneValue extends StatelessWidget {
  final String? phone;
  const PhoneValue(this.phone, {super.key});
  Future<void> _call(BuildContext context, Uri uri) async {
    var ok = false;
    try { ok = await dialLauncher(uri); } on Object { ok = false; }
    if (!ok && context.mounted) notify(context, 'Could not open the phone app.', error: true);
  }
  @override
  Widget build(BuildContext context) {
    final shown = _real(phone), uri = dialUri(phone);
    if (shown == null) return _tileText(null);
    if (uri == null) return _tileText(shown);
    return Semantics(button: true, label: 'Call $shown', excludeSemantics: true, child: InkWell(
      key: const ValueKey('customer-phone-link'), borderRadius: BorderRadius.circular(8), onTap: () => _call(context, uri),
      child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 32), child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.call_outlined, size: 16, color: InaivoColors.forest), const SizedBox(width: 6),
        Flexible(child: Text(shown, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: InaivoColors.forest, decoration: TextDecoration.underline, decorationColor: Color(0x660B6812), fontFeatures: [FontFeature.tabularFigures()]))),
      ]))));
  }
}

/// Lays tiles out on [cols] columns; an item with span 2 takes two columns. Rows share a height. Widths are computed, not flexed, so every row lines up.
class _Spans extends StatelessWidget {
  final List<(Widget, int)> items; final int cols; final double gap;
  const _Spans({required this.items, required this.cols, this.gap = 8});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final unit = (box.maxWidth - gap * (cols - 1)) / cols;
    final rows = <List<(Widget, int)>>[]; var used = 0;
    for (final it in items) {
      final span = it.$2.clamp(1, cols);
      if (rows.isEmpty || used + span > cols) { rows.add([]); used = 0; }
      rows.last.add((it.$1, span)); used += span;
    }
    return Column(children: [
      for (var r = 0; r < rows.length; r++) Padding(padding: EdgeInsets.only(top: r == 0 ? 0 : gap), child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var k = 0; k < rows[r].length; k++) ...[if (k > 0) SizedBox(width: gap), SizedBox(width: unit * rows[r][k].$2 + gap * (rows[r][k].$2 - 1), child: rows[r][k].$1)],
      ]))),
    ]);
  });
}

/// The profile band: avatar, name, customer ID and status, the actions, and owner / address tiles. Narrow screens stack it; very narrow screens stack the buttons.
class _ProfileHeader extends StatelessWidget {
  final Json u; final List<Widget> actions;
  const _ProfileHeader(this.u, this.actions);
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final w = box.maxWidth, wide = w >= 720, narrow = w < 330, phone = w < 600;
    final owner = _real(u['ownerName']), address = _fullAddress(u), name = s(u['shopName']);
    final ident = Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      _Avatar(_real(u['shopName']) ?? owner, size: phone ? 46 : 54), const SizedBox(width: 12),
      Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name, style: InaivoType.textTitle.copyWith(fontSize: phone ? 19 : 22, fontWeight: FontWeight.w700, height: 1.2, color: InaivoColors.forest)),
        const SizedBox(height: 2),
        Text(s(u['customerCode']), style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
      ])),
      const SizedBox(width: 10), StatusChip.status(s(u['status'], '')),
    ]);
    final acts = actions.isEmpty ? null : narrow
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = 0; i < actions.length; i++) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: actions[i])])
      : wide || actions.length > 2 ? Wrap(spacing: 8, runSpacing: 8, children: actions)   // three buttons (Create Bill, Edit, Deactivate) wrap instead of being squeezed side by side
      : Row(children: [for (var i = 0; i < actions.length; i++) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: actions[i])]]);
    final tiles = [(_Tile(Icons.person_outline, 'Owner', _tileText(owner, none: 'Owner not recorded')), 1), (_Tile(Icons.place_outlined, 'Address', _tileText(address.isEmpty ? null : address)), 1)];
    return Container(
      width: double.infinity, padding: EdgeInsets.all(phone ? 14 : 18),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: InaivoColors.line)),
      foregroundDecoration: const BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(14)), border: Border(left: BorderSide(color: InaivoColors.forest, width: 4))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (wide) Row(crossAxisAlignment: CrossAxisAlignment.center, children: [Expanded(child: ident), if (acts != null) ...[const SizedBox(width: 16), ConstrainedBox(constraints: BoxConstraints(maxWidth: w * 0.55), child: acts)]])   // the buttons wrap inside this width instead of pushing the header past the edge
        else ...[ident, if (acts != null) ...[const SizedBox(height: 12), acts]],
        const SizedBox(height: 14),
        _Spans(items: tiles, cols: w >= 540 ? 2 : 1, gap: 10),
      ]),
    );
  });
}

/// Customer identity as labelled tiles in four groups: basic identity, contact, location, record. Two columns on a phone, four on a tablet; on a wide screen the last three groups sit side by side.
class _IdentityGrid extends StatelessWidget {
  final Json u;
  const _IdentityGrid(this.u);
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final w = box.maxWidth, cols = w >= 600 ? 4 : 2, side = w >= 1000;
    final owner = _real(u['ownerName']), address = _fullAddress(u);
    String? by(String k, String ts) => '${dateText(u[ts], time: true)}${u[k] != null ? ' by ${u[k]}' : ''}';
    Widget group(String title, List<(Widget, int)> items, int c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: InaivoColors.forest))),
      _Spans(items: items, cols: c),
    ]);
    final basic = group('Basic identity', [
      (_Tile(Icons.person_outline, 'Customer name', _tileText(owner)), 1), (_Tile(Icons.storefront_outlined, 'Shop / business', _tileText(_real(u['shopName']))), 1),
      (_Tile(Icons.tag, 'Customer ID', Text(s(u['customerCode']), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, fontFeatures: [FontFeature.tabularFigures()]))), cols == 2 ? 2 : 1),   // a 16-character ID must not break across lines
      (_Tile(Icons.verified_outlined, 'Account status', Align(alignment: Alignment.centerLeft, child: StatusChip.status(s(u['status'], '')))), 1),
      if (u['gstin'] != null) (_Tile(Icons.receipt_long_outlined, 'GSTIN', _tileText(_real(u['gstin']))), 1),
    ], cols);
    final contact = group('Contact details', [
      (_Tile(Icons.call_outlined, 'Phone', PhoneValue('${u['phone'] ?? ''}')), 1), (_Tile(Icons.mail_outline, 'Email', _tileText(_real(u['email']), none: 'Not available')), 1),
    ], side ? 1 : cols);
    final location = group('Location', [
      (_Tile(Icons.place_outlined, 'Address', _tileText(address.isEmpty ? null : address)), 2), (_Tile(Icons.alt_route, 'Assigned route', _tileText(_real(u['routeName']), none: 'No route')), 2),
    ], side ? 1 : cols);
    final record = group('Record information', [
      (_Tile(Icons.event_outlined, 'Created', _tileText(by('createdByName', 'createdAt'))), 2), (_Tile(Icons.update, 'Last updated', _tileText(by('updatedByName', 'updatedAt'))), 2),
    ], side ? 1 : cols);
    if (!side) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [basic, const SizedBox(height: 14), contact, const SizedBox(height: 14), location, const SizedBox(height: 14), record]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [basic, const SizedBox(height: 14),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: contact), const SizedBox(width: 14), Expanded(child: location), const SizedBox(width: 14), Expanded(child: record)])]);
  });
}

class CustomerDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const CustomerDetailScreen({super.key, required this.id});
  @override ConsumerState<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends ConsumerState<CustomerDetailScreen> {
  String _tab = 'invoices';
  bool _busy = false;

  void _refresh() { ref.invalidate(_customerData); }

  Future<void> _setStatus(String status, String shop) async {
    if (status != 'ACTIVE' && !await confirmDialog(context, title: 'Deactivate $shop?', body: 'They will be signed out and cannot place orders. Their invoices, payments and history are kept exactly as they are.', confirm: 'Deactivate', danger: true)) return;
    setState(() => _busy = true);
    try {
      await ref.read(apiProvider).patch('/customers/${widget.id}', {'status': status});
      _refresh();
      if (mounted) notify(context, status == 'ACTIVE' ? 'Customer activated' : 'Customer deactivated');
    } catch (e) { if (mounted) notify(context, customerErrorText(e), error: true); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider);
    final role = me?.role, staff = role == 'ADMIN' || role == 'OFFICE_STAFF', admin = role == 'ADMIN';
    final c = ref.watch(_customerData(_key('/customers/${widget.id}', const {})));
    return c.when(
      loading: () => const PageScaffold(title: 'Customer', child: LoadingPanel()),
      error: (e, _) => PageScaffold(title: 'Customer', crumbs: const [('Customers', '/customers')], child: _CustomerError(e, () => ref.invalidate(_customerData))),
      data: (u) {
        final canEdit = me != null && (me.can('user:update:customer') || me.can('user:update'));
        final active = u['status'] == 'ACTIVE';
        final canChangeStatus = me != null && me.can('user:update');   // the database refuses a status change from anyone but an administrator, so office staff are not offered it
        final tabs = <(String, String)>[('invoices', 'Invoice history'), if (staff) ('payments', 'Payment history'), ('orders', 'Order history'), if (admin) ('activity', 'Activity')];
        final actionButtons = <Widget>[
          if (me != null && me.can('order:create') && active) FilledButton.icon(key: const Key('profile-create-bill'), style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.go(Uri(path: '/create-bill', queryParameters: {'customer': '${u['id']}', 'q': '${u['customerCode']}'}).toString()), icon: const Icon(Icons.add_shopping_cart), label: const Text('Create Bill')),
          if (canEdit) OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.push('/users/${u['userId']}/edit'), icon: const Icon(Icons.edit_outlined), label: const Text('Edit profile')),
          if (canChangeStatus) active
            ? OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: InaivoColors.brick), onPressed: _busy ? null : () => _setStatus('INACTIVE', s(u['shopName'])), child: const Text('Deactivate'))
            : FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : () => _setStatus('ACTIVE', s(u['shopName'])), child: const Text('Activate')),
        ];
        return PageScaffold(
          title: s(u['shopName']), subtitle: '${(_real(u['ownerName']) ?? 'Owner not recorded')} · ${s(u['customerCode'])}', crumbs: [('Customers', '/customers'), (s(u['shopName']), null)],
          header: _ProfileHeader(u, actionButtons),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!active) Padding(padding: const EdgeInsets.only(bottom: 12), child: InfoBanner(tone: Tone.wait, text: 'This customer is ${s(u['status'], '').toLowerCase()}. They cannot sign in, and the account stays in history.')),
            SectionCard(title: 'Customer identity', child: _IdentityGrid(u)),
            if (staff && canEdit && u['userId'] != null) ...[const SizedBox(height: 16), DiscountPolicyCard(userId: '${u['userId']}')],
            if (staff) ...[const SizedBox(height: 16), _Financials(id: widget.id), const SizedBox(height: 16), _Outstanding(id: widget.id)],
            const SizedBox(height: 16),
            SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Align(alignment: Alignment.centerLeft, child: SegmentedTabs<String>(options: tabs, value: _tab, onChanged: (v) => setState(() => _tab = v))),
              const SizedBox(height: 14),
              switch (_tab) { 'payments' when staff => _Payments(id: widget.id), 'orders' => _Orders(id: widget.id), 'activity' when admin => _Activity(id: widget.id), _ => _Invoices(id: widget.id, staff: staff) },
            ])),
          ]),
        );
      },
    );
  }
}

class _Financials extends ConsumerWidget {
  final String id;
  const _Financials({required this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = _key('/customers/$id/financial-summary', const {});
    return ref.watch(_customerData(key)).when(
      loading: () => const SectionCard(title: 'Financial overview', child: LoadingPanel()),
      error: (e, _) => SectionCard(title: 'Financial overview', child: _CustomerError(e, () => ref.invalidate(_customerData(key)))),
      data: (f) {
        String cnt(Object? v, String noun) => '${n(v)} $noun${n(v) == 1 ? '' : 's'}';
        final due = (num.tryParse('${f['outstanding']}') ?? 0) > 0, credit = (num.tryParse('${f['creditBalance']}') ?? 0) > 0;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Financial overview', style: InaivoType.textHeading.copyWith(fontSize: 17))),
          _StatGrid(wideCols: 3, tiles: (dense) => [
            StatTile('Total invoiced', money(f['totalInvoiced']), Icons.description_outlined, hint: cnt(f['issuedInvoiceCount'], 'issued invoice'), dense: dense, hintLines: 6),
            StatTile('Total amount paid', money(f['totalPaid']), Icons.check_circle_outline, hint: 'Confirmed payments received', valueColor: InaivoColors.forest, dense: dense, hintLines: 6),
            StatTile('Outstanding balance', money(f['outstanding']), Icons.currency_rupee, hint: '${cnt(f['outstandingInvoiceCount'], 'unpaid invoice')}. Owed to the agency.', tone: StatTone.danger, valueColor: due ? InaivoColors.brick : null, dense: dense, hintLines: 6),
            StatTile('Credit balance', money(f['creditBalance']), Icons.account_balance_wallet_outlined, hint: 'Held for the customer. Owed to them, not by them.', tone: StatTone.custInfo, valueColor: credit ? InaivoColors.forest : null, dense: dense, hintLines: 6),
            StatTile('Credit limit (configured)', f['creditLimit'] == null ? 'Not set' : money(f['creditLimit']), Icons.shield_outlined, tone: StatTone.slate, hint: 'Saved on the profile. Not enforced by the workflow, so credit used and remaining are not calculated.', dense: dense, hintLines: 6),
            StatTile('Awaiting verification', money(f['awaitingVerification']), Icons.schedule, hint: '${cnt(f['awaitingVerificationCount'], 'payment')}, not counted as received yet', tone: StatTone.amber, dense: dense, hintLines: 6),
          ]),
          if (n(f['draftInvoiceCount']) > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Not included above: ${cnt(f['draftInvoiceCount'], 'draft invoice')} worth ${money(f['draftInvoiceTotal'])}.', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))),
          if (f['definitions'] is Map) ExpansionTile(tilePadding: EdgeInsets.zero, title: const Text('How these numbers are worked out', style: TextStyle(fontSize: 13.5)), children: [
            for (final e in (f['definitions'] as Map).entries) Padding(padding: const EdgeInsets.only(bottom: 8), child: Align(alignment: Alignment.centerLeft, child: Text.rich(TextSpan(children: [
              TextSpan(text: '${_human('${e.key}'.replaceAllMapped(RegExp(r'[A-Z]'), (m) => '_${m[0]}'))}: ', style: const TextStyle(fontWeight: FontWeight.w600)), TextSpan(text: '${e.value}')])))),
          ]),
        ]);
      },
    );
  }
}

/// A section's rows with its own page/filter state, loaded through [_customerData].
class _Section extends ConsumerStatefulWidget {
  final String id, part; final Map<String, dynamic> params;
  final Widget Function(Json page, Widget pager) builder; final Widget empty;
  const _Section({required this.id, required this.part, this.params = const {}, required this.builder, required this.empty});
  @override ConsumerState<_Section> createState() => _SectionState();
}
class _SectionState extends ConsumerState<_Section> {
  int _offset = 0; String _last = '';
  @override
  Widget build(BuildContext context) {
    final sig = jsonEncode(widget.params);
    if (sig != _last) { _last = sig; _offset = 0; }
    final key = _key('/customers/${widget.id}/${widget.part}', {'limit': _histLimit, 'offset': _offset, ...widget.params});
    return AsyncView<Json>(value: ref.watch(_customerData(key)), onRetry: () => ref.invalidate(_customerData(key)), builder: (d) =>
      rows(d['items']).isEmpty ? widget.empty : widget.builder(d, _Pager(offset: _offset, limit: _histLimit, total: n(d['total']), onPage: (o) => setState(() => _offset = o))));
  }
}

Widget _recordCard(List<Widget> children) => Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12),
  decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(12)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children));
Widget _kv(String k, Widget v) => Padding(padding: const EdgeInsets.only(top: 3), child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [Text('$k:', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), v]));
Widget _tag(Map<String, (String, Tone)> m, Object? k) { if (k == null) return const Text('—'); final e = m['$k']; return StatusChip(e?.$1 ?? _human('$k'), tone: e?.$2 ?? Tone.neutral); }
void _openInvoice(BuildContext c, Object? id) => c.go('/invoices/$id');

class _Outstanding extends StatelessWidget {
  final String id;
  const _Outstanding({required this.id});
  @override
  Widget build(BuildContext context) => SectionCard(title: 'Outstanding invoices', subtitle: 'Issued invoices with money still owed', child: _Section(id: id, part: 'invoices', params: const {'outstanding': 'true'},
    empty: const EmptyState(icon: Icons.check_circle_outline, title: 'Nothing outstanding', body: 'Every issued invoice for this customer is fully paid.'),
    builder: (d, pager) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final i in rows(d['items'])) InkWell(onTap: () => _openInvoice(context, i['id']), child: _recordCard([
        Text(s(i['invoiceNumber'], 'Draft'), style: const TextStyle(fontWeight: FontWeight.w700)),
        _kv('Invoice date', Text(dateText(i['invoiceDate']))), _kv('Gross amount', Text(money(i['grandTotal']))), _kv('Amount received', Text(money(i['amountReceived']), style: const TextStyle(color: InaivoColors.forest))),
        _kv('Outstanding', _Amount(i['balance'])), _kv('Payment status', _tag(_payStatus, i['paymentStatus'])),
      ])),
      pager,
    ])));
}

class _Invoices extends StatefulWidget {
  final String id; final bool staff;
  const _Invoices({required this.id, required this.staff});
  @override State<_Invoices> createState() => _InvoicesState();
}
class _InvoicesState extends State<_Invoices> {
  String _search = '', _status = '', _from = '', _to = '', _pay = '';
  Timer? _t;
  @override void dispose() { _t?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final bad = _from.isNotEmpty && _to.isNotEmpty && _from.compareTo(_to) > 0, filtered = _search.isNotEmpty || _status.isNotEmpty || _from.isNotEmpty || _to.isNotEmpty || _pay.isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search invoice number'), onChanged: (v) { _t?.cancel(); _t = Timer(const Duration(milliseconds: 300), () { if (mounted) setState(() => _search = v.trim()); }); }),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ConstrainedBox(constraints: const BoxConstraints(minWidth: 160, maxWidth: 240), child: DropdownButtonFormField<String>(key: ValueKey(_status), isExpanded: true, initialValue: _status, decoration: const InputDecoration(labelText: 'Invoice status'),
          items: [const DropdownMenuItem(value: '', child: Text('All statuses')), for (final e in _invStatus.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _status = v ?? ''))),
        if (widget.staff) ConstrainedBox(constraints: const BoxConstraints(minWidth: 160, maxWidth: 220), child: DropdownButtonFormField<String>(key: ValueKey('pay$_pay'), isExpanded: true, initialValue: _pay, decoration: const InputDecoration(labelText: 'Payment'),
          items: const [DropdownMenuItem(value: '', child: Text('All invoices')), DropdownMenuItem(value: 'unpaid', child: Text('Unpaid / part paid')), DropdownMenuItem(value: 'paid', child: Text('Fully paid'))], onChanged: (v) => setState(() => _pay = v ?? ''))),
        DateRangeRow(from: _from.isEmpty ? null : _from, to: _to.isEmpty ? null : _to, onFrom: (v) => setState(() => _from = v), onTo: (v) => setState(() => _to = v), onClear: () => setState(() { _from = ''; _to = ''; })),
        if (filtered) TextButton(onPressed: () => setState(() { _search = _status = _from = _to = _pay = ''; }), child: const Text('Clear filters')),
      ]),
      if (bad) const Padding(padding: EdgeInsets.only(top: 8), child: InfoBanner(tone: Tone.wait, text: 'The start date is after the end date.')),
      const SizedBox(height: 12),
      _Section(id: widget.id, part: 'invoices', params: {'search': _search, 'status': _status, 'from': bad ? '' : _from, 'to': bad ? '' : _to, if (_pay == 'unpaid') 'outstanding': 'true', if (_pay == 'paid') 'paid': 'true'},
        empty: EmptyState(icon: Icons.description_outlined, title: filtered ? 'No invoices match these filters' : 'No invoices yet', body: filtered ? 'Try a wider date range or another status.' : 'Invoices for this customer appear here.'),
        builder: (d, pager) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final i in rows(d['items'])) InkWell(onTap: () => _openInvoice(context, i['id']), child: _recordCard([
            Row(children: [Expanded(child: Text(s(i['invoiceNumber'], 'Draft (not numbered)'), style: const TextStyle(fontWeight: FontWeight.w700))), StatusChip(_invStatus[i['status']] ?? _human('${i['status']}'), tone: _invTone('${i['status']}'))]),
            _kv('Date', Text(dateText(i['invoiceDate']))), _kv('Products', Text('${n(i['productCount'])}')),
            if (widget.staff) ...[_kv('Invoice amount', Text(money(i['grandTotal']))), _kv('Received', i['amountReceived'] == null ? const Text('—') : Text(money(i['amountReceived']), style: const TextStyle(color: InaivoColors.forest))), _kv('Balance', _Amount(i['balance']))],
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('View / PDF', style: TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w600))),
          ])),
          pager,
        ])),
    ]);
  }
}

class _Payments extends StatefulWidget {
  final String id;
  const _Payments({required this.id});
  @override State<_Payments> createState() => _PaymentsState();
}
class _PaymentsState extends State<_Payments> {
  String _status = '';
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const InfoBanner(tone: Tone.info, text: 'A read-only history. Payments is paused, so nothing can be recorded or changed from here.'), const SizedBox(height: 10),
    Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: DropdownButtonFormField<String>(key: ValueKey(_status), isExpanded: true, initialValue: _status, decoration: const InputDecoration(labelText: 'Verification status'),
      items: [const DropdownMenuItem(value: '', child: Text('All verification states')), for (final e in _verify.entries) DropdownMenuItem(value: e.key, child: Text(e.value.$1))], onChanged: (v) => setState(() => _status = v ?? '')))),
    const SizedBox(height: 12),
    _Section(id: widget.id, part: 'payments', params: {'status': _status},
      empty: EmptyState(icon: Icons.account_balance_wallet_outlined, title: 'No payments recorded', body: _status.isNotEmpty ? 'No payment has this verification status.' : 'Payments received from this customer appear here.'),
      builder: (d, pager) {
        final t = (d['totals'] as Map?) ?? const {};
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final p in rows(d['items'])) _recordCard([
            Row(children: [Expanded(child: Text(money(p['amount']), style: const TextStyle(fontWeight: FontWeight.w700))), _tag(_verify, p['status'])]),
            _kv('Payment date', Text(dateText(p['paidOn'], time: true))),
            _kv('Invoice', p['invoiceId'] == null ? const Text('Not linked') : InkWell(onTap: () => _openInvoice(context, p['invoiceId']), child: Text(s(p['invoiceNumber'], 'Invoice'), style: const TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w600)))),
            _kv('Method', Text(_method['${p['paymentMethod']}'] ?? _human('${p['paymentMethod']}'))), _kv('Reference', Text(s(p['reference']))), _kv('Recorded by', Text(s(p['recordedBy']))),
          ]),
          Padding(padding: const EdgeInsets.only(top: 2), child: Text('Verified ${money(t['confirmed'])} · awaiting verification ${money(t['pending'])}${n(t['rejectedOrReversedCount']) > 0 ? ' · ${n(t['rejectedOrReversedCount'])} rejected or reversed (never counted)' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))),
          pager,
        ]);
      }),
  ]);
}

class _Orders extends StatelessWidget {
  final String id;
  const _Orders({required this.id});
  @override
  Widget build(BuildContext context) => _Section(id: id, part: 'orders',
    empty: const EmptyState(icon: Icons.shopping_cart_outlined, title: 'No orders yet', body: 'Orders from this customer appear here.'),
    builder: (d, pager) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final o in rows(d['items'])) InkWell(onTap: () => context.go('/orders/${o['id']}'), child: _recordCard([
        Row(children: [Expanded(child: Text(s(o['orderNumber']), style: const TextStyle(fontWeight: FontWeight.w700))), StatusChip(_human('${o['status']}'))]),
        _kv('Date', Text(dateText(o['orderDate']))),
        _kv('Products', Text('${n(o['productCount'])} ${n(o['productCount']) == 1 ? 'product' : 'products'}')),
        if (o['products'] != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('${o['products']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        if (o['grandTotal'] != null) _kv('Order value', Text(money(o['grandTotal']))),
        _kv('Confirmation', _tag(const {'CONFIRMED': ('Confirmed', Tone.good), 'AWAITING_CONFIRMATION': ('Awaiting confirmation', Tone.wait), 'CANCELLED': ('Cancelled', Tone.bad)}, o['confirmationStatus'])),
        _kv('Fulfilment', _tag(const {'FULFILLED': ('Fulfilled', Tone.good), 'PARTIAL': ('Partly fulfilled', Tone.wait), 'NOT_STARTED': ('Not started', Tone.neutral), 'CANCELLED': ('Cancelled', Tone.bad)}, o['fulfilmentStatus'])),
      ])),
      pager,
    ]));
}

class _Activity extends StatelessWidget {
  final String id;
  const _Activity({required this.id});
  String _plain(String a) => _human(a.replaceAll(RegExp(r'[._]'), ' ').replaceAllMapped(RegExp(r'\binsert\b', caseSensitive: false), (_) => 'created').replaceAllMapped(RegExp(r'\bupdate\b', caseSensitive: false), (_) => 'updated')
    .replaceAllMapped(RegExp(r'\bdelete\b', caseSensitive: false), (_) => 'removed').replaceAllMapped(RegExp(r'\bauth login\b', caseSensitive: false), (_) => 'signed in').replaceFirst(RegExp(r'^(customers|users|invoices|orders|payments)\s+', caseSensitive: false), ''));
  @override
  Widget build(BuildContext context) => _Section(id: id, part: 'activity',
    empty: const EmptyState(icon: Icons.schedule, title: 'No recorded activity', body: 'Only events the system recorded are shown. Nothing is filled in.'),
    builder: (d, pager) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final a in rows(d['items'])) _recordCard([
        Text('${s(a['area'])} · ${_plain(s(a['action'], ''))}', style: const TextStyle(fontWeight: FontWeight.w600)),
        if (a['changedFields'] is List && (a['changedFields'] as List).isNotEmpty) Text('Changed ${(a['changedFields'] as List).map((f) => _human('$f').toLowerCase()).join(', ')}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        Text('${dateText(a['at'], time: true)}${a['actor'] != null ? ' · ${a['actor']}' : ''}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      ]),
      pager,
    ]));
}
