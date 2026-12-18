import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/orders/orders_screens.dart';

import 'role_parity_test.dart' show Server, host, officeUser, customerUser, size;

Map<String, dynamic> item(String id, int ordered, {int? prepared}) => {
  'id': id, 'productId': 'p$id', 'productName': 'Soda $id', 'productCode': 'S$id', 'unitName': 'Case', 'orderedQuantity': 1, 'unitPieces': ordered, 'quantityPieces': ordered,
  'fulfilledPieces': 0, 'unitPrice': '10.00', 'lineTotal': '${ordered * 10}.00', 'preparedPieces': prepared};

Map<String, dynamic> order({String status = 'CONFIRMED', Map<String, dynamic> over = const {}}) => {
  'id': 'o1', 'orderNumber': 'ORD-1', 'orderType': 'CUSTOMER_ORDER', 'status': status, 'orderDate': '2026-12-16T05:00:00Z', 'shopName': 'Corner Store', 'grandTotal': '240.00',
  'fulfilledPieces': 0, 'pieces': 24, 'lineCount': 2, 'items': [item('a', 12), item('b', 12)], 'fulfilments': [], 'reservationEvents': [], 'invoice': null, ...over};

// An administrator holds discount:approve; office staff do not (backend/app/security/permissions.py).
final adminD = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: [...officeUser.permissions, 'discount:approve']);
const flowOn = {'/orders/flow': {'enabled': true}};
const flowOff = {'/orders/flow': {'enabled': false}};

void main() {
  group('order preparation (staff)', () {
    testWidgets('with the flow switched on, an unprepared confirmed order offers Start preparation and no generic Create invoice', (t) async {
      size(t, 900, 2400);
      final server = Server({...flowOn, '/orders/o1': order()});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, server));
      await t.pumpAndSettle();
      expect(find.text('Start preparation'), findsOneWidget);
      expect(find.text('Create invoice'), findsNothing);
      await t.tap(find.text('Start preparation'));
      await t.pumpAndSettle();
      expect(server.posts('/orders/o1/preparation/start'), hasLength(1));
    });

    testWidgets('with the flow switched off nothing changes: no preparation card, the old Create invoice button stays', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, Server({...flowOff, '/orders/o1': order()})));
      await t.pumpAndSettle();
      expect(find.text('Order preparation'), findsNothing);
      expect(find.text('Start preparation'), findsNothing);
      expect(find.text('Create invoice'), findsOneWidget);
    });

    testWidgets('a prepared quantity above the ordered quantity is refused on screen and Confirm quantities stays disabled', (t) async {
      size(t, 900, 2400);
      final o = order(over: {'preparationStatus': 'IN_PREPARATION', 'billingRev': 1});
      final server = Server({...flowOn, '/orders/o1': o});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, server));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '13');
      await t.pump();
      expect(find.textContaining('at most 12'), findsOneWidget);
      final confirm = t.widget<ButtonStyleButton>(find.ancestor(of: find.text('Confirm quantities'), matching: find.bySubtype<ButtonStyleButton>()).first);
      expect(confirm.onPressed, isNull);
      expect(server.calls.where((c) => c.method != 'GET'), isEmpty);
    });

    testWidgets('confirming saves at the screen\'s revision and then confirms; the discount is sent once as one overall discount', (t) async {
      size(t, 900, 2800);
      final o = order(over: {'preparationStatus': 'IN_PREPARATION', 'billingRev': 3});
      final server = Server({...flowOn, '/orders/o1': o, 'PUT /orders/o1/preparation': {...o, 'billingRev': 4}});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, server));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '10');
      await t.pump();
      await t.tap(find.text('Confirm quantities'));
      await t.pumpAndSettle();
      final put = server.calls.firstWhere((c) => c.method == 'PUT' && c.path.endsWith('/preparation'));
      expect(put.data['expectedRev'], 3);
      expect((put.data['lines'] as List).first['preparedPieces'], 10);
      expect(server.posts('/orders/o1/preparation/confirm').single.data['expectedRev'], 4);
    });

    testWidgets('Issue invoice appears only once the discount is confirmed', (t) async {
      size(t, 900, 2800);
      final prepared = {'preparationStatus': 'PREPARED', 'billingRev': 5, 'preparedSubtotal': '240.00'};
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), adminD, Server({...flowOn, '/orders/o1': order(over: {...prepared, 'discountConfirmed': false})})));
      await t.pumpAndSettle();
      expect(find.text('Overall bill discount'), findsOneWidget);
      expect(find.text('Confirm discount'), findsOneWidget);
      expect(find.text('Issue invoice'), findsNothing);
      final server = Server({...flowOn, '/orders/o1': order(over: {...prepared, 'discountConfirmed': true})});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), adminD, server));
      await t.pumpAndSettle();
      await t.tap(find.text('Issue invoice'));
      await t.pumpAndSettle();
      final call = server.posts('/orders/o1/issue-invoice').single;
      expect(call.data['expectedRev'], 5);
      expect(call.headers['Idempotency-Key'], isNotNull);
    });

    testWidgets('a submitted customer order can be rejected by staff', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, Server({...flowOn, '/orders/o1': order(status: 'SUBMITTED')})));
      await t.pumpAndSettle();
      expect(find.text('Reject order'), findsOneWidget);
    });
  });

  group('what a customer sees', () {
    testWidgets('the prepared quantities, the discount and the final amount, but no preparation controls and no internal reason', (t) async {
      size(t, 900, 2400);
      final o = order(over: {'preparationStatus': 'PREPARED', 'preparedSubtotal': '200.00', 'discountType': 'PERCENT', 'discountValue': '10.00', 'discountAmount': '20.00', 'finalAmount': '180.00', 'discountConfirmed': true,
        'items': [item('a', 12, prepared: 10), item('b', 12, prepared: 10)]});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), customerUser, Server({...flowOn, '/orders/o1': o})));
      await t.pumpAndSettle();
      expect(find.text('Final amount'), findsOneWidget);
      expect(find.text('₹180.00'), findsOneWidget);
      expect(find.text('PREPARED'), findsOneWidget);   // the Items table column header
      expect(find.text('Order preparation'), findsNothing);
      expect(find.text('Overall bill discount'), findsNothing);
      expect(find.textContaining('Reason'), findsNothing);
    });

    testWidgets('a rejected order shows the reason to the person who placed it', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), customerUser, Server({...flowOn, '/orders/o1': order(status: 'REJECTED', over: {'rejectionReason': 'Out of season'})})));
      await t.pumpAndSettle();
      expect(find.textContaining('Rejected: Out of season'), findsOneWidget);
    });
  });
}
