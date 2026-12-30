import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/dashboard/customer_dashboard.dart';
import 'package:inaivo/features/orders/order_workspace.dart';

import 'role_parity_test.dart' show Server, customerUser, host, size;

Map<String, dynamic> product({String name = 'Bisleri 1L', bool priced = true, String availability = 'AVAILABLE'}) => {
  'productId': 'p1', 'productCode': 'BIS-1L', 'name': name, 'brand': 'Bisleri', 'priced': priced, 'availability': availability, 'casePieces': 12, 'caseLabel': 'Case',
  'units': [
    {'id': 'u-case', 'unitCode': 'CASE', 'displayName': 'Case', 'pieceQuantity': 12, 'unitPrice': priced ? '240.00' : null},
    {'id': 'u-piece', 'unitCode': 'PIECE', 'displayName': 'Piece', 'pieceQuantity': 1, 'unitPrice': priced ? '20.00' : null},
  ],
};

void main() {
  testWidgets('a product card shows the pack size and the approved case price; Select needs no quantity', (t) async {
    size(t, 420, 2000);
    var taps = 0;
    await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: ProductPickCard(p: product(), selected: false, onToggle: () => taps++))), customerUser, Server({})));
    await t.pumpAndSettle();
    expect(find.text('Bisleri 1L'), findsOneWidget);
    expect(find.text('Per case'), findsOneWidget); expect(find.text('12 pieces'), findsOneWidget);
    expect(find.text('Case price'), findsOneWidget); expect(find.text('₹240.00 / case'), findsOneWidget);
    expect(find.text('BIS-1L'), findsOneWidget); expect(find.text('Bisleri'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);       // no quantity is asked for at the selection step
    await t.tap(find.byKey(const Key('select-p1')));
    expect(taps, 1);
  });

  testWidgets('Select is off for an out-of-stock product but on for an unpriced available one, which says its price is to be confirmed', (t) async {
    size(t, 420, 2000);
    await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: Column(children: [
      ProductPickCard(p: product(name: 'Gone', availability: 'OUT_OF_STOCK'), selected: false, onToggle: () {}),
      ProductPickCard(p: {...product(name: 'No price', priced: false), 'productId': 'p2'}, selected: false, onToggle: () {}),
    ]))), customerUser, Server({})));
    await t.pumpAndSettle();
    expect(find.text('Out of stock'), findsWidgets);
    expect(find.text('Price to be confirmed'), findsOneWidget);
    expect(t.widget<OutlinedButton>(find.byKey(const Key('select-p1'))).onPressed, isNull);
    expect(t.widget<OutlinedButton>(find.byKey(const Key('select-p2'))).onPressed, isNotNull);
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
