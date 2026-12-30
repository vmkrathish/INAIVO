import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart' show Key, SizedBox;
import 'package:inaivo/features/orders/edit_order_screen.dart';
import 'package:inaivo/features/orders/orders_screens.dart';

import 'role_parity_test.dart' show Server, host, officeUser, size;

// E1: a submitted order can be edited by the office; an approved one is read-only for everyone.
Map<String, dynamic> _order(Map<String, dynamic> over) => {
  'id': 'o1', 'orderNumber': 'ORD-1', 'orderType': 'CUSTOMER_ORDER', 'status': 'SUBMITTED', 'orderDate': '2026-12-12T05:00:00Z', 'shopName': 'Hill Shop', 'grandTotal': '240.00', 'fulfilledPieces': 0, 'pieces': 24, 'lineCount': 1,
  'items': [], 'fulfilments': [], 'reservationEvents': [], 'invoice': null, ...over};

void main() {
  testWidgets('a submitted order offers Edit order and names its source', (t) async {
    size(t, 900, 2400);
    final s = Server({'/orders/flow': {'enabled': true}, '/orders/o1': _order({'editable': true, 'origin': 'CUSTOMER', 'createdByName': 'Shop Owner'})});
    await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, s)); await t.pumpAndSettle();
    expect(find.text('Edit order'), findsOneWidget);
    expect(find.text('Customer order · placed by Shop Owner'), findsOneWidget);
    expect(find.text('Approved order'), findsNothing);
  });

  testWidgets('an approved order has no editing, only the invoice or cancel and replace', (t) async {
    size(t, 900, 2400);
    final s = Server({'/orders/flow': {'enabled': true}, '/orders/o1': _order({'status': 'CONFIRMED', 'editable': false, 'lockedAt': '2026-12-12T06:00:00Z', 'preparationStatus': 'PREPARED', 'discountConfirmed': true})});
    await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, s)); await t.pumpAndSettle();
    expect(find.text('Approved order'), findsOneWidget);
    expect(find.text('Issue invoice'), findsOneWidget);
    expect(find.text('Cancel and replace'), findsOneWidget);
    expect(find.text('Edit order'), findsNothing);
    expect(find.text('Change quantities'), findsNothing);
  });

  testWidgets('delivery can be recorded only after the invoice is issued', (t) async {
    size(t, 900, 2400);
    bool enabled() => t.widget<ButtonStyleButton>(find.ancestor(of: find.text('Record delivery'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first).onPressed != null;
    Future<void> open(Map<String, dynamic>? invoice) async {
      await t.pumpWidget(const SizedBox()); await t.pumpAndSettle();
      final s = Server({'/orders/flow': {'enabled': true}, '/orders/o1': _order({'status': 'CONFIRMED', 'editable': false, 'lockedAt': '2026-12-12T06:00:00Z', 'invoice': invoice})});
      await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, s)); await t.pumpAndSettle();
    }
    await open(null);
    expect(enabled(), isFalse);
    expect(find.text('Issue the invoice first to record delivery.'), findsOneWidget);
    expect(t.getTopLeft(find.text('Approved order')).dy, lessThan(t.getTopLeft(find.text('Items')).dy));
    await open({'id': 'i1', 'invoiceNumber': 'INV-1', 'status': 'DRAFT'});
    expect(enabled(), isFalse);
    await open({'id': 'i1', 'invoiceNumber': 'INV-1', 'status': 'ISSUED'});
    expect(enabled(), isTrue);
    expect(find.text('Issue the invoice first to record delivery.'), findsNothing);
  });

  testWidgets('editing keeps the original unit and price and saves only after the changes are confirmed', (t) async {
    size(t, 900, 2800);
    Map<String, dynamic> item(String id, String name, String unit, int per, int qty, String total) => {'id': id, 'productId': 'p-$id', 'packagingOptionId': 'u-$id', 'productName': name, 'unitName': unit,
      'orderedQuantity': qty, 'quantityPieces': per * qty, 'unitPrice': '10.00', 'lineTotal': total};
    final s = Server({
      '/orders/o1': _order({'editable': true, 'billingRev': 3, 'items': [item('i1', 'Cola', 'Box', 24, 2, '480.00')]}),
      'POST /orders/o1/edit-preview': {'changes': [{'kind': 'QUANTITY', 'productName': 'Cola', 'unitName': 'Box', 'quantityBefore': 2, 'quantityAfter': 3, 'lineTotalBefore': '480.00', 'lineTotalAfter': '720.00'}], 'subtotalBefore': '480.00', 'subtotalAfter': '720.00', 'notesChanged': false},
      '/orders/catalogue': [],
    });
    await t.pumpWidget(host(const EditOrderScreen(id: 'o1'), officeUser, s)); await t.pumpAndSettle();
    expect(find.textContaining('Box of 24 pieces'), findsOneWidget);
    expect(find.textContaining('a piece (agreed)'), findsOneWidget);
    await t.enterText(find.byKey(const Key('qty-cases')), '3'); await t.pump();
    await t.tap(find.byKey(const Key('review-changes'))); await t.pumpAndSettle();
    expect(find.textContaining('quantity 2 → 3'), findsOneWidget);
    expect(find.text('Confirm and save'), findsOneWidget);
    await t.tap(find.text('Keep editing')); await t.pumpAndSettle();
    expect(find.text('Confirm the changes'), findsNothing);
  });

  testWidgets('edit and approved screens fit a narrow phone without overflow', (t) async {
    size(t, 360, 780);
    final line = {'id': 'i1', 'productId': 'p1', 'packagingOptionId': 'u1', 'productName': 'A rather long product name that has to wrap on a phone 250 ml', 'unitName': 'Box', 'orderedQuantity': 2, 'quantityPieces': 48, 'unitPrice': '10.00', 'lineTotal': '480.00'};
    final s = Server({'/orders/flow': {'enabled': true}, '/orders/catalogue': [],
      '/orders/o1': _order({'editable': true, 'billingRev': 3, 'items': [line]}),
      '/orders/o2': _order({'id': 'o2', 'status': 'CONFIRMED', 'editable': false, 'lockedAt': '2026-12-12T06:00:00Z', 'preparationStatus': 'PREPARED', 'discountConfirmed': true,
        'editHistory': [{'at': '2026-12-12T05:30:00Z', 'by': 'Office Person With A Long Name', 'entries': ['Removed A rather long product name that has to wrap on a phone: 3 unit(s), 3 pieces, ₹20.00 a piece']}]})});
    await t.pumpWidget(host(const EditOrderScreen(id: 'o1'), officeUser, s)); await t.pumpAndSettle();
    expect(find.byKey(const Key('qty-cases')), findsOneWidget); expect(find.byKey(const Key('qty-loose')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox()); await t.pumpAndSettle();
    await t.pumpWidget(host(const OrderDetailScreen(id: 'o2'), officeUser, s)); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}

