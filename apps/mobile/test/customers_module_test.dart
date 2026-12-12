import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/customers/customers_screen.dart';
import 'package:inaivo/widgets/kit.dart';

import 'role_parity_test.dart' show Server, adminUser, officeUser, salesUser, host, size;

/// The Customers module on Flutter: list, filters, profile, financials, history, role visibility and the API errors a person can act on.
Map<String, dynamic> cust(String id, String shop, {String status = 'ACTIVE', String? route, String outstanding = '0.00', String credit = '0.00', String? last}) => {
  'id': id, 'userId': 'u$id', 'customerCode': 'CUS-$id', 'ownerName': 'Owner $id', 'shopName': shop, 'phone': '90000$id', 'routeName': route, 'status': status,
  'outstanding': outstanding, 'creditBalance': credit, 'lastInvoiceDate': last,
};
final people = [
  cust('1', 'Alpha Stores', route: 'North', outstanding: '1200.00', last: '2026-11-10'),
  cust('2', 'Beta Mart', route: 'South', credit: '300.00'),
  cust('3', 'Gamma Traders', status: 'INACTIVE'),
];
const summary = {'activeCustomers': 2, 'allCustomers': 3, 'totalOutstanding': '1200.00', 'totalCredit': '300.00', 'customersWithDues': 1};

class CustServer extends Server {
  CustServer({Map<String, Object>? extra}) : super({'/routes': [{'id': 'r1', 'name': 'North'}, {'id': 'r2', 'name': 'South'}], ...?extra});
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody j(Object d, [int c = 200]) => ResponseBody.fromString(jsonEncode(d), c, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.method == 'GET' && o.path == '/customers') {
      calls.add(o);
      final q = o.queryParameters, search = '${q['search'] ?? ''}'.toLowerCase(), status = '${q['status'] ?? ''}', bal = '${q['balance'] ?? ''}';
      final rid = '${q['routeId'] ?? ''}', routeOfId = rid == 'r1' ? 'North' : rid == 'r2' ? 'South' : null;
      final rows = people.where((c) => (status.isEmpty || c['status'] == status) && (search.isEmpty || '${c['shopName']} ${c['ownerName']} ${c['phone']} ${c['customerCode']}'.toLowerCase().contains(search)) &&
        (bal != 'outstanding' || double.parse('${c['outstanding']}') > 0) &&
        (rid.isEmpty || (rid == 'none' ? c['routeName'] == null : c['routeName'] == routeOfId))).toList();
      return j({'items': rows, 'total': rows.length, 'limit': 25, 'offset': 0, 'summary': summary});
    }
    return super.fetch(o, body, cancel);
  }
}

/// CustServer whose GET /routes is scripted: the routes it returns, and an optional first-call failure (to prove the dropdown says so and can retry).
class RouteServer extends CustServer {
  RouteServer({this.routeRows = const [{'id': 'r1', 'name': 'North', 'active': true}, {'id': 'r2', 'name': 'South', 'active': true}], this.failFirst = false});
  final List<Map<String, Object>> routeRows; final bool failFirst; int routeCalls = 0;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method == 'GET' && o.path == '/routes') {
      routeCalls++;
      final h = {Headers.contentTypeHeader: ['application/json']};
      return failFirst && routeCalls == 1 ? ResponseBody.fromString(jsonEncode({'code': 'BOOM', 'message': 'boom'}), 500, headers: h) : ResponseBody.fromString(jsonEncode(routeRows), 200, headers: h);
    }
    return super.fetch(o, body, cancel);
  }
}

final detail = {...cust('1', 'Alpha Stores', route: 'North', outstanding: '1200.00'), 'email': null, 'address': '1 Main Rd', 'city': 'Salem', 'state': 'TN', 'postalCode': '636001', 'gstin': null,
  'createdAt': '2026-01-01T00:00:00Z', 'updatedAt': '2026-02-01T00:00:00Z', 'createdByName': 'Admin', 'updatedByName': null};
const fin = {'totalInvoiced': '5000.00', 'totalPaid': '3800.00', 'outstanding': '1200.00', 'creditBalance': '0.00', 'creditLimit': null, 'awaitingVerification': '100.00', 'awaitingVerificationCount': 1,
  'issuedInvoiceCount': 4, 'outstandingInvoiceCount': 1, 'draftInvoiceCount': 0, 'draftInvoiceTotal': '0.00', 'definitions': {'outstanding': 'Issued total minus confirmed payments.'}};
