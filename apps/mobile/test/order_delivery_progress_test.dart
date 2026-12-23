import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/orders_screens.dart';

import 'role_parity_test.dart' show Server, host, officeUser, size;

// Orders versus Deliveries: fulfilledPieces is only what the office RELEASED from stock; what reached the door is deliveryProgress (read from the delivery records).
// An order released for 100 pieces whose delivery is still Out for delivery must read 0/100 delivered, never 100/100.
const _progress = {'status': 'OUT_FOR_DELIVERY', 'deliveryId': 'd1', 'deliveryNumber': 'DLV-77', 'deliveredPieces': 0};

Map<String, dynamic> _row({Map<String, dynamic>? progress}) => {
  'id': 'o1', 'orderNumber': 'ORD-1', 'orderType': 'CUSTOMER_ORDER', 'status': 'DELIVERED', 'orderDate': '2026-12-12T05:00:00Z', 'shopName': 'Iniya Beeda Stall', 'grandTotal': '1000.00',
  'fulfilledPieces': 100, 'pieces': 100, 'lineCount': 1, 'invoiceNumber': 'SRS-12-12-2026-001', 'paymentStatus': 'UNPAID', 'deliveryProgress': progress};

Map<String, dynamic> _detail({Map<String, dynamic>? progress}) => {
  ..._row(progress: progress), 'items': [{'id': 'a', 'productId': 'p', 'productName': 'Soda', 'productCode': 'S', 'unitName': 'Case', 'orderedQuantity': 10, 'unitPieces': 10, 'quantityPieces': 100, 'fulfilledPieces': 100,
    'unitPrice': '10.00', 'lineTotal': '1000.00'}], 'fulfilments': [], 'reservationEvents': [], 'invoice': null};

void main() {
  testWidgets('the Orders list shows 0/100 delivered and Out for delivery while the delivery is still out', (t) async {
    size(t, 900, 2400);
    final s = Server({'/orders/flow': {'enabled': false}, '/orders': {'items': [_row(progress: _progress)], 'total': 1}});
    await t.pumpWidget(host(const OrdersScreen(), officeUser, s)); await t.pumpAndSettle();
    expect(find.textContaining('0/100 pieces delivered (Out for delivery)'), findsOneWidget);
    expect(find.textContaining('100/100 pieces delivered'), findsNothing);
  });

  testWidgets('an order with no delivery records keeps showing the released quantity', (t) async {
    size(t, 900, 2400);
    final s = Server({'/orders/flow': {'enabled': false}, '/orders': {'items': [_row()], 'total': 1}});
    await t.pumpWidget(host(const OrdersScreen(), officeUser, s)); await t.pumpAndSettle();
    expect(find.textContaining('100/100 pieces delivered'), findsOneWidget);
  });

  testWidgets('the order screen names the delivery, what was delivered and what was only released, and labels the lines Released', (t) async {
    size(t, 900, 2400);
    final s = Server({'/orders/flow': {'enabled': false}, '/orders/o1': _detail(progress: _progress)});
    await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, s)); await t.pumpAndSettle();
    expect(find.byKey(const Key('order-delivery-chip')), findsOneWidget);
    expect(find.textContaining('Delivery DLV-77: Out for delivery · 0/100 pcs delivered · 100 released from stock'), findsOneWidget);
    expect(find.text('RELEASED', skipOffstage: false), findsOneWidget); expect(find.text('DELIVERED', skipOffstage: false), findsNothing);   // the wide table upper-cases its headers
  });

  testWidgets('a delivered order shows the full count and no released-from-stock remark', (t) async {
    size(t, 900, 2400);
    final s = Server({'/orders/flow': {'enabled': false}, '/orders/o1': _detail(progress: {..._progress, 'status': 'DELIVERED', 'deliveredPieces': 100})});
    await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), officeUser, s)); await t.pumpAndSettle();
    expect(find.textContaining('Delivery DLV-77: Delivered · 100/100 pcs delivered'), findsOneWidget);
    expect(find.textContaining('released from stock'), findsNothing);
  });
}
