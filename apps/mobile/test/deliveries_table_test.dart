import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/widgets/kit.dart' show FactGrid, StripCard;
import 'package:inaivo/features/deliveries/delivery_screens.dart';

import 'package:inaivo/data/auth_repository.dart';
import 'role_parity_test.dart' show Server, host, size;

const _staff = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['delivery:review', 'delivery:read']);

/// Deliveries list: one card per delivery with the facts labelled, at every width. MOCKED API.
Server _server() => Server({
  '/deliveries/counts': {'active': 1, 'review': 0, 'remindersOpen': 0},
  '/deliveries/order-reminders': {'items': <dynamic>[], 'total': 0},
  '/deliveries': {'total': 1, 'items': [{'id': 'd1', 'deliveryNumber': 'DLV-0001', 'invoiceNumber': 'SRS/001', 'shopName': 'Corner Store', 'dispatchNumber': null, 'status': 'PENDING', 'reviewRequired': false, 'salesmanName': 'Test Salesman',
    'deliveredPieces': 0, 'totalPieces': 48, 'attemptsUsed': 0, 'attemptLimit': 3}]},
});

void main() {
  for (final w in [1280.0, 390.0, 320.0]) {
    testWidgets('$w px: one card per delivery with labelled facts, no overflow', (t) async {
      size(t, w, 1800);
      await t.pumpWidget(host(const DeliveriesScreen(), _staff, _server())); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(StripCard), findsOneWidget);
      for (final h in ['Dispatch', 'Salesman', 'Delivered', 'Attempts', 'Invoice amount', 'Payment']) { expect(find.descendant(of: find.byType(FactGrid), matching: find.text(h)), findsOneWidget, reason: h); }
      expect(find.text('Waiting for a dispatch'), findsOneWidget); expect(find.text('0 pieces of 48 pieces'), findsOneWidget); expect(find.text('0 of 3'), findsOneWidget);
    });
  }
}
