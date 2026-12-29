import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/order_filters.dart';
import 'package:inaivo/features/orders/orders_screens.dart';

import 'role_parity_test.dart' show Server, customerUser, host, officeUser, salesUser, size;

// The Orders list filters: every one goes to the server's existing filter, role by role; dates are sent as the plain yyyy-MM-dd the person picked (the server reads them as Asia/Kolkata days).

Server api({bool flow = true, List items = const []}) => Server({'/orders/flow': {'enabled': flow}, '/orders': {'items': items, 'total': items.length}});
Iterable<Map<String, dynamic>> lists(Server s) => s.calls.where((c) => c.method == 'GET' && c.path == '/orders').map((c) => c.queryParameters.cast<String, dynamic>());
Future<void> openSheet(WidgetTester t) async { await t.tap(find.byKey(const Key('orders-filters'))); await t.pumpAndSettle(); }
Future<void> choose(WidgetTester t, String key, String label) async { await t.ensureVisible(find.byKey(Key(key))); await t.tap(find.byKey(Key(key))); await t.pumpAndSettle(); await t.tap(find.text(label).last); await t.pumpAndSettle(); }
Future<void> apply(WidgetTester t) async { await t.ensureVisible(find.text('Apply filters')); await t.tap(find.text('Apply filters')); await t.pumpAndSettle(); }

