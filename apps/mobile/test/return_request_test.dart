import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/returns_closing_screens.dart';
import 'role_parity_test.dart';

Map<String, Object> returnRoutes() => {
  '/returns': {'items': [], 'total': 0},
  '/orders': {'items': [{'id': 'o1', 'orderNumber': 'ORD-20261229-00001', 'orderType': 'CUSTOMER_ORDER', 'orderDate': '2026-12-29T05:00:00Z', 'shopName': 'Hill Shop', 'fulfilledPieces': 60, 'pieces': 60, 'cases': 5, 'loosePieces': 0, 'grandTotal': '550.00'}]},
  '/returns/eligible': [{'productId': 'p1', 'productName': 'BisBeri 1L', 'eligiblePieces': 60, 'casePieces': 12}],
  'POST /returns': {'returnNumber': 'RET-20261229-00001'},
};

void main() {
  testWidgets('a return is entered in cases with a chosen reason', (t) async {
    size(t, 420, 1800);
    final server = Server(returnRoutes());
    await t.pumpWidget(host(const ReturnsScreen(), customerUser, server));
    await t.pumpAndSettle();
    await t.tap(find.text('Request a return')); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('return-order-o1'))); await t.pumpAndSettle();
    expect(find.text('Can return 5 cases'), findsOneWidget);
    expect(find.text('1 case = 12 pieces'), findsOneWidget);
    await t.enterText(find.byKey(const Key('qty-cases')), '9'); await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byKey(const Key('qty-cases'))).controller!.text, '5');
    await t.enterText(find.byKey(const Key('qty-cases')), ''); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cases-more-p1'))); await t.pumpAndSettle();
    expect(find.text('1 product · 1 case'), findsOneWidget);
    await t.enterText(find.byKey(const Key('qty-cases')), '2'); await t.pumpAndSettle();
    expect(find.text('1 product · 2 cases'), findsOneWidget);
    await t.tap(find.text('Send return request')); await t.pumpAndSettle();
    expect(find.text('Choose why you are returning these goods.'), findsOneWidget);
    expect(server.posts('/returns'), isEmpty);
    await t.tap(find.text('Damaged')); await t.pumpAndSettle();
    await t.tap(find.text('Send return request')); await t.pumpAndSettle();
    final body = server.posts('/returns').single.data as Map;
    expect(jsonDecode(jsonEncode(body)), {'orderId': 'o1', 'reason': 'Damaged', 'items': [{'productId': 'p1', 'quantityPieces': 24}]});
  });
}