final invoicesPage = {'items': [{'id': 'i1', 'invoiceNumber': 'SRS/001', 'invoiceDate': '2026-11-10', 'status': 'ISSUED', 'productCount': 3, 'grandTotal': '5000.00', 'amountReceived': '3800.00', 'balance': '1200.00', 'paymentStatus': 'PART_PAID'}], 'total': 1};
final Map<String, Object> profileRoutes = {
  '/customers/1': detail, '/customers/1/financial-summary': fin, '/customers/1/invoices': invoicesPage,
  '/customers/1/payments': {'items': [{'id': 'p1', 'paidOn': '2026-11-11T05:00:00Z', 'invoiceId': 'i1', 'invoiceNumber': 'SRS/001', 'paymentMethod': 'UPI', 'reference': 'R1', 'amount': '3800.00', 'status': 'CONFIRMED', 'recordedBy': 'Office'}],
    'total': 1, 'totals': {'confirmed': '3800.00', 'pending': '100.00', 'rejectedOrReversedCount': 0}},
  '/customers/1/orders': {'items': [{'id': 'o1', 'orderNumber': 'ORD-1', 'orderDate': '2026-11-09', 'productCount': 2, 'products': 'Soap, Oil', 'grandTotal': '900.00', 'status': 'CONFIRMED', 'confirmationStatus': 'CONFIRMED', 'fulfilmentStatus': 'PARTIAL'}], 'total': 1},
  '/customers/1/activity': {'items': [{'id': 'a1', 'area': 'Customer', 'action': 'customers.update', 'changedFields': ['phone'], 'at': '2026-02-01T00:00:00Z', 'actor': 'Admin'}], 'total': 1},
};
AuthUser withEdit(AuthUser u, {bool admin = false}) => AuthUser(id: u.id, fullName: u.fullName, role: u.role, phone: u.phone, permissions: [...u.permissions, 'user:update:customer', if (admin) 'user:update']);
Future<void> openList(WidgetTester t, AuthUser u, Server s, [double w = 1280]) async { size(t, w, 2600); await t.pumpWidget(host(const CustomersScreen(), u, s)); await t.pumpAndSettle(); }
Future<void> openProfile(WidgetTester t, AuthUser u, Server s, [double w = 1280]) async { size(t, w, 4000); await t.pumpWidget(host(const CustomerDetailScreen(id: '1'), u, s)); await t.pumpAndSettle(); }

