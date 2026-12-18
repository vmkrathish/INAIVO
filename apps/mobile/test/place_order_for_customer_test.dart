import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/common/common.dart';
import 'package:inaivo/features/invoices/pdf_actions.dart';
import 'package:inaivo/features/orders/create_bill_screen.dart';
import 'package:inaivo/features/orders/order_workspace.dart';
import 'package:inaivo/features/orders/cart_store.dart';
import 'package:inaivo/features/customers/customers_screen.dart';
import 'package:inaivo/features/orders/orders_screens.dart';
import 'package:inaivo/features/shell/app_shell.dart';

import 'role_parity_test.dart' show Server, customerUser, FakePdf, size;

const officeUserPerms = ['order:manage', 'order:read', 'catalogue:read', 'invoice:read', 'agency:read'];
const officeWithCreate = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: [...officeUserPerms, 'order:create']);
const officeNoCreate = AuthUser(id: '5', fullName: 'Office', role: 'OFFICE_STAFF', phone: '5', permissions: officeUserPerms);   // order:manage without order:create
const salesWithCreate = AuthUser(id: '3', fullName: 'Salesman', role: 'SALESMAN', phone: '3', permissions: ['order:read', 'order:create', 'catalogue:read', 'route:read', 'agency:read']);

Map<String, dynamic> product() => {
  'productId': 'p1', 'productCode': 'BIS-1L', 'name': 'Bisleri 1L', 'brand': 'Bisleri', 'priced': true, 'availability': 'AVAILABLE', 'casePieces': 12, 'caseLabel': 'Case', 'orderablePieces': 600,
  'units': [
    {'id': 'u-case', 'unitCode': 'CASE', 'displayName': 'Case', 'pieceQuantity': 12, 'unitPrice': '240.00'},
    {'id': 'u-piece', 'unitCode': 'PIECE', 'displayName': 'Piece', 'pieceQuantity': 1, 'unitPrice': '20.00'},
  ],
};
const customers = [
  {'id': 'c1', 'customerCode': 'CUS-0001', 'shopName': 'Corner Store', 'ownerName': 'Ravi', 'city': 'Salem', 'phone': '9000000001'},
  {'id': 'c2', 'customerCode': 'CUS-0002', 'shopName': 'Hill Shop', 'ownerName': 'Mani', 'city': 'Kallakurichi', 'phone': '9000000002'},
];

/// Answers the customer search like the server: filters by the `search` query on shop, owner and phone. `delay` and `fail` let a test hold or break the answer.
class SearchServer extends Server {
  Duration delay = Duration.zero; bool fail = false; List<Map<String, dynamic>>? customersOverride;   // what the picker offers instead of `customers`
  SearchServer({bool flow = true}) : super({
    '/orders/flow': {'enabled': flow}, '/orders/catalogue': [product()], '/orders': {'items': [], 'total': 0},
    'POST /orders': {'id': 'o9', 'orderNumber': 'ORD-9', 'status': 'SUBMITTED', 'orderType': 'CUSTOMER_ORDER', 'shopName': 'Hill Shop', 'lineCount': 1, 'pieces': 24, 'items': []}, '/orders/o9': {'id': 'o9', 'orderNumber': 'ORD-9', 'status': 'SUBMITTED', 'orderType': 'CUSTOMER_ORDER', 'items': []},
    'POST /orders/quote': {'lines': [], 'productCount': 1, 'totalPieces': 24, 'subtotal': '480.00', 'unpricedLines': 0, 'discount': {'state': 'NONE', 'type': null, 'value': null, 'amount': null}, 'finalAmount': '480'},
  });
  Iterable<RequestOptions> get searches => calls.where((c) => c.path == '/orders/customer-picker');
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.path == '/orders/customer-picker') {
      calls.add(o);
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (fail) return ResponseBody.fromString('{"detail":"boom"}', 500, headers: {Headers.contentTypeHeader: ['application/json']});
      final q = '${o.queryParameters['search'] ?? ''}'.toLowerCase();
      final hit = (customersOverride ?? customers).where((c) => '${c['customerCode']} ${c['shopName']} ${c['ownerName']} ${c['phone']}'.toLowerCase().contains(q)).toList();
      return ResponseBody.fromString(jsonEncode(hit), 200, headers: {Headers.contentTypeHeader: ['application/json']});
    }
    return super.fetch(o, body, cancel);
  }
}

