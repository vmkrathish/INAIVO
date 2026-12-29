import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/dashboard/dash_kit.dart';
import 'package:inaivo/features/dashboard/dashboard_screen.dart';
import 'package:inaivo/features/dashboard/role_dashboards.dart';

import 'role_parity_test.dart' show Server, officeUser, salesUser, host, size;

const _adminPerms = ['dashboard:read', 'audit:read', 'invoice:manage', 'invoice:read', 'order:read', 'user:read:customer', 'user:create:staff', 'user:create:customer', 'product:write', 'product:approve', 'request:review', 'inventory:read', 'inventory:write'];
const dashAdmin = AuthUser(id: '1', fullName: 'Loganathan Shanmugam', role: 'ADMIN', phone: '1', permissions: [..._adminPerms, 'order:create']);

Map<String, dynamic> _dash({bool empty = false, List<List<Object>>? best, bool activity = true}) => {
  'products': {'total': empty ? 0 : 55, 'approved': empty ? 0 : 51, 'pending': empty ? 0 : 2, 'inactive': empty ? 0 : 1, 'rejected': empty ? 0 : 1},
  'people': {'customers': empty ? 0 : 90, 'officeStaff': 3, 'salesmen': 2, 'admins': 1},
  'stock': {'godownPieces': empty ? 0 : 1272003, 'godownCases': empty ? 0 : 57398, 'godownLoosePieces': empty ? 0 : 111, 'lowStockThresholdCases': 5, 'lowStockCount': 0, 'lowStock': <dynamic>[],
    'byCategory': empty ? <dynamic>[] : [{'name': 'Packaged Drinking Water', 'pieces': 612000}, {'name': 'Dairy, Lassi and Flavoured Milk Beverages (Chilled) in returnable packs', 'pieces': 7353}]},
  'approvals': {'products': 2, 'prices': 1, 'changeRequests': 0, 'stockInwards': 0, 'total': empty ? 0 : 3},
  'sales': empty ? {'hasData': false, 'orders': 0, 'payments': 0, 'invoicedTotal': '0.00', 'collectedTotal': '0.00'}
    : {'hasData': true, 'orders': 1, 'payments': 3, 'invoicedTotal': '13994.00', 'draftTotal': '4200.00', 'draftCount': 4, 'collectedTotal': '8500.00'},
  'bestSellers': [for (final (i, b) in (best ?? (empty ? <List<Object>>[] : [['Bisleri 1L', 96], ['Bisleri 10L', 4]])).indexed) {'productId': 'p$i', 'productCode': 'C$i', 'name': b[0], 'pieces': b[1]}],
  'recentActivity': activity ? (empty ? <dynamic>[] : [{'at': '2026-12-15T07:52:00Z', 'actor': 'Rathish', 'text': 'added a product'}, {'at': '2026-12-15T07:30:00Z', 'actor': 'Rathish', 'text': 'rejected a price'}]) : null,
};
Server _admin({bool empty = false, List<List<Object>>? best}) => Server({
  '/dashboard': _dash(empty: empty, best: best), '/notifications': {'unread': 0, 'items': <dynamic>[]},
  '/requests/counts': {'customerRequestsPending': 1},
  '/customers': {'items': <dynamic>[], 'total': 90, 'limit': 1, 'offset': 0, 'summary': {'totalOutstanding': '5494.00', 'customersWithDues': 2}},
  '/password-reset-requests/count': {'pending': 0},
});

