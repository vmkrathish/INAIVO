import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/record_delivery.dart';
import 'role_parity_test.dart';

const deliveryOrder = {'id': 'o1', 'orderNumber': 'ORD-20261229-00001', 'shopName': 'Hill Shop', 'invoice': {'id': 'i1'},
  'items': [{'id': 'a', 'productId': 'p1', 'productName': 'BisBeri 1L', 'quantityPieces': 60, 'fulfilledPieces': 0, 'casePieces': 12}]};
Map<String, Object> deliveryRoutes() => {'/invoices/i1': {'id': 'i1', 'invoiceNumber': 'SRS-29-12-2026-001', 'status': 'ISSUED', 'grandTotal': '550.00', 'paidTotal': '0.00', 'outstanding': '550.00'}};

Future<void> open(WidgetTester t, Server server) async {
  size(t, 420, 1800);
  await t.pumpWidget(host(Builder(builder: (c) => TextButton(onPressed: () => Navigator.of(c, rootNavigator: true).push(MaterialPageRoute<bool>(builder: (_) => const RecordDeliveryPage(order: deliveryOrder))), child: const Text('open'))), officeUser, server));
  await t.pumpAndSettle();
  await t.tap(find.text('open')); await t.pumpAndSettle();
}

void main() {
  testWidgets('payment must be chosen; UPI above the bill becomes the balance, cash may be more; delivery then payment are sent', (t) async {
    final server = Server(deliveryRoutes());
    await open(t, server);
    await t.tap(find.byKey(const Key('delivery-save'))); await t.pumpAndSettle();
    expect(find.text('Choose how the shop is paying.'), findsOneWidget);
    expect(server.posts('/fulfil'), isEmpty);
    await t.tap(find.byKey(const Key('pay-UPI'))); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('pay-amount')), '550.01'); await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byKey(const Key('pay-amount'))).controller!.text, '550.00');
    expect(find.textContaining('UPI cannot be more than ₹550.00'), findsOneWidget);
    await t.tap(find.byKey(const Key('pay-CASH'))); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('pay-amount')), '900'); await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byKey(const Key('pay-amount'))).controller!.text, '900');
    expect(find.text('₹350.00 extra: shop wallet ₹350.00'), findsOneWidget);
    await t.enterText(find.byKey(const Key('pay-amount')), '200'); await t.pumpAndSettle();
    expect(find.textContaining('stays on credit'), findsOneWidget);
    await t.tap(find.byKey(const Key('delivery-save'))); await t.pumpAndSettle();
    expect(server.posts('/fulfil').single.data, {'source': 'GODOWN', 'lines': [{'orderItemId': 'a', 'pieces': 60}]});
    expect(server.posts('/invoices/i1/payments').single.data, {'amount': '200', 'method': 'CASH'});
  });

  testWidgets('credit records the delivery and no money', (t) async {
    final server = Server(deliveryRoutes());
    await open(t, server);
    await t.tap(find.byKey(const Key('pay-CREDIT'))); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('delivery-save'))); await t.pumpAndSettle();
    expect(server.posts('/fulfil'), hasLength(1));
    expect(server.posts('/payments'), isEmpty);
  });
}
