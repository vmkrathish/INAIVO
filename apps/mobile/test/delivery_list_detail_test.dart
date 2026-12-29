import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/deliveries/delivery_screens.dart';

import 'deliveries_test.dart' show dl, srv;
import 'delivery_collection_test.dart' show col, collector, officeUser;
import 'role_parity_test.dart' show host, size;

Map<String, dynamic> rich() => {
  ...dl(), 'invoiceTotal': '10000.00', 'invoiceDate': '2026-12-09', 'paymentStatus': 'UNPAID', 'collectedPending': '7000.00', 'collection': col(pending: '7000.00'),
  'items': [{'id': 'it1', 'productId': 'p1', 'name': 'Biscuit', 'quantityPieces': 24, 'deliveredQuantityPieces': 0, 'returnedQuantityPieces': 0, 'outstandingPieces': 24, 'unitPrice': '40.00', 'lineTotal': '960.00'}],
};

void main() {
  testWidgets('the salesman list shows customer, phone, invoice amount, payment state and the pending collection (never as paid)', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const DeliveriesScreen(), collector, srv(rich()))); await t.pumpAndSettle();
    expect(find.textContaining('Corner Store'), findsWidgets); expect(find.textContaining('SRS/001'), findsWidgets);
    expect(find.textContaining('Phone 9000000001'), findsOneWidget);
    expect(find.text('₹10,000.00'), findsOneWidget); expect(find.text('Unpaid · ₹7,000.00 awaiting verification'), findsOneWidget);
    expect(find.textContaining('Paid'), findsNothing);
  });

  testWidgets('the wide list has Invoice and Payment columns for the office', (t) async {
    size(t, 1400, 900);
    await t.pumpWidget(host(const DeliveriesScreen(), officeUser, srv(rich()))); await t.pumpAndSettle();
    expect(find.text('Invoice amount'), findsOneWidget); expect(find.text('Payment'), findsOneWidget); expect(find.text('₹10,000.00'), findsOneWidget);
  });

  testWidgets('the detail shows invoice date, each product with quantity x unit price = line total, and the invoice total', (t) async {
    size(t, 420, 3400);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), collector, srv(rich()))); await t.pumpAndSettle();
    expect(find.text('Invoice date'), findsOneWidget);
    expect(find.textContaining('24 pieces × ₹40.00 = ₹960.00'), findsOneWidget);
    expect(find.text('Invoice total'), findsWidgets);
  });

  testWidgets('an older server without these fields still renders both screens', (t) async {
    size(t, 420, 3400);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), collector, srv(dl()))); await t.pumpAndSettle();
    expect(find.text('Biscuit'), findsOneWidget);
    await t.pumpWidget(host(const DeliveriesScreen(), collector, srv(dl()))); await t.pumpAndSettle();
    expect(find.textContaining('Corner Store'), findsWidgets);
  });
}
