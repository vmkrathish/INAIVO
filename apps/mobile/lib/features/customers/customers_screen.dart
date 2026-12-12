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

/// Owed (red) and credit (green) always carry a word as well as a colour.
class _Amount extends StatelessWidget {
  final Object? value; final bool credit;
  const _Amount(this.value, {this.credit = false});
  @override
  Widget build(BuildContext context) {
    if (value == null) return const Text('—', style: TextStyle(color: InaivoColors.inkMuted));
    final has = (num.tryParse('$value') ?? 0) > 0;
    final color = !has ? InaivoColors.ink : credit ? InaivoColors.forest : InaivoColors.brick;
    return Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(money(value), style: TextStyle(fontWeight: FontWeight.w600, color: color)),
      if (has) Text(credit ? 'Credit' : 'Due', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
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
        ResponsiveGrid(maxColumns: 4, tabletColumns: 2, phoneColumns: 1, children: [
          StatTile('Total active customers', stat('activeCustomers'), Icons.storefront_outlined, hint: summary == null ? null : '${summary['allCustomers'] ?? 0} customers in all', animate: true),
          if (staff) StatTile('Total outstanding balance', stat('totalOutstanding', moneyValue: true), Icons.currency_rupee, hint: 'Owed to the agency on issued invoices', tone: StatTone.danger, animate: true),
          if (staff) StatTile('Total customer credit', stat('totalCredit', moneyValue: true), Icons.account_balance_wallet_outlined, hint: 'Held for customers, owed to them', tone: StatTone.custInfo, animate: true),
          if (staff) StatTile('Customers with outstanding dues', stat('customersWithDues'), Icons.warning_amber_outlined, hint: 'At least one unpaid issued invoice', tone: StatTone.amber, animate: true),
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
          return LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 1180;   // the Last invoice column only when there is room; it is always on the profile and on the cards
          final cols = [const TableCol('Customer ID', flex: 4), const TableCol('Customer', flex: 2), const TableCol('Shop / business', flex: 3), const TableCol('Contact', flex: 3), const TableCol('Route', flex: 2),
            if (staff) const TableCol('Outstanding', flex: 3, right: true), if (staff) const TableCol('Credit balance', flex: 3, right: true), if (staff) const TableCol('Payment', flex: 3), const TableCol('Status', flex: 2), if (wide) const TableCol('Last invoice', flex: 2)];
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TableHead(columns: cols, minWidth: _customerTableMin),
            for (final c in items) Padding(padding: const EdgeInsets.only(bottom: 10), child: AdaptiveRow(
              columns: cols, minWidth: _customerTableMin, onTap: () => context.go('/customers/${c['id']}'),
              cells: [Text(s(c['customerCode'])), _OwnerCell(c), _ShopCell(c), Text(s(c['phone'])), Text(s(c['routeName'], 'No route')),
                if (staff) _Amount(c['outstanding']), if (staff) _Amount(c['creditBalance'], credit: true), if (staff) _PaymentChip(c), StatusChip.status(s(c['status'], '')),
                if (wide) Text(c['lastInvoiceDate'] == null ? 'No invoice yet' : dateText(c['lastInvoiceDate']))],
              narrow: _NarrowCard(c, staff),
            )),
            _Pager(offset: _offset, limit: _limit, total: n(d['total']), onPage: (o) => setState(() => _offset = o)),
          ]);
          });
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

/// The customer (owner) name, or a quiet "Not recorded" when the record has none.
class _OwnerCell extends StatelessWidget {
  final Map c;
  const _OwnerCell(this.c);
  @override
  Widget build(BuildContext context) { final o = _real(c['ownerName']); return Text(o ?? 'Not recorded', style: o == null ? const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5) : const TextStyle(fontWeight: FontWeight.w600)); }
}

/// The table needs this much width for its columns (about 920 px of list); narrower lists (tablet, small laptop window) show the cards instead of squeezed columns.
const double _customerTableMin = 920;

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

/// Shop name with the address under it (the wide list).
class _ShopCell extends StatelessWidget {
  final Map c;
  const _ShopCell(this.c);
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
    Text(s(c['shopName'])),
    if (_addressOf(c).isNotEmpty) Text(_addressOf(c), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12), maxLines: 2, overflow: TextOverflow.ellipsis),
  ]);
}

class _NarrowCard extends StatelessWidget {
  final Json c; final bool staff;
  const _NarrowCard(this.c, this.staff);
  @override
  Widget build(BuildContext context) => Card(margin: EdgeInsets.zero, child: InkWell(borderRadius: BorderRadius.circular(14), onTap: () => context.go('/customers/${c['id']}'), child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [Expanded(child: Text(s(c['shopName']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5), maxLines: 2, overflow: TextOverflow.ellipsis)), const SizedBox(width: 8), StatusChip.status(s(c['status'], ''))]),
    const SizedBox(height: 2), Text('${_real(c['ownerName']) ?? 'Owner not recorded'} · ${s(c['customerCode'])}', style: const TextStyle(color: InaivoColors.inkMuted)),
    const SizedBox(height: 6), Text('${s(c['phone'])} · ${s(c['routeName'], 'No route')}'),
    if (_addressOf(c).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(_addressOf(c), style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5), maxLines: 2, overflow: TextOverflow.ellipsis)),
    if (staff) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 18, runSpacing: 6, children: [
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [const Text('Outstanding', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12)), _Amount(c['outstanding'])]),
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [const Text('Credit balance', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12)), _Amount(c['creditBalance'], credit: true)]),
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [const Text('Payment', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12)), const SizedBox(height: 2), _PaymentChip(c)]),
    ])),
    Padding(padding: const EdgeInsets.only(top: 6), child: Text(c['lastInvoiceDate'] == null ? 'No invoice yet' : 'Last invoice ${dateText(c['lastInvoiceDate'])}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
  ]))));
}

