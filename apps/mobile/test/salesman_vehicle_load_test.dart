import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/ops_screens.dart';
import 'package:inaivo/features/payments/payment_screens.dart';

import 'role_parity_test.dart' show Server, host, size;

const _sam = AuthUser(id: '3', fullName: 'Sam', role: 'SALESMAN', phone: '3', permissions: ['stock:mine', 'delivery:read', 'delivery:record', 'dispatch:read', 'payment:read', 'payment:collect']);
final _myStock = <String, dynamic>{
  'vehicle': {'id': 'v1', 'vehicleName': 'Tata Ace', 'registrationNumber': 'TN 1'}, 'summary': {'totalPieces': 0}, 'items': <dynamic>[], 'flow': <dynamic>[],
};
Map<String, dynamic> _shop(String id, String name, String state, int pieces) => {
  'invoiceId': id, 'invoiceNumber': 'SRS/$id', 'shopName': name, 'total': '100.00', 'deliveryStatus': state,
  'items': [{'productId': 'p1', 'name': 'Water 1L', 'pieces': pieces, 'piecesPerCase': 12}], 'complementaryItems': <dynamic>[],
};

void main() {
  testWidgets('bills on the vehicle are added up in cases and pieces, and a delivered bill lowers what is left', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const MyStockScreen(), _sam, Server({
      '/inventory/my-stock': _myStock,
      '/dispatches': {'items': [{'id': 'd1', 'vehicleId': 'v1', 'status': 'OUT_FOR_DELIVERY', 'dispatchNumber': 'DSP-1'}, {'id': 'd2', 'vehicleId': 'other', 'status': 'OUT_FOR_DELIVERY'}]},
      '/dispatches/d1': {'dispatchNumber': 'DSP-1', 'salesmanName': 'Sam', 'report': {'shops': [_shop('1', 'Anbu Stores', 'DELIVERED', 27), _shop('2', 'Bala Mart', 'OUT_FOR_DELIVERY', 14)]}},
      '/deliveries': {'items': [{'id': 'x2', 'invoiceId': '2', 'status': 'OUT_FOR_DELIVERY', 'deliveredPieces': 0, 'returnedPieces': 0, 'outstandingPieces': 14}]},
    })));
    await t.pumpAndSettle();
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('Water 1L'), findsOneWidget);
    expect(find.text('3 cases'), findsOneWidget); // loaded 41 = 3 cases + 5 pieces
    expect(find.text('5 pieces'), findsOneWidget);
    expect(find.text('2 cases'), findsOneWidget); // delivered 27 = 2 cases + 3 pieces
    expect(find.text('3 pieces'), findsOneWidget);
    expect(find.text('1 case'), findsOneWidget); // left 14 = 1 case + 2 pieces
    expect(find.text('2 pieces'), findsOneWidget);
    expect(find.text('Anbu Stores'), findsOneWidget);
    expect(find.text('Bala Mart'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('salesman payments open on today, with pending money in its own column', (t) async {
    size(t, 420, 2400);
    final server = Server({
      '/payments/daily': {'totals': {'cash': '300.00', 'upi': '200.00', 'other': '0.00', 'total': '500.00', 'waiting': '500.00'},
        'collectors': [{'name': 'Sam', 'payments': [{'shopName': 'Anbu Stores', 'amount': '300.00', 'method': 'CASH', 'invoiceNumber': 'SRS/1', 'status': 'PENDING'}]}]},
      '/deliveries': {'items': [{'id': 'x1', 'shopName': 'Bala Mart', 'invoiceNumber': 'SRS/2', 'invoiceTotal': '1000.00', 'paidTotal': '0.00', 'collectedPending': '400.00'}]},
    });
    await t.pumpWidget(host(const PaymentsScreen(), _sam, server));
    await t.pumpAndSettle();
    expect(find.textContaining('Collected today'), findsOneWidget);
    expect(find.textContaining('Still pending'), findsOneWidget);
    for (final x in ['Bala Mart', 'SRS/2', 'Paid ₹400.00', '₹600.00', 'Anbu Stores', 'Not checked yet']) { expect(find.text(x), findsOneWidget, reason: x); }
    expect(find.text('Still pending: ₹600.00'), findsOneWidget);
    expect(server.calls.where((c) => c.path == '/payments'), isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('my sales shows bill, collected and pending apart on a narrow phone', (t) async {
    size(t, 360, 2000);
    await t.pumpWidget(host(const MyStockScreen(), _sam, Server({
      '/inventory/my-stock': _myStock, '/dispatches': {'items': <dynamic>[]}, '/sales': {'items': <dynamic>[], 'total': 0},
      '/deliveries': {'items': [{'id': 'x1', 'shopName': 'A rather long shop name that has to wrap on a phone', 'invoiceNumber': 'SRS-26-12-2026-004', 'invoiceTotal': '123560.00', 'paidTotal': '500.00', 'collectedPending': '0.00', 'deliveredAt': '2026-12-26T17:57:00Z'}], 'total': 1},
    })));
    await t.pumpAndSettle();
    await t.tap(find.text('My sales').first); await t.pumpAndSettle();
    for (final word in ['Bill', 'Collected', 'Pending', 'Part paid', '₹1,23,560.00', '₹500.00', '₹1,23,060.00']) { expect(find.text(word), findsOneWidget, reason: word); }
    expect(t.takeException(), isNull);
  });
}
