import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/orders/orders_screens.dart';

import 'role_parity_test.dart' show Server, host, officeUser, salesUser, customerUser, size;

// Phase D: order approval and rejection, the discount request / decision controls and the one-step invoice, by role. Every figure on screen is the server's.
const adminD = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: [...[
  'order:manage', 'order:read', 'order:create', 'order:cancel', 'invoice:read', 'invoice:manage', 'catalogue:read'], 'discount:approve']);

Map<String, dynamic> item(String id, int ordered, {int? prepared}) => {
  'id': id, 'productId': 'p$id', 'productName': 'Soda $id', 'productCode': 'S$id', 'unitName': 'Case', 'orderedQuantity': 1, 'unitPieces': ordered, 'quantityPieces': ordered,
  'fulfilledPieces': 0, 'unitPrice': '10.00', 'lineTotal': '${ordered * 10}.00', 'preparedPieces': prepared};

Map<String, dynamic> order({String status = 'CONFIRMED', Map<String, dynamic> over = const {}}) => {
  'id': 'o1', 'orderNumber': 'ORD-1', 'orderType': 'CUSTOMER_ORDER', 'status': status, 'orderDate': '2026-12-16T05:00:00Z', 'shopName': 'Corner Store', 'grandTotal': '240.00',
  'fulfilledPieces': 0, 'pieces': 24, 'lineCount': 2, 'items': [item('a', 12), item('b', 12)], 'fulfilments': [], 'reservationEvents': [], 'invoice': null, ...over};

const flowOn = {'/orders/flow': {'enabled': true}};
const prepared = {'preparationStatus': 'PREPARED', 'billingRev': 7, 'preparedSubtotal': '240.00'};
const pending = {'id': 'r1', 'status': 'PENDING', 'discountType': 'PERCENT', 'discountValue': '10.00', 'requestedAmount': '24.00', 'reason': 'bulk buyer', 'requestedByName': 'Office One'};

Finder button(String label) => find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>()).first;

