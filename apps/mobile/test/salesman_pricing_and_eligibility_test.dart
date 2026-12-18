import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'create_bill_common_test.dart' show BillServer, add, chooseCustomer, open;
import 'place_order_for_customer_test.dart' show officeWithCreate, salesWithCreate, settle, typeSearch;

/// Two salesman rules on Flutter. (1) Pricing: the server's line total, subtotal, discount AMOUNT and final amount, read-only; the discount rule never arrives.
/// (2) Eligibility: the list is the server's route-filtered picker, the screen says so, and a refusal from the server is shown.

Map<String, dynamic> _salesmanQuote() => {
  'lines': [{'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 2, 'pieces': 24, 'unitPrice': '120.00', 'lineTotal': '240.00', 'name': 'Club Soda'}],
  'productCount': 1, 'totalPieces': 24, 'subtotal': '240.00', 'unpricedLines': 0,
  'discount': {'state': 'DEFAULT_APPLIES', 'amount': '24.00'},        // exactly what a salesman receives: no type, no value
  'finalAmount': '216',
};

Map<String, dynamic> _order({String prep = 'PREPARED', String? discount = '24.00', String finalAmount = '216.00'}) => {
  'id': 'o9', 'orderNumber': 'ORD-9', 'status': 'CONFIRMED', 'orderType': 'CUSTOMER_ORDER', 'shopName': 'Hill Shop', 'lineCount': 1, 'pieces': 24, 'fulfilledPieces': 0,
  'orderDate': '2026-12-16T05:00:00Z', 'preparationStatus': prep, 'subtotal': '240.00', 'discountAmount': discount, 'finalAmount': finalAmount,
  'items': [{'id': 'i1', 'productName': 'Club Soda', 'unitName': 'Case', 'unitPieces': 12, 'orderedQuantity': 2, 'quantityPieces': 24, 'fulfilledPieces': 0, 'unitPrice': '120.00', 'lineTotal': '240.00'}],
  'fulfilments': [],
};

String _text(WidgetTester t, Key k) => t.widgetList<Text>(find.descendant(of: find.byKey(k), matching: find.byType(Text))).map((w) => w.data ?? '').join(' | ');

void main() {
  group('salesman pricing visibility', () {
    testWidgets('the quote shows line total, subtotal, discount amount and final amount, with no discount rule and nothing to edit', (t) async {
      final s = BillServer()..quoteBody = _salesmanQuote();
      await open(t, salesWithCreate, server: s);
      await add(t, cases: '2');
      await chooseCustomer(t, 'hill', 'Hill Shop');
      expect(_text(t, const Key('quote-line-total-0')), contains('240'));
      expect(_text(t, const Key('quote-subtotal')), contains('240'));
      final d = _text(t, const Key('quote-discount'));
      expect(d, contains('24')); expect(d, contains('−')); expect(d, isNot(contains('%'))); expect(d, isNot(contains('PERCENT')));
      expect(_text(t, const Key('quote-final')), contains('216'));
      expect(find.descendant(of: find.byKey(const Key('order-summary')), matching: find.byType(TextField)), findsNothing);
      expect(find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText ?? '').toLowerCase().contains('discount')), findsNothing);
    });

    testWidgets('nothing the salesman sends carries a price, total or discount', (t) async {
      final s = BillServer()..quoteBody = _salesmanQuote();
      await open(t, salesWithCreate, server: s);
      await add(t, cases: '2');
      await chooseCustomer(t, 'hill', 'Hill Shop');
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      for (final c in s.calls.where((c) => c.method == 'POST')) { expect('${c.data}', isNot(matches(RegExp('price|total|discount|amount', caseSensitive: false)))); }
    });

    testWidgets('his own order shows subtotal, the discount amount and the final amount, read-only', (t) async {
      final s = BillServer(); s.routes['/orders/o9'] = _order();
      await open(t, salesWithCreate, server: s, start: '/orders/o9');
      expect(_text(t, const Key('rep-subtotal')), contains('240'));
      expect(_text(t, const Key('rep-discount')), contains('24'));
      expect(_text(t, const Key('rep-final')), contains('216'));
      expect(find.text('Final amount'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('rep-amounts')), matching: find.byType(TextField)), findsNothing);
      expect(find.descendant(of: find.byKey(const Key('rep-amounts')), matching: find.byType(ButtonStyleButton)), findsNothing);
      expect(find.textContaining('PERCENT'), findsNothing);
    });

    testWidgets('before preparation the final figure is labelled an estimate and the discount reads None', (t) async {
      final s = BillServer(); s.routes['/orders/o9'] = _order(prep: 'IN_PREPARATION', discount: null, finalAmount: '240.00');
      await open(t, salesWithCreate, server: s, start: '/orders/o9');
      expect(find.text('Estimated final amount'), findsOneWidget);
      expect(_text(t, const Key('rep-discount')), contains('None'));
    });

    testWidgets('office staff do not get the salesman amounts card', (t) async {
      final s = BillServer(); s.routes['/orders/o9'] = _order();
      await open(t, officeWithCreate, server: s, start: '/orders/o9');
      expect(find.byKey(const Key('rep-amounts')), findsNothing);
    });
  });

  group('salesman customer eligibility', () {
    testWidgets('the salesman is told only customers on his routes are listed, and the list is the server picker', (t) async {
      final s = await open(t, salesWithCreate);
      expect(find.textContaining('Only customers on your routes are listed'), findsOneWidget);
      await typeSearch(t, 'hill'); await settle(t);
      expect(s.searches, isNotEmpty);
      expect(s.calls.any((c) => c.path == '/customers' || c.path.startsWith('/sales') || c.path.contains('for-customer')), isFalse);
    });

    testWidgets('an empty result explains that the shop is not on his route', (t) async {
      await open(t, salesWithCreate);
      await typeSearch(t, 'zzzzzz'); await settle(t);
      expect(find.textContaining('No customer on your routes matches'), findsOneWidget);
    });

    testWidgets('office staff are not told about routes', (t) async {
      await open(t, officeWithCreate);
      expect(find.textContaining('Only customers on your routes'), findsNothing);
    });

    testWidgets('when the server refuses a customer who is not on his route, the reason is shown and no order appears', (t) async {
      final s = BillServer()..quoteBody = _salesmanQuote();
      s.script.add((403, {'code': 'CUSTOMER_NOT_ON_YOUR_ROUTE', 'message': 'This customer is not on a route you work. Ask the office to place the order, or to assign the customer to your route.'}));
      await open(t, salesWithCreate, server: s);
      await add(t, cases: '2');
      await chooseCustomer(t, 'hill', 'Hill Shop');
      await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
      expect(find.textContaining('not on a route you work'), findsWidgets);
      expect(find.text('Status: SUBMITTED'), findsNothing);
      expect(s.orderPosts, hasLength(1));
    });
  });
}