void main() {
  testWidgets('list: summary cards, rows with route, dues and credit, and default Active filter', (t) async {
    final s = CustServer();
    await openList(t, adminUser, s);
    for (final x in ['Total active customers', 'Total outstanding balance', 'Total customer credit', 'Customers with outstanding dues', 'Alpha Stores', 'Beta Mart', 'North', '₹1,200.00', '₹300.00']) { expect(find.textContaining(x), findsWidgets, reason: x); }
    expect(s.calls.firstWhere((c) => c.path == '/customers').queryParameters['status'], 'ACTIVE');
    expect(t.takeException(), isNull);
  });

  testWidgets('list: search is sent to the API and an empty result explains itself', (t) async {
    final s = CustServer();
    await openList(t, adminUser, s);
    await t.enterText(find.byType(TextField).first, 'zzz-none');
    await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    expect(s.calls.where((c) => c.path == '/customers').last.queryParameters['search'], 'zzz-none');
    expect(find.text('No customers match these filters'), findsOneWidget);
    await t.tap(find.text('Clear filters').first); await t.pumpAndSettle();
    expect(find.text('Alpha Stores'), findsOneWidget);
  });

  testWidgets('list: balance filter sends balance=outstanding (staff only)', (t) async {
    final s = CustServer();
    await openList(t, officeUser, s);
    await t.tap(find.text('Outstanding dues')); await t.pumpAndSettle();
    expect(s.calls.where((c) => c.path == '/customers').last.queryParameters['balance'], 'outstanding');
    expect(find.text('Beta Mart'), findsNothing);
  });

  testWidgets('salesman list shows no money: no outstanding/credit cards, columns or balance filter', (t) async {
    await openList(t, salesUser, CustServer());
    expect(find.text('Total active customers'), findsOneWidget);
    for (final x in ['Total outstanding balance', 'Total customer credit', 'Outstanding dues', '₹1,200.00', '₹300.00']) { expect(find.textContaining(x), findsNothing, reason: x); }
    expect(find.text('Alpha Stores'), findsOneWidget);
  });

  testWidgets('profile (admin): identity, financial overview and all four history tabs', (t) async {
    await openProfile(t, withEdit(adminUser, admin: true), CustServer(extra: profileRoutes));
    for (final x in ['Customer identity', 'Financial overview', 'Total invoiced', '₹5,000.00', 'Total amount paid', 'Credit limit (configured)', 'Not set', 'Outstanding invoices', 'Edit profile', 'Deactivate', 'SRS/001']) { expect(find.textContaining(x), findsWidgets, reason: x); }
    await t.tap(find.text('Payment history')); await t.pumpAndSettle();
    expect(find.textContaining('Payments is paused'), findsOneWidget); expect(find.text('Verified'), findsWidgets);
    await t.tap(find.text('Order history')); await t.pumpAndSettle(); expect(find.text('ORD-1'), findsOneWidget);
    await t.tap(find.text('Activity')); await t.pumpAndSettle(); expect(find.textContaining('Changed phone'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('profile: the invoice history can be limited to fully paid or unpaid invoices (staff only)', (t) async {
    final s = CustServer(extra: profileRoutes);
    await openProfile(t, withEdit(adminUser, admin: true), s);
    await t.tap(find.text('Invoice history')); await t.pumpAndSettle();
    await t.tap(find.text('All invoices')); await t.pumpAndSettle();
    await t.tap(find.text('Fully paid').last); await t.pumpAndSettle();
    expect(s.calls.where((c) => c.path == '/customers/1/invoices').last.queryParameters['paid'], 'true');
    await t.tap(find.byKey(const ValueKey('paypaid'))); await t.pumpAndSettle();
    await t.tap(find.text('Unpaid / part paid').last); await t.pumpAndSettle();
    // 'unpaid' asks for the same request the Outstanding section already made (served from cache), so what is checked is the choice shown and that 'paid' is not sent again
    expect(find.text('Unpaid / part paid'), findsOneWidget);
    expect(s.calls.where((c) => c.path == '/customers/1/invoices').where((c) => c.queryParameters['paid'] == 'true').length, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets('profile (office): money is shown but the Activity tab is admin-only', (t) async {
    await openProfile(t, withEdit(officeUser), CustServer(extra: profileRoutes));
    expect(find.text('Payment history'), findsOneWidget); expect(find.text('Activity'), findsNothing); expect(find.text('Financial overview'), findsOneWidget);
  });

  testWidgets('profile (office): can edit the profile but is not offered Activate / Deactivate, which only an administrator may change', (t) async {
    await openProfile(t, withEdit(officeUser), CustServer(extra: profileRoutes));
    expect(find.text('Edit profile'), findsOneWidget);
    expect(find.text('Deactivate'), findsNothing); expect(find.text('Activate'), findsNothing);
  });

  testWidgets('profile (salesman): no financial overview, outstanding list, payments or activity, and no edit buttons; never requests money endpoints', (t) async {
    final s = CustServer(extra: profileRoutes);
    await openProfile(t, salesUser, s);
    for (final x in ['Financial overview', 'Outstanding invoices', 'Payment history', 'Activity', 'Edit profile', 'Deactivate']) { expect(find.text(x), findsNothing, reason: x); }
    expect(find.text('Invoice history'), findsOneWidget);
    expect(s.calls.where((c) => c.path.endsWith('financial-summary') || c.path.endsWith('payments') || c.path.endsWith('activity')), isEmpty);
  });

  testWidgets('a 404 from an old API says the server is an older version; a NOT_FOUND says the customer is not visible', (t) async {
    await openProfile(t, adminUser, Server({}));   // the profile request fails: an error with a retry, never an endless spinner
    expect(find.text('Try again'), findsOneWidget);
    expect(customerErrorText(DioException(requestOptions: RequestOptions(path: '/customers/1'), response: Response(requestOptions: RequestOptions(path: '/customers/1'), statusCode: 404, data: {'code': 'HTTP_ERROR', 'message': 'Not Found'}), type: DioExceptionType.badResponse)), allOf(contains('older version'), isNot(contains('Restart'))));
    expect(customerErrorText(DioException(requestOptions: RequestOptions(path: '/customers/1'), response: Response(requestOptions: RequestOptions(path: '/customers/1'), statusCode: 404, data: {'code': 'NOT_FOUND', 'message': 'Customer not found'}), type: DioExceptionType.badResponse)), contains('not on a route you can see'));
  });

  testWidgets('the list offers Add customer only to an account that may create customers', (t) async {
    final creator = AuthUser(id: adminUser.id, fullName: adminUser.fullName, role: adminUser.role, phone: adminUser.phone, permissions: [...adminUser.permissions, 'user:create:customer']);
    await openList(t, creator, CustServer());
    expect(find.text('Add customer'), findsOneWidget);
    await openList(t, salesUser, CustServer());
    expect(salesUser.can('user:create:customer'), isFalse);
    expect(find.text('Add customer'), findsNothing);
  });

  for (final w in [320, 360, 390, 430, 768, 820, 1024, 1280, 1440, 1920]) {
    testWidgets('list and profile lay out at $w px without overflow', (t) async {
      await openList(t, adminUser, CustServer(), w.toDouble()); expect(t.takeException(), isNull);
      await openProfile(t, withEdit(adminUser, admin: true), CustServer(extra: profileRoutes), w.toDouble()); expect(t.takeException(), isNull);
    });
  }

  testWidgets('landscape phone (844 x 390): list and profile lay out without overflow', (t) async {
    for (final page in [const CustomersScreen(), const CustomerDetailScreen(id: '1')]) {
      t.view.physicalSize = const Size(844, 390); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(host(page, withEdit(adminUser, admin: true), CustServer(extra: profileRoutes))); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('list: each row says where the customer stands on payment (dues / credit), for staff only', (t) async {
    final s = CustServer();
    await openList(t, adminUser, s);
    expect(find.text('Payment'), findsOneWidget);                     // column header
    expect(find.text('Dues pending'), findsOneWidget);                // Alpha: outstanding 1200
    expect(find.text('In credit'), findsOneWidget);                   // Beta: credit 300
    expect(find.text('Owner 1'), findsWidgets); expect(find.text('Alpha Stores'), findsOneWidget); expect(find.text('CUS-1'), findsOneWidget);   // real names and codes, not only ids
    await openList(t, salesUser, CustServer());
    expect(find.text('Dues pending'), findsNothing); expect(find.text('In credit'), findsNothing); expect(find.text('Payment'), findsNothing);
  });

  testWidgets('list: a customer with no wallet shows a dash for credit, never an invented zero', (t) async {
    final s = CustServer();
    final no = cust('9', 'No Wallet Store', outstanding: '0.00'); no['creditBalance'] = null; no['outstanding'] = null;
    people.add(no);
    addTearDown(() => people.remove(no));
    await openList(t, adminUser, s);
    expect(find.text('No Wallet Store'), findsOneWidget);
    expect(find.text('—'), findsWidgets);
    expect(find.text('Settled'), findsNothing);                       // unknown is not "settled"
  });

  testWidgets('StatTile animate: counts up and settles on the exact figure; off by default shows it at once', (t) async {
    Widget tile(bool animate, {bool reduced = false}) => MaterialApp(home: MediaQuery(data: MediaQueryData(size: const Size(1280, 800), disableAnimations: reduced),
      child: Scaffold(body: StatTile('Outstanding', '₹639.00', Icons.currency_rupee, animate: animate))));
    await t.pumpWidget(tile(true));
    await t.pump(const Duration(milliseconds: 120));
    expect(find.text('₹639.00'), findsNothing);                       // still counting
    await t.pumpAndSettle();
    expect(find.text('₹639.00'), findsOneWidget);
    await t.pumpWidget(tile(false)); expect(find.text('₹639.00'), findsOneWidget);
    await t.pumpWidget(tile(true, reduced: true)); expect(find.text('₹639.00'), findsOneWidget);   // reduced motion: no counting at all
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: StatTile('Active', '88', Icons.storefront_outlined, animate: true)))); await t.pumpAndSettle();
    expect(find.text('88'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: StatTile('Active', '—', Icons.storefront_outlined, animate: true)))); await t.pumpAndSettle();
    expect(find.text('—'), findsOneWidget);                           // non-figures are shown as they are
  });

  // ---- the Route filter ---------------------------------------------------------------------------------------------------------------------------------------
  Future<void> openRoute(WidgetTester t) async { await t.tap(find.byType(DropdownButtonFormField<String>).first); await t.pumpAndSettle(); }
  Future<void> pick(WidgetTester t, String label) async { await openRoute(t); await t.tap(find.text(label).last); await t.pumpAndSettle(); }
  String? routeParam(CustServer s) => s.calls.where((c) => c.path == '/customers').last.queryParameters['routeId'] as String?;

  testWidgets('route filter: offers All routes, No route assigned and the real ACTIVE route names, never an inactive route', (t) async {
    final s = RouteServer(routeRows: const [{'id': 'r1', 'name': 'North', 'active': true}, {'id': 'r2', 'name': 'South', 'active': true}, {'id': 'r3', 'name': 'Closed Route', 'active': false}]);
    await openList(t, adminUser, s);
    await openRoute(t);
    for (final x in ['All routes', 'No route assigned', 'North', 'South']) { expect(find.text(x), findsWidgets, reason: x); }
    expect(find.text('Closed Route'), findsNothing);
    expect(find.textContaining("Couldn't load routes"), findsNothing);
  });

  testWidgets('route filter: choosing a route shows only its customers; All routes restores the full list; No route assigned asks for none', (t) async {
    final s = RouteServer();
    await openList(t, adminUser, s);
    expect(find.text('Alpha Stores'), findsOneWidget); expect(find.text('Beta Mart'), findsOneWidget);
    await pick(t, 'South');
    expect(routeParam(s), 'r2');
    expect(find.text('Beta Mart'), findsOneWidget); expect(find.text('Alpha Stores'), findsNothing);
    await pick(t, 'North');
    expect(routeParam(s), 'r1'); expect(find.text('Alpha Stores'), findsOneWidget); expect(find.text('Beta Mart'), findsNothing);
    await pick(t, 'No route assigned');
    expect(routeParam(s), 'none'); expect(find.text('Gamma Traders'), findsNothing);       // Gamma is INACTIVE: the default Active status still applies together with the route
    await pick(t, 'All routes');
    expect(routeParam(s), isNull); expect(find.text('Alpha Stores'), findsOneWidget); expect(find.text('Beta Mart'), findsOneWidget);
  });

  testWidgets('route filter: the route combines with search, status and balance in one request', (t) async {
    final s = RouteServer();
    await openList(t, adminUser, s);
    await pick(t, 'North');
    await t.enterText(find.byType(TextField).first, 'alpha'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    await t.tap(find.text('Outstanding dues')); await t.pumpAndSettle();
    final q = s.calls.where((c) => c.path == '/customers').last.queryParameters;
    expect(q['routeId'], 'r1'); expect(q['search'], 'alpha'); expect(q['status'], 'ACTIVE'); expect(q['balance'], 'outstanding');
    expect(find.text('Alpha Stores'), findsOneWidget);
  });

  testWidgets('route filter: a failed routes request says so and can be retried; the note is never a filter', (t) async {
    final s = RouteServer(failFirst: true);
    await openList(t, adminUser, s);
    await openRoute(t);
    expect(find.text("Couldn't load routes — tap to retry"), findsOneWidget);
    await t.tap(find.text("Couldn't load routes — tap to retry")); await t.pumpAndSettle();
    expect(s.routeCalls, 2); expect(routeParam(s), isNull);
    await openRoute(t);
    expect(find.text('North'), findsWidgets); expect(find.text('South'), findsWidgets); expect(find.textContaining("Couldn't load routes"), findsNothing);
  });

  testWidgets('route filter: no routes at all reads "No routes available"; a salesman is not offered "No route assigned"', (t) async {
    await openList(t, adminUser, RouteServer(routeRows: const []));
    await openRoute(t);
    expect(find.text('No routes available'), findsOneWidget);
    await openList(t, salesUser, RouteServer());
    await openRoute(t);
    expect(find.text('North'), findsWidgets); expect(find.text('No route assigned'), findsNothing);
  });
}
