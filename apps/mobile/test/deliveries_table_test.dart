import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/common.dart';
import 'package:inaivo/features/deliveries/delivery_screens.dart';

import 'package:inaivo/data/auth_repository.dart';
import 'role_parity_test.dart' show Server, host, size;

const _staff = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['delivery:review', 'delivery:read']);

/// Deliveries list: the web table (Delivery, Shop, Dispatch, Salesman, Delivered, Attempts, State) from tablet width, cards on a phone. MOCKED API.
Server _server() => Server({
  '/deliveries/counts': {'active': 1, 'review': 0, 'remindersOpen': 0},
  '/deliveries/order-reminders': {'items': <dynamic>[], 'total': 0},
  '/deliveries': {'total': 1, 'items': [{'id': 'd1', 'deliveryNumber': 'DLV-0001', 'invoiceNumber': 'SRS/001', 'shopName': 'Corner Store', 'dispatchNumber': null, 'status': 'PENDING', 'reviewRequired': false, 'salesmanName': 'Test Salesman',
    'deliveredPieces': 0, 'totalPieces': 48, 'attemptsUsed': 0, 'attemptLimit': 3}]},
});

void main() {
  testWidgets('1280 px: column header and a row with the web columns', (t) async {
    size(t, 1280, 1000);
    await t.pumpWidget(host(const DeliveriesScreen(), _staff, _server())); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(TableHead), findsOneWidget); expect(find.byType(RecordCard), findsNothing);
    for (final h in ['Delivery', 'Shop', 'Dispatch', 'Salesman', 'Delivered', 'Attempts', 'State']) { expect(find.descendant(of: find.byType(TableHead), matching: find.text(h)), findsOneWidget, reason: h); }
    expect(find.text('Waiting for a dispatch'), findsOneWidget); expect(find.text('0 pieces of 48 pieces'), findsOneWidget); expect(find.text('0 of 3'), findsOneWidget);
  });
  testWidgets('390 px keeps the phone cards', (t) async {
    size(t, 390, 1800);
    await t.pumpWidget(host(const DeliveriesScreen(), _staff, _server())); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(RecordCard), findsWidgets);
  });
}