void main() {
  for (final w in [320.0, 390.0, 820.0, 1440.0]) {
    testWidgets('admin dashboard at ${w.toInt()}: grouped KPIs, sales panel, ranked products, no overflow', (t) async {
      size(t, w, 4000);
      final server = _admin(best: [['Bisleri 1L', 96], ['Bisleri 10L', 40], ['Sprite 200 ml', 22], ['Thums Up 750 ml PET', 12], ['Maaza Mango 600 ml with a very long descriptive name that must wrap', 4]]);
      await t.pumpWidget(host(const DashboardScreen(), dashAdmin, server)); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Create Bill'), findsWidgets);               // the primary action leads (it replaced the old Create invoice shortcut), not "Add product"
      expect(find.text('Create invoice'), findsNothing);
      expect(find.text('Create user'), findsOneWidget);
      for (final s in ['Products and inventory', 'Customers and team', 'Waiting for a decision', 'Sales and collections', 'Top products', 'Recent activity']) { expect(find.text(s), findsOneWidget, reason: s); }
      expect(find.text('Quick actions'), findsNothing);
      await t.ensureVisible(find.text('Overall')); await t.tap(find.text('Overall')); await t.pumpAndSettle();
      expect(find.text('Invoiced (issued invoices)'), findsOneWidget);
      expect(find.textContaining('Not counted: 4 draft invoices'), findsOneWidget);
      expect(find.text('Outstanding balances'), findsOneWidget);      // from the customers summary
      expect(find.text('₹5,494.00'), findsWidgets);
      expect(find.textContaining('57,398 Cases'), findsOneWidget);
      expect(find.text('Dairy, Lassi and Flavoured Milk Beverages (Chilled) in returnable packs'), findsOneWidget);   // not truncated
      // ranked, in the order the server sent them, at most five
      final names = ['Bisleri 1L', 'Bisleri 10L', 'Sprite 200 ml', 'Thums Up 750 ml PET'];
      final ys = [for (final n in names) t.getTopLeft(find.text(n).first).dy];
      expect([...ys]..sort(), ys);
      Finder rank(int n) => find.byWidgetPredicate((w) => w is Text && w.semanticsLabel == 'Rank $n');
      expect(rank(5), findsOneWidget);
      expect(rank(6), findsNothing);
    });
  }

  testWidgets('admin dashboard with no data shows honest empty states and no invented figures', (t) async {
    size(t, 390, 4000);
    await t.pumpWidget(host(const DashboardScreen(), dashAdmin, _admin(empty: true))); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    for (final s in ['No sales recorded yet', 'No stock recorded yet', 'No sales data yet', 'No activity yet']) { expect(find.text(s), findsOneWidget, reason: s); }
    expect(find.textContaining('Not counted'), findsNothing);
  });

  testWidgets('admin without audit:read has no activity feed; without request:review no request counts are asked for', (t) async {
    size(t, 390, 4000);
    const limited = AuthUser(id: '1', fullName: 'Limited Admin', role: 'ADMIN', phone: '1', permissions: ['dashboard:read', 'order:read']);
    final server = _admin();
    await t.pumpWidget(host(const DashboardScreen(), limited, server)); await t.pumpAndSettle();
    expect(find.text('Recent activity'), findsNothing);
    expect(find.text('Create invoice'), findsNothing);              // no invoice:manage …
    expect(find.text('View orders'), findsOneWidget);               // … so the primary action falls back to Orders
    expect(find.text('Bill requests to review'), findsNothing);
    expect(find.text('Outstanding balances'), findsNothing);
    expect(server.calls.where((c) => c.path == '/requests/counts' || c.path == '/customers'), isEmpty);
  });

  testWidgets('office dashboard is task-oriented and has no administrator data or actions', (t) async {
    size(t, 390, 4000);
    final server = Server({
      '/notifications': {'unread': 0, 'items': <dynamic>[]}, '/requests/counts': {'customerRequestsPending': 1},
      '/inventory/stock': {'items': <dynamic>[], 'summary': {'totalPieces': 1272003, 'totalCases': 57398, 'totalLoosePieces': 111, 'low': 7, 'outOfStock': 3}},
      '/inventory/inwards': {'items': <dynamic>[], 'total': 2}, '/sales': {'items': <dynamic>[], 'total': 0}, '/customer-requests': {'items': <dynamic>[], 'total': 0},
    });
    await t.pumpWidget(host(const OfficeDashboard(), AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: [...officeUser.permissions, 'order:create']), server)); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Create Bill'), findsOneWidget);
    expect(find.text('Create invoice'), findsNothing);
    expect(find.text('Bill requests to review'), findsNothing);
    expect(find.text('Waiting for the office'), findsOneWidget);
    for (final s in ['Pending approvals', 'Recent activity', 'Create user', 'Sales and collections', 'Top products']) { expect(find.text(s), findsNothing, reason: s); }
    expect(server.calls.where((c) => c.path == '/dashboard' || c.path.contains('audit')), isEmpty);
  });

  testWidgets('salesman dashboard is field-focused: no prices, no admin controls, no admin endpoints', (t) async {
    size(t, 390, 4000);
    final server = Server({
      '/requests/counts': {'customerRequestsPending': 1},
      '/inventory/my-stock': {'vehicle': {'vehicleName': 'Tata Ace', 'registrationNumber': 'TN 30 AB 1234'}, 'flow': [{'availablePieces': 242, 'sold': 118}]},
      '/sales/dashboard': {'today': {'sales': 4, 'pieces': 312}, 'closing': null, 'pendingLoads': 1}, '/sales': {'items': <dynamic>[], 'total': 0}, '/customer-requests': {'items': <dynamic>[], 'total': 0},
    });
    await t.pumpWidget(host(const SalesmanDashboard(), salesUser, server)); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Create Bill'), findsOneWidget);
    expect(find.text('New bill request'), findsNothing);
    expect(find.text('Sales today'), findsOneWidget);
    expect(find.text('312 pieces'), findsOneWidget);
    expect(find.text('Loads waiting'), findsOneWidget);
    expect(find.textContaining('₹'), findsNothing);
    for (final s in ['Create invoice', 'Create user', 'Pending approvals', 'Recent activity', 'Outstanding balances']) { expect(find.text(s), findsNothing, reason: s); }
    expect(server.calls.where((c) => c.path == '/dashboard' || c.path == '/customers'), isEmpty);
  });

  testWidgets('RankBars: a single row, a long name and an empty list all render without overflow', (t) async {
    size(t, 320, 800);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Column(children: [
      RankBars(ranked: true, rows: [RankRow('A very long product name that goes on and on and on and must wrap onto several lines instead of being cut', 5, sub: 'CODE-1')], unit: ' pcs'),
      RankBars(rows: [], empty: Text('nothing here')),
    ])))));
    expect(t.takeException(), isNull);
    expect(find.text('nothing here'), findsOneWidget);
    expect(find.text('5 pcs'), findsOneWidget);
  });

  group('refined visual system', () {
    test('activity colours are decided by the kind of event, deterministically', () {
      expect(activityKind('added a product').tone, DashTone.blue);
      expect(activityKind('rejected a price').tone, DashTone.red);
      expect(activityKind('approved a price').tone, DashTone.amber);
      expect(activityKind('submitted a product change for approval').tone, DashTone.amber);
      expect(activityKind('proposed a price').tone, DashTone.green);
      expect(activityKind('created a user').tone, DashTone.purple);
      expect(activityKind("reset a user's password").tone, DashTone.purple);
      expect(activityKind('recorded stock inward').tone, DashTone.teal);
      expect(activityKind('updated the agency profile').tone, DashTone.slate);
      expect(activityKind('uploaded a file').tone, DashTone.slate);   // "uploaded" must not be read as a stock "load"
      expect(activityKind('added a product').icon, activityKind('added a product').icon);
    });
    testWidgets('a KPI card is tinted in its own colour with a coloured icon container', (t) async {
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: KpiCard('Collected', 5, Icons.check, tone: DashTone.green, hint: 'Confirmed'))));
      final boxes = t.widgetList<Container>(find.byType(Container)).map((c) => c.decoration).whereType<BoxDecoration>().toList();
      expect(boxes.any((b) => b.color == DashTone.green.bg), isTrue);
      expect(boxes.any((b) => b.color == DashTone.green.iconBg), isTrue);
      expect(find.text('Confirmed'), findsOneWidget);
    });
    testWidgets('SplitBar legend names every part and its count, including empty parts', (t) async {
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SplitBar(label: 'x', parts: [('Approved', 51, DashTone.green), ('Rejected', 0, DashTone.red)]))));
      expect(find.textContaining('Rejected'), findsOneWidget); expect(find.text('51'), findsOneWidget);
    });
    testWidgets('low-stock rows name the product and quantity, with a badge', (t) async {
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: WarnList([WarnRow('Bisleri 1L', '30 pcs · 2 cases', 'Low'), WarnRow('Sprite', '5 pcs · 0 cases', 'Under one case', red: true)]))));
      expect(find.text('Bisleri 1L'), findsOneWidget); expect(find.text('UNDER ONE CASE'), findsOneWidget); expect(find.text('LOW'), findsOneWidget);
    });
  });


  testWidgets('admin dashboard: a route can be chosen, asks for that route only and hides the company-wide outstanding figure', (t) async {
    size(t, 820, 4000);
    final srv = Server({
      '/dashboard': _dash(), '/notifications': {'unread': 0, 'items': <dynamic>[]}, '/requests/counts': {'customerRequestsPending': 1}, '/password-reset-requests/count': {'pending': 0},
      '/customers': {'items': <dynamic>[], 'total': 90, 'limit': 1, 'offset': 0, 'summary': {'totalOutstanding': '5494.00', 'customersWithDues': 2}},
      '/routes': [{'id': 'r1', 'name': 'Salem road', 'active': true}, {'id': 'r2', 'name': 'Old route', 'active': false}],
    });
    await t.pumpWidget(host(const DashboardScreen(), dashAdmin, srv)); await t.pumpAndSettle();
    await t.ensureVisible(find.text('Overall')); await t.tap(find.text('Overall')); await t.pumpAndSettle();
    expect(find.byKey(const Key('dashboard-route-filter')), findsOneWidget); expect(find.text('Outstanding balances'), findsOneWidget);
    expect(srv.calls.where((c) => c.path == '/dashboard').every((c) => !c.queryParameters.containsKey('routeId')), isTrue);
    await t.tap(find.byKey(const Key('dashboard-route'))); await t.pumpAndSettle();
    expect(find.text('Old route'), findsNothing);                       // only active routes are offered
    await t.tap(find.text('Salem road').last); await t.pumpAndSettle();
    expect(srv.calls.where((c) => c.path == '/dashboard').last.queryParameters['routeId'], 'r1');
    expect(find.text('Outstanding balances'), findsNothing); expect(find.textContaining('Stock and approvals are company-wide'), findsOneWidget);
  });
}
