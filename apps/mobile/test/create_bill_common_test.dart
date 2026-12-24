import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/orders/sale_screen.dart';

import 'place_order_for_customer_test.dart' show SearchServer, officeWithCreate, submitIsOff, routedHost, salesWithCreate, settle, typeSearch;
import 'role_parity_test.dart' show adminUser, customerUser, size;

/// The common Create Bill on Flutter: every role submits an ORDER through POST /orders, the summary is the server's quote (view-only), nobody types a discount, and the result is an
/// order in SUBMITTED state. Same rules and same wording as the web screen (apps/web/src/features/orders/CreateBillPage.tsx).

Map<String, dynamic> quote({String subtotal = '480.00', Map<String, dynamic>? discount, String? finalAmount = '480', bool money = true}) => {
  'lines': [], 'productCount': 1, 'totalPieces': 24, if (money) 'subtotal': subtotal, 'unpricedLines': 0,
  'discount': discount ?? {'state': 'NONE', 'type': null, 'value': null, 'amount': null}, if (money && finalAmount != null) 'finalAmount': finalAmount,
};

/// A SearchServer whose quote can be changed and whose POST /orders can be scripted (status, body) to fail the first tries.
class BillServer extends SearchServer {
  Map<String, dynamic> quoteBody = quote(); final List<(int, Map<String, dynamic>)> script = [];
  BillServer({super.flow});
  Iterable<RequestOptions> get orderPosts => posts('/orders');
  Iterable<RequestOptions> get quotes => calls.where((c) => c.method == 'POST' && c.path == '/orders/quote');
  ResponseBody _json(Object d, int c) => ResponseBody.fromString(jsonEncode(d), c, headers: {Headers.contentTypeHeader: ['application/json']});
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method == 'POST' && o.path == '/orders/quote') { calls.add(o); return _json(quoteBody, 200); }
    if (o.method == 'POST' && o.path == '/orders' && script.isNotEmpty) { calls.add(o); final (st, b) = script.removeAt(0); return _json(b, st); }
    return super.fetch(o, body, cancel);
  }
}

Finder piecesField() => find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').startsWith('Pieces'));
Finder discountInput() => find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').toLowerCase().contains('discount'));
/// Selects the catalogue product (no quantity asked), then types its quantities in the cart list.
Future<void> add(WidgetTester t, {String cases = '', String loose = ''}) async {
  await t.tap(find.byKey(const Key('select-p1'))); await t.pumpAndSettle();
  final boxes = find.descendant(of: find.byKey(const Key('cart-table')), matching: find.byType(TextField));
  if (cases.isNotEmpty) { await t.enterText(boxes.first, cases); await t.pump(); }
  if (loose.isNotEmpty) { await t.enterText(boxes.last, loose); await t.pump(); }
  await t.pumpAndSettle();
}
Future<void> chooseCustomer(WidgetTester t, String text, String shop) async { await typeSearch(t, text); await settle(t); await t.tap(find.text(shop)); await t.pumpAndSettle(); }
Future<BillServer> open(WidgetTester t, AuthUser user, {BillServer? server, String start = '/create-bill'}) async {
  size(t, 900, 3000);
  final s = server ?? BillServer();
  await t.pumpWidget(routedHost(user, s, start: start));
  await t.pumpAndSettle();
  return s;
}