/// A real router with the same paths as the app: /orders, /orders/new and /orders/:id.
Widget routedHost(AuthUser user, Server server, {String start = '/orders', CartStore? cart, Map<String, Widget>? extra}) {
  final router = GoRouter(initialLocation: start, routes: [ShellRoute(builder: (c, s, child) => AppShell(location: s.uri.path, child: child), routes: [
    GoRoute(path: '/orders', builder: (_, __) => const OrdersScreen()),
    GoRoute(path: '/create-bill', builder: (_, s) => Gate(anyOf: const ['order:place', 'order:create'], child: CreateBillScreen(customerId: s.uri.queryParameters['customer'], customerQuery: s.uri.queryParameters['q']))),
    GoRoute(path: '/customers/:id', builder: (_, s) => CustomerDetailScreen(id: s.pathParameters['id']!)),
    GoRoute(path: '/orders/new', redirect: (_, __) => '/create-bill', builder: (_, __) => const SizedBox.shrink()),
    GoRoute(path: '/orders/:id', builder: (_, s) => OrderDetailScreen(id: s.pathParameters['id']!)),
    GoRoute(path: '/shop', builder: (_, __) => const Gate(anyOf: ['order:place'], child: ShopScreen())),
  ])]);
  return ProviderScope(overrides: [
    if (cart != null) cartStoreProvider.overrideWithValue(cart),
    authUserProvider.overrideWithValue(user),
    dioProvider.overrideWithValue(Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = server),
    agencyProvider.overrideWith((ref) async => {'displayName': 'SRS Agency'}),
    approvalsProvider.overrideWith((ref) async => {'total': 0}),
    requestCountsProvider.overrideWith((ref) async => <String, dynamic>{}),
    pdfActionsProvider.overrideWithValue(FakePdf()),
  ], child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)));
}

/// Submit Order is always on the page once the workspace is open, and it is off until at least one product is selected.
bool submitIsOff(WidgetTester t) => t.widget<ButtonStyleButton>(find.ancestor(of: find.text('Submit Order'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton))).onPressed == null;
/// Selects the catalogue product p1 (no quantity asked), then types its cases in the cart list.
Future<void> addCases(WidgetTester t, String cases) async {
  await t.tap(find.byKey(const Key('select-p1'))); await t.pumpAndSettle();
  await t.enterText(find.descendant(of: find.byKey(const Key('cart-table')), matching: find.byType(TextField)).first, cases); await t.pump();
}
Finder casesField() => find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').startsWith('Cases'));
Finder searchField() => find.byKey(const Key('customer-search'));
Future<void> typeSearch(WidgetTester t, String v) async { await t.enterText(searchField(), v); await t.pump(); }
/// Lets the 300 ms pause elapse and the (fake) answer arrive.
Future<void> settle(WidgetTester t) async { await t.pump(const Duration(milliseconds: 350)); await t.pumpAndSettle(); }