void main() {
  test('days are plain calendar days and today is worked out in India time', () {
    expect(isoDay(DateTime(2026, 1, 5)), '2026-01-05');
    final ist = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    expect(isoDay(istToday()), isoDay(DateTime(ist.year, ist.month, ist.day)));
  });

  testWidgets('office staff get every filter and each reaches the server parameter', (t) async {
    size(t, 800, 3000);
    final s = api();
    await t.pumpWidget(host(const OrdersScreen(), officeUser, s));
    await t.pumpAndSettle();
    await openSheet(t);
    await t.enterText(find.byKey(const Key('f-orderNumber')), 'ORD-7');
    await t.enterText(find.byKey(const Key('f-shop')), 'Hill');
    await choose(t, 'f-deliveryStatus', 'Delivered');
    await choose(t, 'f-invoiceStatus', 'Issued');
    await choose(t, 'f-orderType', 'Field sale');
    await choose(t, 'f-origin', 'Salesman');
    await choose(t, 'f-preparationStatus', 'Prepared');
    await choose(t, 'f-discountStatus', 'Waiting for administrator');
    await t.ensureVisible(find.byKey(const Key('f-dateFrom')));
    await t.tap(find.byKey(const Key('f-dateFrom'))); await t.pumpAndSettle(); await t.tap(find.text('OK')); await t.pumpAndSettle();
    await apply(t);
    final q = lists(s).last;
    expect(q, containsPair('orderNumber', 'ORD-7'));
    expect(q, containsPair('shop', 'Hill'));
    expect(q, containsPair('deliveryStatus', 'DELIVERED'));
    expect(q, containsPair('invoiceStatus', 'ISSUED'));
    expect(q, containsPair('orderType', 'FIELD_SALE'));
    expect(q, containsPair('origin', 'SALESMAN'));
    expect(q, containsPair('preparationStatus', 'PREPARED'));
    expect(q, containsPair('discountStatus', 'PENDING_ADMIN_APPROVAL'));
    expect(q, containsPair('dateFrom', isoDay(istToday())));      // the picker opens on India's today and the plain day goes to the server
    expect(find.text('Filters (9)'), findsOneWidget);
  });

  testWidgets('Clear filters removes them all and asks the server again without them', (t) async {
    size(t, 800, 3000);
    final s = api();
    await t.pumpWidget(host(const OrdersScreen(), officeUser, s));
    await t.pumpAndSettle();
    await openSheet(t);
    await t.enterText(find.byKey(const Key('f-orderNumber')), 'ORD-7');
    await apply(t);
    expect(lists(s).last, containsPair('orderNumber', 'ORD-7'));
    await t.tap(find.byKey(const Key('orders-filters-clear')));
    await t.pumpAndSettle();
    expect(lists(s).last.containsKey('orderNumber'), isFalse);
    expect(find.text('Filters'), findsOneWidget);
    expect(find.byKey(const Key('orders-filters-clear')), findsNothing);
  });

  testWidgets('Reset in the sheet clears too', (t) async {
    size(t, 800, 3000);
    final s = api();
    await t.pumpWidget(host(const OrdersScreen(), officeUser, s));
    await t.pumpAndSettle();
    await openSheet(t);
    await t.enterText(find.byKey(const Key('f-orderNumber')), 'ORD-7');
    await apply(t);
    await openSheet(t);
    await t.ensureVisible(find.text('Reset')); await t.tap(find.text('Reset')); await t.pumpAndSettle();
    expect(lists(s).last.containsKey('orderNumber'), isFalse);
    expect(find.text('Filters'), findsOneWidget);
  });

  testWidgets('the staff list shows the shop, kind of order and amount, and the Invoiced tab asks for issued invoices', (t) async {
    size(t, 1400, 2400);
    final s = api(items: const [{'id': 'o1', 'orderNumber': 'ORD-9', 'orderType': 'CUSTOMER_ORDER', 'status': 'CONFIRMED', 'orderDate': '2026-12-20', 'shopName': 'Hill Stores', 'grandTotal': '1000.00', 'discountAmount': '100.00',
      'finalAmount': '900.00', 'customerPhone': '9000000001', 'routeName': 'North', 'itemSummary': ['Soda: 2 × Case'], 'confirmedByName': 'Office One', 'lineCount': 1, 'pieces': 24, 'fulfilledPieces': 0}]);
    await t.pumpWidget(host(const OrdersScreen(), officeUser, s));
    await t.pumpAndSettle();
    // the list is short: contact, items, discount and approver are inside the order
    expect(find.text('Hill Stores'), findsOneWidget); expect(find.text('Customer order'), findsOneWidget); expect(find.text('₹900.00'), findsOneWidget);
    expect(find.textContaining('9000000001'), findsNothing); expect(find.text('Soda: 2 × Case'), findsNothing); expect(find.textContaining('Approved by'), findsNothing);
    expect(find.text('Pending approval'), findsOneWidget);
    await t.tap(find.text('Invoiced'));
    await t.pumpAndSettle();
    expect(lists(s).last['invoiceStatus'], 'ISSUED');
    expect(lists(s).last.containsKey('status'), isFalse);
  });

  testWidgets('a backwards date range is refused and Apply is disabled', (t) async {
    size(t, 800, 3000);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: OrderFilterSheet(current: const {'dateFrom': '2026-12-16', 'dateTo': '2026-12-01'}, manage: true, rep: false, flow: true))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('f-range-error')), findsOneWidget);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply filters')).onPressed, isNull);
  });

  testWidgets('with order preparation off the source, preparation and discount filters are not offered', (t) async {
    size(t, 800, 3000);
    await t.pumpWidget(host(const OrdersScreen(), officeUser, api(flow: false)));
    await t.pumpAndSettle();
    await openSheet(t);
    expect(find.byKey(const Key('f-invoiceStatus')), findsOneWidget);
    for (final k in ['f-origin', 'f-preparationStatus', 'f-discountStatus']) { expect(find.byKey(Key(k)), findsNothing); }
  });

  testWidgets('a salesman gets only what the server allows him', (t) async {
    size(t, 800, 3000);
    final s = api();
    await t.pumpWidget(host(const OrdersScreen(), salesUser, s));
    await t.pumpAndSettle();
    await openSheet(t);
    for (final k in ['f-orderNumber', 'f-shop', 'f-dateFrom', 'f-dateTo', 'f-deliveryStatus']) { expect(find.byKey(Key(k)), findsOneWidget, reason: k); }
    for (final k in ['f-invoiceStatus', 'f-orderType', 'f-origin', 'f-preparationStatus', 'f-discountStatus']) { expect(find.byKey(Key(k)), findsNothing, reason: k); }
    await t.enterText(find.byKey(const Key('f-shop')), 'Hill');
    await apply(t);
    final q = lists(s).last;
    expect(q, containsPair('shop', 'Hill'));
    for (final k in ['origin', 'createdBy', 'preparationStatus', 'discountStatus']) { expect(q.containsKey(k), isFalse); }
  });

  testWidgets('a customer gets only order number, dates and delivery', (t) async {
    size(t, 800, 3000);
    await t.pumpWidget(host(const OrdersScreen(), customerUser, api()));
    await t.pumpAndSettle();
    await openSheet(t);
    for (final k in ['f-orderNumber', 'f-dateFrom', 'f-dateTo', 'f-deliveryStatus']) { expect(find.byKey(Key(k)), findsOneWidget, reason: k); }
    for (final k in ['f-shop', 'f-invoiceStatus', 'f-orderType', 'f-origin', 'f-preparationStatus', 'f-discountStatus']) { expect(find.byKey(Key(k)), findsNothing, reason: k); }
  });

  testWidgets('no match gets a filter-specific empty state', (t) async {
    size(t, 800, 3000);
    await t.pumpWidget(host(const OrdersScreen(), officeUser, api()));
    await t.pumpAndSettle();
    await openSheet(t);
    await t.enterText(find.byKey(const Key('f-orderNumber')), 'ZZZ');
    await apply(t);
    expect(find.text('No orders match'), findsOneWidget);
    expect(find.textContaining('No order matches these filters'), findsOneWidget);
  });
}