void main() {
  group('approval and rejection', () {
    testWidgets('staff see Approve order and Reject order on a submitted order; approving sends the optional note to confirm', (t) async {
      size(t, 900, 2400);
      final server = Server({...flowOn, '/orders/o1': order(status: 'SUBMITTED')});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, server));
      await t.pumpAndSettle();
      expect(find.text('Approve order'), findsOneWidget);
      expect(find.text('Reject order'), findsOneWidget);
      expect(find.text('Confirm and keep stock'), findsNothing);
      await t.tap(find.text('Approve order'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'stock checked');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Approve order').last);
      await t.pumpAndSettle();
      final call = server.posts('/orders/o1/confirm').single;
      expect(call.data, {'note': 'stock checked'});
    });

    testWidgets('approving with no note sends an empty body', (t) async {
      size(t, 900, 2400);
      final server = Server({...flowOn, '/orders/o1': order(status: 'SUBMITTED')});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, server));
      await t.pumpAndSettle();
      await t.tap(find.text('Approve order'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Approve order').last);
      await t.pumpAndSettle();
      expect(server.posts('/orders/o1/confirm').single.data, <String, dynamic>{});
    });

    for (final (name, user) in [('salesman', salesUser), ('customer', customerUser)]) {
      testWidgets('a $name sees the order status read-only: no approve, reject, discount or invoice action', (t) async {
        size(t, 900, 2400);
        final server = Server({...flowOn, '/orders/o1': order(status: 'SUBMITTED')});
        await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), user, server));
        await t.pumpAndSettle();
        for (final label in ['Approve order', 'Reject order', 'Request discount approval', 'Approve discount', 'Issue invoice', 'Record delivery']) {
          expect(find.text(label), findsNothing, reason: '$name $label');
        }
        expect(server.calls.where((c) => c.method != 'GET'), isEmpty);
      });
    }

    testWidgets('the progress strip names who approved and when for staff only', (t) async {
      size(t, 900, 2400);
      final o = order(over: {'confirmedAt': '2026-12-16T06:30:00Z', 'confirmedByName': 'Office One'});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, Server({...flowOn, '/orders/o1': o})));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('order-progress')), findsOneWidget);
      expect(find.text('✓ Approved'), findsOneWidget);
      expect(find.textContaining('by Office One'), findsOneWidget);
      expect(find.text('○ Invoice issued'), findsOneWidget);
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), customerUser, Server({...flowOn, '/orders/o1': order(over: {'confirmedAt': '2026-12-16T06:30:00Z'})})));
      await t.pumpAndSettle();
      expect(find.text('✓ Approved'), findsOneWidget);
      expect(find.textContaining('by Office One'), findsNothing);
    });

    testWidgets('a rejected order shows its reason to the customer and ends the strip at Rejected', (t) async {
      size(t, 900, 2400);
      final o = order(status: 'REJECTED', over: {'rejectionReason': 'Price list is being revised'});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), customerUser, Server({...flowOn, '/orders/o1': o})));
      await t.pumpAndSettle();
      expect(find.textContaining('Price list is being revised'), findsOneWidget);
      expect(find.text('✓ Rejected'), findsOneWidget);
      expect(find.text('Approve order'), findsNothing);
    });
  });

  group('discount controls follow the role', () {
    testWidgets('office staff have no direct discount form: confirm no discount, or request one', (t) async {
      size(t, 900, 3200);
      final server = Server({...flowOn, '/orders/o1': order(over: {...prepared, 'discountConfirmed': false})});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, server));
      await t.pumpAndSettle();
      expect(find.text('Confirm discount'), findsNothing);
      expect(find.text('Confirm: no discount'), findsOneWidget);
      expect(t.widget<ButtonStyleButton>(button('Request discount approval')).onPressed, isNull);          // nothing to send yet
      await t.enterText(find.byType(TextField).at(0), '10');
      await t.enterText(find.byType(TextField).at(1), 'bulk buyer');
      await t.pump();
      await t.tap(find.text('Request discount approval'));
      await t.pumpAndSettle();
      final call = server.posts('/orders/o1/discount/request').single;
      expect(call.data, {'expectedRev': 7, 'type': 'PERCENT', 'value': '10', 'reason': 'bulk buyer'});
    });

    testWidgets("office staff apply the customer's default discount with one button when the order has one", (t) async {
      size(t, 900, 3200);
      final server = Server({...flowOn, '/orders/o1': order(over: {...prepared, 'discountConfirmed': false, 'defaultDiscountType': 'PERCENT', 'defaultDiscountValue': '5.00'})});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, server));
      await t.pumpAndSettle();
      expect(find.text('Confirm: no discount'), findsNothing);
      await t.tap(find.textContaining("Apply the customer's default discount (5%)"));
      await t.pumpAndSettle();
      expect(server.posts('/orders/o1/discount/apply-default').single.data, {'expectedRev': 7});
    });

    testWidgets('while a request is pending the office sees it is waiting and nobody can issue the invoice', (t) async {
      size(t, 900, 3200);
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, Server({...flowOn, '/orders/o1': order(over: {...prepared, 'discountConfirmed': false, 'pendingDiscountRequest': pending})})));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('discount-pending')), findsOneWidget);
      expect(find.textContaining('Waiting for the administrator'), findsOneWidget);
      for (final l in ['Issue invoice', 'Approve discount', 'Request discount approval', 'Confirm discount']) {
        expect(find.text(l), findsNothing, reason: l);
      }
    });

    testWidgets('the administrator approves or rejects; rejecting needs a note', (t) async {
      size(t, 900, 3200);
      final server = Server({...flowOn, '/orders/o1': order(over: {...prepared, 'discountConfirmed': false, 'pendingDiscountRequest': pending}),
        'POST /orders/discount-requests/r1/decide': {'result': 'APPROVED'}});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), adminD, server));
      await t.pumpAndSettle();
      expect(find.text('Confirm discount'), findsNothing);                      // the direct form waits until the request is decided
      expect(t.widget<ButtonStyleButton>(button('Reject discount')).onPressed, isNull);
      await t.tap(find.text('Approve discount'));
      await t.pumpAndSettle();
      expect(server.posts('/orders/discount-requests/r1/decide').single.data, {'approve': true});
      await t.enterText(find.byType(TextField).first, 'margin too thin');
      await t.pump();
      await t.tap(find.text('Reject discount'));
      await t.pumpAndSettle();
      expect(server.posts('/orders/discount-requests/r1/decide').last.data, {'approve': false, 'note': 'margin too thin'});
    });

    testWidgets('the administrator can still authorise a discount directly', (t) async {
      size(t, 900, 3200);
      final server = Server({...flowOn, '/orders/o1': order(over: {...prepared, 'discountConfirmed': false})});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), adminD, server));
      await t.pumpAndSettle();
      expect(find.text('Confirm discount'), findsOneWidget);
      expect(find.text('Request discount approval'), findsNothing);
    });

    testWidgets('the office sees why the last request was rejected, and an approved discount as locked', (t) async {
      size(t, 900, 3200);
      final rejected = {...pending, 'status': 'REJECTED', 'decisionNote': 'margin too thin'};
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, Server({...flowOn, '/orders/o1': order(over: {...prepared, 'discountConfirmed': false, 'lastDiscountDecision': rejected})})));
      await t.pumpAndSettle();
      expect(find.textContaining('rejected: margin too thin'), findsOneWidget);
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, Server({...flowOn, '/orders/o1': order(over: {...prepared, 'discountConfirmed': true, 'discountType': 'PERCENT', 'discountValue': '10.00', 'discountAmount': '24.00', 'finalAmount': '216.00'})})));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('discount-locked')), findsOneWidget);
      expect(find.text('Issue invoice'), findsOneWidget);
    });
  });

  group('invoice', () {
    testWidgets('an issued invoice is shown as issued with no way to issue again or change quantities', (t) async {
      size(t, 900, 3200);
      final inv = {'id': 'i1', 'invoiceNumber': 'INV-9', 'status': 'ISSUED', 'invoiceDate': '2026-12-16'};
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, Server({...flowOn, '/orders/o1': order(status: 'INVOICED', over: {...prepared, 'discountConfirmed': true, 'invoice': inv})})));
      await t.pumpAndSettle();
      expect(find.textContaining('Invoice issued · INV-9'), findsOneWidget);
      expect(find.text('Issue invoice'), findsNothing);
      expect(find.text('Change quantities'), findsNothing);
      expect(find.text('✓ Invoice issued'), findsOneWidget);
    });
  });
}
