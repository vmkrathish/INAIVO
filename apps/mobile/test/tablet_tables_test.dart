import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/common.dart';
import 'package:inaivo/features/invoices/invoice_screens.dart';
import 'package:inaivo/features/orders/orders_screens.dart';

import 'package:inaivo/widgets/kit.dart' show StripCard;
import 'role_parity_test.dart' show Server, host, invoice, officeUser, size;

/// Invoices and Orders: cards on a phone, a column header with aligned rows from tablet width (the web table). MOCKED API, fictional shops.
Server _server() => Server({
  '/invoices': {'items': [invoice(), {...invoice(status: 'DRAFT'), 'id': 'i2', 'shopName': 'Annai Traders'}], 'total': 2, 'issuedTotal': '960.00'},
  '/orders': {'total': 1, 'items': [{'id': 'o1', 'orderNumber': 'ORD-0041', 'shopName': 'Corner Store', 'status': 'CONFIRMED', 'orderDate': '2026-11-28', 'grandTotal': '12480.00', 'lineCount': 6, 'pieces': 480, 'fulfilledPieces': 0, 'orderType': 'CUSTOMER'}]},
});

void main() {
  for (final w in [360.0, 768.0]) {
    testWidgets('Invoices at ${w.toInt()} px: one coloured card per bill, no overflow', (t) async {
      size(t, w, 1800);
      await t.pumpWidget(host(const InvoicesScreen(), officeUser, _server())); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(StripCard), findsNWidgets(2)); expect(find.byType(TableHead), findsNothing);
    });
  }
  testWidgets('Orders at 768 px: column header and one aligned row per record, no cards, no overflow', (t) async {
    size(t, 768, 1400);
    await t.pumpWidget(host(const OrdersScreen(), officeUser, _server())); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(TableHead), findsOneWidget); expect(find.byType(RecordCard), findsNothing);
    expect(find.byType(AdaptiveRow), findsWidgets);
    expect(find.text('Total'), findsOneWidget); expect(find.text('₹12,480.00'), findsWidgets);
  });
  for (final w in [360.0, 390.0]) {
    testWidgets('Orders at ${w.toInt()} px keeps the phone cards', (t) async {
      size(t, w, 1800);
      await t.pumpWidget(host(const OrdersScreen(), officeUser, _server())); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('order-card-o1')), findsWidgets);
      expect(find.text('Progress'), findsNothing);   // no column header on a phone
    });
  }
}