// ───────────────────────── Profile ─────────────────────────

const _invStatus = {'DRAFT': 'Draft (not issued)', 'ISSUED': 'Issued', 'REVISION_PENDING': 'Revision pending', 'ACKNOWLEDGED': 'Acknowledged', 'CANCELLED': 'Cancelled'};
const _payStatus = <String, (String, Tone)>{'PAID': ('Paid', Tone.good), 'PART_PAID': ('Part paid', Tone.wait), 'UNPAID': ('Unpaid', Tone.bad)};
const _verify = <String, (String, Tone)>{'CONFIRMED': ('Verified', Tone.good), 'PENDING': ('Pending verification', Tone.wait), 'REJECTED': ('Rejected', Tone.bad), 'REVERSED': ('Reversed', Tone.bad)};
const _method = {'CASH': 'Cash', 'UPI': 'UPI', 'BANK_TRANSFER': 'Bank transfer', 'CHEQUE': 'Cheque', 'CARD': 'Card'};
Tone _invTone(String s) => switch (s) { 'ISSUED' => Tone.good, 'DRAFT' || 'REVISION_PENDING' => Tone.wait, 'CANCELLED' => Tone.bad, _ => Tone.info };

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
        return PageScaffold(
          title: s(u['shopName']), subtitle: '${(_real(u['ownerName']) ?? 'Owner not recorded')} · ${s(u['customerCode'])}', crumbs: [('Customers', '/customers'), (s(u['shopName']), null)],
          actions: [
            StatusChip.status(s(u['status'], '')),
            if (canEdit) OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => context.push('/users/${u['userId']}/edit'), icon: const Icon(Icons.edit_outlined), label: const Text('Edit profile')),
            if (canChangeStatus) active
              ? OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: InaivoColors.brick), onPressed: _busy ? null : () => _setStatus('INACTIVE', s(u['shopName'])), child: const Text('Deactivate'))
              : FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: _busy ? null : () => _setStatus('ACTIVE', s(u['shopName'])), child: const Text('Activate')),
          ],
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!active) Padding(padding: const EdgeInsets.only(bottom: 12), child: InfoBanner(tone: Tone.wait, text: 'This customer is ${s(u['status'], '').toLowerCase()}. They cannot sign in, and the account stays in history.')),
            SectionCard(title: 'Customer identity', child: FactList([
              ('Customer name', txt(u['ownerName'])), ('Shop / business', txt(u['shopName'])), ('Customer ID', txt(u['customerCode'])), ('Phone', txt(u['phone'])), ('Email', txt(u['email'], empty: 'Not available')),
              ('Address', txt([u['address'], u['city'], u['state'], u['postalCode']].where((x) => x != null && '$x'.isNotEmpty).join(', '))), if (u['gstin'] != null) ('GSTIN', txt(u['gstin'])),
              ('Assigned route', txt(u['routeName'], empty: 'No route')), ('Account status', Align(alignment: Alignment.centerLeft, child: StatusChip.status(s(u['status'], '')))),
              ('Created', txt('${dateText(u['createdAt'], time: true)}${u['createdByName'] != null ? ' by ${u['createdByName']}' : ''}')),
              ('Last updated', txt('${dateText(u['updatedAt'], time: true)}${u['updatedByName'] != null ? ' by ${u['updatedByName']}' : ''}')),
            ])),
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
          ResponsiveGrid(maxColumns: 3, tabletColumns: 2, phoneColumns: 1, children: [
            StatTile('Total invoiced', money(f['totalInvoiced']), Icons.description_outlined, hint: cnt(f['issuedInvoiceCount'], 'issued invoice')),
            StatTile('Total amount paid', money(f['totalPaid']), Icons.check_circle_outline, hint: 'Confirmed payments received', valueColor: InaivoColors.forest),
            StatTile('Outstanding balance', money(f['outstanding']), Icons.currency_rupee, hint: '${cnt(f['outstandingInvoiceCount'], 'unpaid invoice')}. Owed to the agency.', tone: StatTone.danger, valueColor: due ? InaivoColors.brick : null),
            StatTile('Credit balance', money(f['creditBalance']), Icons.account_balance_wallet_outlined, hint: 'Held for the customer. Owed to them, not by them.', tone: StatTone.custInfo, valueColor: credit ? InaivoColors.forest : null),
            StatTile('Credit limit (configured)', f['creditLimit'] == null ? 'Not set' : money(f['creditLimit']), Icons.shield_outlined, tone: StatTone.slate, hint: 'Saved on the profile. Not enforced by the workflow, so credit used and remaining are not calculated.'),
            StatTile('Awaiting verification', money(f['awaitingVerification']), Icons.schedule, hint: '${cnt(f['awaitingVerificationCount'], 'payment')}, not counted as received yet', tone: StatTone.amber),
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
