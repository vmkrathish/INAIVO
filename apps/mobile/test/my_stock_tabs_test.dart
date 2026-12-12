import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/ops_screens.dart';

import 'role_parity_test.dart' show Server, host, size;

/// Salesman "My stock" in the web page's three tabs. The test server stands in for the API.
const _salesman = AuthUser(id: '3', fullName: 'Sam', role: 'SALESMAN', phone: '3', permissions: ['stock:mine']);
final _stock = <String, dynamic>{
  'vehicle': {'vehicleName': 'Tempo 1', 'registrationNumber': 'TN 01 AB 1234'}, 'summary': {'products': 1, 'totalPieces': 40, 'low': 0, 'outOfStock': 0},
  'items': [{'productName': 'Tea 250g', 'totalPieces': 40, 'piecesPerCase': 10, 'reservedPieces': 0, 'availablePieces': 40}], 'flow': <dynamic>[],
};

void main() {
  testWidgets('Stock tab shows the vehicle stock; Movement history loads every movement from the server and shows signed changes', (t) async {
    size(t, 768, 2400);
    final server = Server({
      '/inventory/my-stock': _stock,
      '/inventory/my-stock/movements': {'total': 2, 'items': [
        {'id': 'm1', 'movementType': 'VEHICLE_LOAD_OUT', 'productName': 'Tea 250g', 'quantityDeltaPieces': 40, 'createdAt': '2026-11-20T05:00:00Z'},
        {'id': 'm2', 'movementType': 'INVOICE_ISSUED', 'productName': 'Tea 250g', 'quantityDeltaPieces': -6, 'createdAt': '2026-11-21T05:00:00Z'}]},
    });
    await t.pumpWidget(host(const MyStockScreen(), _salesman, server));
    await t.pumpAndSettle();
    expect(find.text('Stock on vehicle'), findsOneWidget);
    expect(server.calls.where((c) => c.path.contains('my-stock/movements')), isEmpty, reason: 'history is fetched only when its tab is opened');
    await t.tap(find.text('Movement history'));
    await t.pumpAndSettle();
    expect(find.text('+40'), findsOneWidget);
    expect(find.text('-6'), findsOneWidget);
    expect(find.text('Stock on vehicle'), findsNothing);
    expect(server.calls.where((c) => c.path == '/inventory/my-stock/movements').single.queryParameters['offset'], 0);
  });

  testWidgets('My bills lists only approved or fulfilled bills', (t) async {
    size(t, 768, 2400);
    Map<String, dynamic> bill(String id, String status, String no) => {'id': id, 'status': status, 'requestNumber': no, 'invoiceNumber': null, 'orderNumber': null, 'shopName': 'Corner Store', 'pieces': 12, 'updatedAt': '2026-11-21T05:00:00Z'};
    final server = Server({'/inventory/my-stock': _stock, '/bill-requests': {'total': 3, 'items': [bill('b1', 'APPROVED', 'BR-1'), bill('b2', 'DRAFT', 'BR-2'), bill('b3', 'FULFILLED', 'BR-3')]}});
    await t.pumpWidget(host(const MyStockScreen(), _salesman, server));
    await t.pumpAndSettle();
    await t.tap(find.text('My bills'));
    await t.pumpAndSettle();
    expect(find.text('BR-1'), findsOneWidget);
    expect(find.text('BR-3'), findsOneWidget);
    expect(find.text('BR-2'), findsNothing, reason: 'a draft is not a bill yet');
  });

  testWidgets('a movement history that fails to load shows an error with Try again, not an empty list', (t) async {
    size(t, 768, 2400);
    await t.pumpWidget(host(const MyStockScreen(), _salesman, Server({'/inventory/my-stock': _stock})));   // movements route: 404
    await t.pumpAndSettle();
    await t.tap(find.text('Movement history'));
    await t.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('No movements yet'), findsNothing);
  });
}