void main() {
  group('the real /create-bill route', () {
    testWidgets('"Create Bill" on the orders list opens the common Create Bill screen at /create-bill', (t) async {
      size(t, 900, 2600);
      await t.pumpWidget(routedHost(officeWithCreate, SearchServer()));
      await t.pumpAndSettle();
      await t.tap(find.text('Create Bill').last);
      await t.pumpAndSettle();
      expect(find.text('Create Bill'), findsWidgets);
      expect(searchField(), findsOneWidget);
    });
    testWidgets('a customer who opens /orders/new is sent to /create-bill and orders for their own account: no customer search at all', (t) async {
      size(t, 900, 2600);
      final server = SearchServer();
      await t.pumpWidget(routedHost(customerUser, server, start: '/orders/new'));
      await t.pumpAndSettle();
      expect(searchField(), findsNothing);
      expect(submitIsOff(t), isTrue);   // nothing selected yet
      expect(find.text('Shop'), findsWidgets);   // a customer lands in their own Shop, never Create Bill
      expect(server.searches, isEmpty);
    });
    testWidgets('the flag OFF hides the button, and /create-bill says it is not switched on for staff', (t) async {
      size(t, 900, 2600);
      await t.pumpWidget(routedHost(officeWithCreate, SearchServer(flow: false)));
      await t.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Create Bill'), findsNothing);
      await t.pumpWidget(routedHost(officeWithCreate, SearchServer(flow: false), start: '/create-bill'));
      await t.pumpAndSettle();
      expect(find.text('Not switched on yet'), findsOneWidget);
      expect(searchField(), findsNothing);
    });
    testWidgets('submitting shows the order number as SUBMITTED, posts once to /orders, and View order opens /orders/o9', (t) async {
      size(t, 900, 2800);
      final server = SearchServer();
      await t.pumpWidget(routedHost(officeWithCreate, server, start: '/create-bill'));
      await t.pumpAndSettle();
      await addCases(t, '2');
      await typeSearch(t, 'hill'); await settle(t);
      await t.tap(find.text('Hill Shop')); await t.pumpAndSettle();
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      final post = server.posts('/orders').single;
      expect(post.data['customerId'], 'c2');
      expect(post.data['items'], [{'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 2}]);
      expect(post.headers['Idempotency-Key'], isNotNull);
      expect(server.calls.any((c) => c.path.contains('for-customer') || c.path.startsWith('/sales')), isFalse);
      expect(find.byKey(const Key('order-success')), findsOneWidget);
      expect(find.text('ORD-9'), findsOneWidget);
      expect(find.text('Status: SUBMITTED'), findsOneWidget);
      await t.tap(find.text('View order')); await t.pumpAndSettle();
      expect(find.text('ORD-9'), findsWidgets);          // the order detail page for /orders/o9
    });
  });

  group('customer type-ahead search', () {
    Future<SearchServer> open(WidgetTester t, {AuthUser user = officeWithCreate}) async {
      size(t, 900, 2600);
      final s = SearchServer();
      await t.pumpWidget(routedHost(user, s, start: '/create-bill'));
      await t.pumpAndSettle();
      return s;
    }
    for (final user in [officeWithCreate, salesWithCreate]) {
      testWidgets('${user.role}: nothing is loaded up front, and the customer must be chosen before an order can be placed', (t) async {
        final s = await open(t, user: user);
        expect(s.searches, isEmpty);
        expect(find.textContaining('at least 2 characters'), findsOneWidget);
        await addCases(t, '1');
        await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
        expect(find.text('Choose the customer this order is for.'), findsOneWidget);
        expect(s.posts('/orders'), isEmpty);
      });
    }
    testWidgets('one character asks for nothing; a pause after 2+ characters asks once, with the text and a limit', (t) async {
      final s = await open(t);
      await typeSearch(t, 'h'); await t.pump(const Duration(milliseconds: 600));
      expect(s.searches, isEmpty);
      await typeSearch(t, 'hi'); await typeSearch(t, 'hil'); await typeSearch(t, 'hill');
      expect(find.text('Searching…'), findsOneWidget);                 // loading shows while the pause runs
      await t.pump(const Duration(milliseconds: 200));
      expect(s.searches, isEmpty);                                     // still inside the pause: nothing sent
      await settle(t);
      expect(s.searches, hasLength(1));
      expect(s.searches.single.queryParameters, {'search': 'hill', 'limit': '25'});
      expect(find.text('Hill Shop'), findsOneWidget);
      expect(find.text('Corner Store'), findsNothing);
    });
    testWidgets('finds by customer ID, owner and phone; shows an empty state for no match', (t) async {
      await open(t);
      await typeSearch(t, 'cus-0002'); await settle(t);
      expect(find.text('Hill Shop'), findsOneWidget);
      expect(find.text('Corner Store'), findsNothing);
      await typeSearch(t, 'ravi'); await settle(t);
      expect(find.text('Corner Store'), findsOneWidget);
      await typeSearch(t, '9000000002'); await settle(t);
      expect(find.text('Hill Shop'), findsOneWidget);
      await typeSearch(t, 'zzzz'); await settle(t);
      expect(find.textContaining('No customer matches'), findsOneWidget);
    });
    testWidgets('a slow answer for older text never replaces the answer for newer text', (t) async {
      final s = await open(t);
      s.delay = const Duration(milliseconds: 800);
      await typeSearch(t, 'corner'); await t.pump(const Duration(milliseconds: 350));      // first request is now in flight
      s.delay = Duration.zero;
      await typeSearch(t, 'hill'); await t.pump(const Duration(milliseconds: 350));
      await t.pump(const Duration(seconds: 2)); await t.pumpAndSettle();
      expect(find.text('Hill Shop'), findsOneWidget);
      expect(find.text('Corner Store'), findsNothing);
    });
    testWidgets('an error shows the message and a Retry that searches again', (t) async {
      final s = await open(t);
      s.fail = true;
      await typeSearch(t, 'hill'); await settle(t);
      expect(find.text('Retry'), findsOneWidget);
      s.fail = false;
      await t.tap(find.text('Retry')); await t.pumpAndSettle();
      expect(find.text('Hill Shop'), findsOneWidget);
    });
    testWidgets('Change clears the chosen customer so another can be picked, and the new one is what the order is placed for', (t) async {
      final s = await open(t);
      await addCases(t, '1');
      await typeSearch(t, 'corner'); await settle(t);
      await t.tap(find.text('Corner Store')); await t.pumpAndSettle();
      expect(find.byKey(const Key('picked-customer')), findsOneWidget);
      await t.tap(find.text('Change')); await t.pumpAndSettle();
      await typeSearch(t, 'hill'); await settle(t);
      await t.tap(find.text('Hill Shop')); await t.pumpAndSettle();
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      expect(s.posts('/orders').single.data['customerId'], 'c2');
    });
    testWidgets('the customer search never touches the salesman sale endpoint', (t) async {
      final s = await open(t, user: salesWithCreate);
      await typeSearch(t, 'hill'); await settle(t);
      expect(s.calls.any((c) => c.path.startsWith('/sales')), isFalse);
    });
  });

  group('who sees the button', () {
    Future<void> openList(WidgetTester t, AuthUser u, {required bool flow}) async {
      size(t, 900, 1800);
      await t.pumpWidget(routedHost(u, SearchServer(flow: flow)));
      await t.pumpAndSettle();
    }
    testWidgets('office and salesman see "Create Bill" on the orders list with the flow ON, and nobody with it OFF', (t) async {
      for (final u in [officeWithCreate, salesWithCreate]) {
        await openList(t, u, flow: true);
        expect(find.widgetWithText(FilledButton, 'Create Bill'), findsOneWidget, reason: u.role);
        await openList(t, u, flow: false);
        expect(find.widgetWithText(FilledButton, 'Create Bill'), findsNothing, reason: u.role);
      }
    });
    testWidgets('a customer sees only "New order", and office staff without order:create see neither', (t) async {
      await openList(t, customerUser, flow: true);
      expect(find.text('New order'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Create Bill'), findsNothing);
      await openList(t, officeNoCreate, flow: true);
      expect(find.widgetWithText(FilledButton, 'Create Bill'), findsNothing);
    });
  });
}
