import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/dashboard/customer_dashboard.dart';
import 'package:inaivo/features/orders/orders_screens.dart';

import 'role_parity_test.dart' show Server, customerUser, host, size;

Map<String, dynamic> product({String name = 'Bisleri 1L', bool priced = true, String availability = 'AVAILABLE'}) => {
  'productId': 'p1', 'productCode': 'BIS-1L', 'name': name, 'brand': 'Bisleri', 'priced': priced, 'availability': availability, 'casePieces': 12, 'caseLabel': 'Case',
  'units': [
    {'id': 'u-case', 'unitCode': 'CASE', 'displayName': 'Case', 'pieceQuantity': 12, 'unitPrice': priced ? '240.00' : null},
    {'id': 'u-piece', 'unitCode': 'PIECE', 'displayName': 'Piece', 'pieceQuantity': 1, 'unitPrice': priced ? '20.00' : null},
  ],
};

void main() {
  testWidgets('shows the pack size and converts cases + pieces with the product\'s own case quantity', (t) async {
    size(t, 420, 2000);
    final added = <List<(Map<String, dynamic>, int)>>[];
    await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: ProductTile(p: product(), onAdd: (p, parts) => added.add(parts)))), customerUser, Server({})));
    await t.pumpAndSettle();
    expect(find.text('Bisleri 1L – 12 Qty / Case'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, '2');
    await t.enterText(find.byType(TextField).last, '6');
    await t.pump();
    expect(find.textContaining('30 pieces in total'), findsOneWidget);
    await t.tap(find.text('Add'));
    await t.pump();
    expect(added.single.map((e) => (e.$1['unitCode'], e.$2)).toList(), [('CASE', 2), ('PIECE', 6)]);
  });

  testWidgets('Add is off for out of stock with the reason shown, but on for an unpriced available product', (t) async {
    size(t, 420, 2000);
    await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: Column(children: [
      ProductTile(p: product(name: 'Gone', availability: 'OUT_OF_STOCK'), onAdd: (_, __) {}),
      ProductTile(p: product(name: 'No price', priced: false), onAdd: (_, __) {}),
    ]))), customerUser, Server({})));
    await t.pumpAndSettle();
    expect(find.text('Out of stock'), findsWidgets);
    expect(find.text('Price to be confirmed by the agency'), findsOneWidget);
    final buttons = find.byType(FilledButton);
    expect(t.widget<FilledButton>(buttons.at(0)).onPressed, isNull);
    await t.enterText(find.byType(TextField).at(2), '1');   // the unpriced product's case box
    await t.pump();
    expect(t.widget<FilledButton>(buttons.at(1)).onPressed, isNotNull);
  });

  testWidgets('customer dashboard shows the outstanding balance, invoices and the period switch', (t) async {
    size(t, 420, 3000);
    final dash = {
      'balance': {'outstanding': '365.00', 'totalBilled': '1000.00', 'paid': '635.00', 'openInvoiceCount': 1, 'overdueTracked': false,
        'openInvoices': [{'id': 'i1', 'invoiceNumber': 'SRS/001', 'invoiceDate': '2026-11-10', 'total': '1000.00', 'paid': '635.00', 'balance': '365.00'}]},
      'analytics': {'period': '7d', 'from': '2026-11-10', 'to': '2026-11-16',
        'totals': {'invoicedSales': '1000.00', 'invoiceCount': 1, 'ordersPlaced': 2, 'ordersPlacedValue': '1200.00', 'ordersConfirmed': 1, 'ordersDelivered': 1, 'ordersCancelled': 1},
        'trend': [{'label': 'Mon', 'from': '2026-11-10', 'to': '2026-11-10', 'invoiced': '1000.00', 'ordered': '1200.00', 'orders': 2}],
        'contributionSource': 'INVOICED', 'byCategory': [{'name': 'Water', 'amount': '1000.00'}], 'topProducts': [{'name': 'Bisleri 1L', 'amount': '1000.00', 'pieces': 12}]},
      'generatedAt': '2026-11-16T10:00:00Z',
    };
    await t.pumpWidget(host(const CustomerDashboardScreen(), customerUser, Server({'/customer/dashboard?period=7d': dash})));
    await t.pumpAndSettle();
    expect(find.text('₹365.00'), findsWidgets);
    expect(find.text('OUTSTANDING BALANCE'), findsOneWidget);
    expect(find.text('SRS/001'), findsOneWidget);
    expect(find.text('Last 4 weeks'), findsOneWidget);
    expect(find.text('Water'), findsWidgets);
    expect(find.text('1 cancelled (not counted)'), findsOneWidget);
  });
}
