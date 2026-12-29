import 'package:flutter_test/flutter_test.dart';

import 'create_bill_common_test.dart' show BillServer;
import 'place_order_for_customer_test.dart' show officeWithCreate, routedHost;
import 'role_parity_test.dart' show size;

/// Payment is its own, read-only state beside the order status: the label comes from the server's derived paymentStatus, and a field sale (no customer invoice cycle) shows none.
Map<String, dynamic> row(String id, String pay, {String type = 'CUSTOMER_ORDER'}) => {'id': id, 'orderNumber': 'ORD-$id', 'orderType': type, 'status': 'INVOICED', 'shopName': 'Hill Shop', 'orderDate': '2026-12-16T05:00:00Z',
  'lineCount': 1, 'pieces': 24, 'fulfilledPieces': 0, 'invoiceNumber': 'INV-1', 'grandTotal': '1000.00', 'paymentStatus': pay};

void main() {
  testWidgets('the Orders list stays short: order status only, payment is shown inside the order', (t) async {
    final s = BillServer();
    s.routes['/orders'] = {'items': [row('1', 'NOT_INVOICED'), row('2', 'UNPAID')], 'total': 2};
    size(t, 1000, 2400);
    await t.pumpWidget(routedHost(officeWithCreate, s, start: '/orders')); await t.pumpAndSettle();
    expect(find.text('ORD-1'), findsOneWidget); expect(find.text('INV-1'), findsNWidgets(2));
    expect(find.textContaining('Payment:'), findsNothing);
    expect(s.calls.where((c) => c.method != 'GET' && c.path.contains('payment')), isEmpty);   // read-only: no payment request of any kind
  });
}
