import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/dashboard/role_dashboards.dart';

import 'role_parity_test.dart' show Server, officeUser, salesUser, host, size;

/// The web office dashboard opens with notifications and the "Record stock inward" / "Load a vehicle" actions; the salesman's "My day" always offers
/// "New bill request" / "Customer requests" (also with no vehicle assigned). Flutter matches.
Server _server() => Server({
  '/notifications': {'unread': 1, 'items': [{'id': 'n1', 'title': 'Delivery still pending', 'body': 'DLV-1 has not been delivered yet.', 'readAt': null, 'createdAt': '2026-12-03T08:00:00Z'}]},
  '/requests/counts': {'billRequestsAwaiting': 0, 'customerRequestsPending': 0},
  '/inventory/stock': {'items': <dynamic>[], 'summary': {'totalPieces': 0, 'low': 0, 'outOfStock': 0}},
  '/inventory/inwards': {'items': <dynamic>[], 'total': 0},
  '/bill-requests': {'items': <dynamic>[], 'total': 0},
  '/customer-requests': {'items': <dynamic>[], 'total': 0},
  '/inventory/my-stock': {'flow': <dynamic>[], 'vehicle': null},
  '/sales/dashboard': <String, dynamic>{},
});

void main() {
  for (final w in [390.0, 1024.0]) {
    testWidgets('office dashboard at ${w.toInt()}: notifications and header actions, no overflow', (t) async {
      size(t, w);
      await t.pumpWidget(host(const OfficeDashboard(), officeUser, _server())); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.textContaining('Notifications'), findsOneWidget);
      expect(find.text('Delivery still pending'), findsOneWidget);
      expect(find.text('Record stock inward'), findsOneWidget);
      expect(find.text('Load a vehicle'), findsOneWidget);
    });
    testWidgets('salesman dashboard at ${w.toInt()}: header actions with no vehicle assigned, no overflow', (t) async {
      size(t, w);
      await t.pumpWidget(host(const SalesmanDashboard(), salesUser, _server())); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('New bill request'), findsOneWidget);
      expect(find.text('Customer requests'), findsWidgets);
      expect(find.textContaining('Notifications'), findsNothing);   // the web salesman dashboard has none
    });
  }
}