void main() {
  group('Customer: orders for their own account', () {
    testWidgets('no customer search, no customerId sent; the quote is shown and the order is submitted as SUBMITTED', (t) async {
      final s = await open(t, customerUser);
      expect(find.byKey(const Key('customer-search')), findsNothing);
      await add(t, cases: '2');
      expect(find.byKey(const Key('order-summary')), findsOneWidget);
      expect(find.byKey(const Key('quote-subtotal')), findsOneWidget);
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      final post = s.orderPosts.single;
      expect(post.data.containsKey('customerId'), isFalse);
      expect(post.data['items'], [{'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 2}]);
      expect(post.headers['Idempotency-Key'], isNotNull);
      expect(find.byKey(const Key('order-success')), findsOneWidget);
      expect(find.text('ORD-9'), findsOneWidget);
      expect(find.text('Status: SUBMITTED'), findsOneWidget);
      expect(s.calls.any((c) => c.path.startsWith('/sales') || c.path.contains('invoice') || c.path.contains('reserv')), isFalse);
    });
    testWidgets('Create another returns to an empty builder', (t) async {
      final s = await open(t, customerUser);
      await add(t, cases: '1');
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      await t.tap(find.text('Order more')); await t.pumpAndSettle();     // a customer's Shop says "Order more"; staff's Create Bill says "Create another"
      expect(find.byKey(const Key('order-success')), findsNothing);
      expect(find.byKey(const Key('order-summary')), findsNothing);     // the cart is empty again, so there is nothing to submit
      expect(submitIsOff(t), isTrue);
      expect(s.orderPosts, hasLength(1));
    });
  });

  group('Admin, Office and Salesman: choose a customer, then submit', () {
    for (final user in [adminUser.copyWithPerms(['order:create']), officeWithCreate, salesWithCreate]) {
      testWidgets('${user.role}: customer chosen by search, order posted to /orders with that customerId, never to /sales', (t) async {
        final s = await open(t, user);
        await add(t, cases: '2');
        expect(find.text('Choose the customer to see the amounts.'), findsOneWidget);     // no quote until a customer is chosen
        await chooseCustomer(t, 'hill', 'Hill Shop');
        expect(s.quotes.last.data['customerId'], 'c2');
        await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
        final post = s.orderPosts.single;
        expect(post.data['customerId'], 'c2');
        expect(post.data['items'], [{'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 2}]);
        expect(JSON(post.data), isNot(matches(RegExp('price|total|discount|amount', caseSensitive: false))));
        expect(find.text('Status: SUBMITTED'), findsOneWidget);
        expect(s.calls.any((c) => c.path.startsWith('/sales') || c.path.contains('for-customer')), isFalse);
      });
    }
  });

  group('quantity conversion', () {
    testWidgets('1 case + 15 loose pieces (12 per case) become 2 cases + 3 pieces: two lines, the product\'s own units', (t) async {
      final s = await open(t, customerUser);
      await add(t, cases: '1', loose: '15');
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      final items = (s.orderPosts.single.data['items'] as List).cast<Map>();
      expect(items.map((i) => '${i['packagingOptionId']}:${i['quantity']}').toSet(), {'u-case:2', 'u-piece:3'});
    });
    testWidgets('cases and loose pieces of the same product are sent as separate lines in the product\'s own units', (t) async {
      final s = await open(t, customerUser);
      await add(t, cases: '1', loose: '5');
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      final items = (s.orderPosts.single.data['items'] as List).cast<Map>();
      expect(items.map((i) => '${i['packagingOptionId']}:${i['quantity']}').toSet(), {'u-case:1', 'u-piece:5'});
    });
  });

  group('prices and discount are the server\'s', () {
    testWidgets('the quote request carries only products and quantities; the summary shows the server\'s subtotal, default discount and final amount; no discount input exists', (t) async {
      final server = BillServer()..quoteBody = quote(subtotal: '480.00', discount: {'state': 'DEFAULT_APPLIES', 'type': 'PERCENT', 'value': '10.00', 'amount': '48.00'}, finalAmount: '432');
      await open(t, officeWithCreate, server: server);
      await add(t, cases: '2'); await chooseCustomer(t, 'hill', 'Hill Shop');
      expect(find.descendant(of: find.byKey(const Key('quote-subtotal')), matching: find.text('₹480.00')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('quote-discount')), matching: find.textContaining('10% default discount')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('quote-discount')), matching: find.textContaining('₹48.00')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('quote-final')), matching: find.text('₹432.00')), findsOneWidget);
      expect(discountInput(), findsNothing);
      final body = JSON(server.quotes.last.data);
      expect(body, isNot(matches(RegExp('price|total|discount|amount', caseSensitive: false))));
    });
    testWidgets('a salesman\'s summary shows the server\'s totals the same way (view-only) and he cannot enter a discount', (t) async {
      final server = BillServer()..quoteBody = quote(subtotal: '480.00', finalAmount: '480');
      await open(t, salesWithCreate, server: server);
      await add(t, cases: '2'); await chooseCustomer(t, 'hill', 'Hill Shop');
      expect(find.descendant(of: find.byKey(const Key('quote-final')), matching: find.text('₹480.00')), findsOneWidget);
      expect(discountInput(), findsNothing);
    });
    testWidgets('a quote without money (a role that may not see it) still shows products and quantity, and the order can be submitted', (t) async {
      final server = BillServer()..quoteBody = quote(money: false);
      await open(t, salesWithCreate, server: server);
      await add(t, cases: '2'); await chooseCustomer(t, 'hill', 'Hill Shop');
      expect(find.text('Total quantity'), findsOneWidget);
      expect(find.byKey(const Key('quote-subtotal')), findsNothing);
      expect(find.byKey(const Key('quote-final')), findsNothing);
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      expect(find.byKey(const Key('order-success')), findsOneWidget);
    });
  });

  group('idempotency and errors', () {
    testWidgets('a failed submit keeps the SAME Idempotency-Key for the retry', (t) async {
      final server = BillServer()..script.add((409, {'code': 'INSUFFICIENT_STOCK', 'message': 'Not enough stock'}));
      await open(t, customerUser, server: server);
      await add(t, cases: '1');
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      expect(find.text('Not enough stock'), findsWidgets);
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      final keys = server.orderPosts.map((p) => p.headers['Idempotency-Key']).toList();
      expect(keys, hasLength(2)); expect(keys[1], keys[0]);
      expect(find.byKey(const Key('order-success')), findsOneWidget);
    });
    testWidgets('409 IDEMPOTENCY_KEY_REUSED explains it and the next try uses a NEW key', (t) async {
      final server = BillServer()..script.add((409, {'code': 'IDEMPOTENCY_KEY_REUSED', 'message': 'Key reused'}));
      await open(t, customerUser, server: server);
      await add(t, cases: '1');
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      expect(find.textContaining('already sent with different items'), findsWidgets);
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      final keys = server.orderPosts.map((p) => p.headers['Idempotency-Key']).toList();
      expect(keys[1], isNot(keys[0]));
    });
    testWidgets('an empty cart offers nothing to submit, and nothing is posted or quoted', (t) async {
      final s = await open(t, customerUser);
      expect(submitIsOff(t), isTrue);
      expect(s.orderPosts, isEmpty); expect(s.quotes, isEmpty);
    });
  });

  group('flag OFF, direct sales and the Salesman\'s own history', () {
    testWidgets('staff are told it is not switched on and nothing is requested; the customer\'s own ordering is unchanged', (t) async {
      final s = await open(t, salesWithCreate, server: BillServer(flow: false));
      expect(find.text('Not switched on yet'), findsOneWidget);
      expect(s.calls.any((c) => c.path.startsWith('/orders/catalogue') || c.path == '/orders/customer-picker'), isFalse);
      await open(t, customerUser, server: BillServer(flow: false));
      expect(submitIsOff(t), isTrue);   // nothing selected yet
      expect(find.text('Bisleri 1L'), findsOneWidget);
    });
    testWidgets('the old direct-sale screen is closed to everyone who lacks sale:direct (no role holds it by default)', (t) async {
      size(t, 900, 1800);
      await t.pumpWidget(ProviderScope(overrides: [authUserProvider.overrideWithValue(salesWithCreate)], child: const MaterialApp(home: Scaffold(body: SaleScreen()))));
      await t.pumpAndSettle();
      expect(find.textContaining('Direct route sales are switched off'), findsOneWidget);
      expect(find.text('Record sale'), findsNothing);
    });
    for (final view in const [('phone', 390.0), ('desktop', 1280.0)]) {
      testWidgets('salesman order list on a ${view.$1}: the shop leads with its code and route, and opens the order', (t) async {
        final server = SearchServer();
        final row = {'id': 'o1', 'orderNumber': 'ORD-1', 'orderType': 'CUSTOMER_ORDER', 'status': 'SUBMITTED', 'shopName': 'Hill Shop With A Rather Long Trading Name', 'customerCode': 'CUS-0002', 'routeName': 'Hill Route',
          'orderDate': '2026-12-16T05:00:00Z', 'lineCount': 1, 'pieces': 24, 'fulfilledPieces': 0, 'invoiceNumber': null};
        server.routes['/orders'] = {'items': [row], 'total': 1};
        server.routes['/orders/o1'] = {...row, 'items': [], 'fulfilments': [], 'reservationEvents': []};
        size(t, view.$2, 900);
        await t.pumpWidget(routedHost(salesWithCreate, server));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final shop = find.text('Hill Shop With A Rather Long Trading Name');
        expect(shop, findsOneWidget);
        expect(find.textContaining('CUS-0002'), findsOneWidget);
        expect(find.textContaining('Hill Route'), findsOneWidget);
        expect(t.getTopLeft(shop).dy, lessThanOrEqualTo(t.getTopLeft(find.text('ORD-1')).dy));
        await t.tap(shop); await t.pumpAndSettle();
        expect(find.text('ORD-1'), findsWidgets);
        expect(find.text('Cancel order'), findsNothing);
      });
    }
    testWidgets('a salesman\'s Orders screen is "Route orders": read-only, no money, no cancel', (t) async {
      final server = SearchServer();
      server.routes['/orders'] = {'items': [{'id': 'o1', 'orderNumber': 'ORD-1', 'orderType': 'CUSTOMER_ORDER', 'status': 'SUBMITTED', 'shopName': 'Hill Shop', 'orderDate': '2026-12-16T05:00:00Z', 'lineCount': 1, 'pieces': 24, 'fulfilledPieces': 0, 'invoiceNumber': null}], 'total': 1};
      server.routes['/orders/o1'] = {'id': 'o1', 'orderNumber': 'ORD-1', 'orderType': 'CUSTOMER_ORDER', 'status': 'SUBMITTED', 'shopName': 'Hill Shop', 'orderDate': '2026-12-16T05:00:00Z', 'lineCount': 1, 'pieces': 24, 'fulfilledPieces': 0, 'invoiceNumber': null,
        'items': [{'id': 'i1', 'productName': 'Bisleri 1L', 'unitName': 'Case', 'unitPieces': 12, 'orderedQuantity': 2, 'quantityPieces': 24, 'fulfilledPieces': 0, 'unitPrice': '20.0000'}], 'fulfilments': [], 'reservationEvents': []};
      size(t, 900, 1800);
      await t.pumpWidget(routedHost(salesWithCreate, server));
      await t.pumpAndSettle();
      expect(find.text('Route orders'), findsWidgets);
      expect(find.text('ORD-1'), findsOneWidget);
      expect(find.text('Total'), findsNothing);
      expect(find.textContaining('₹'), findsNothing);
      await t.tap(find.text('ORD-1')); await t.pumpAndSettle();
      expect(find.text('Cancel order'), findsNothing);
      expect(find.text('Confirm and keep stock'), findsNothing);
      expect(find.text('Record delivery'), findsNothing);
      expect(find.textContaining('Total ₹'), findsNothing);
    });
  });
}

// ignore: non_constant_identifier_names
String JSON(Object? v) => jsonEncode(v);

extension on AuthUser {
  AuthUser copyWithPerms(List<String> extra) => AuthUser(id: id, fullName: fullName, role: role, phone: phone, permissions: [...permissions, ...extra]);
}
