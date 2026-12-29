import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/stock_screens.dart';

import 'role_parity_test.dart' show Server, host, size;

const admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['inventory:read', 'inventory:approve']);
final items = [
  for (var k = 0; k < 12; k++) {'productId': 'p$k', 'productName': 'A rather long product name number $k 1L', 'productCode': 'C$k', 'piecesPerCase': 12, 'totalPieces': k == 0 ? 12006 : 12000, 'unitCost': '0'},
];
Server server(String status) => Server({
  '/inventory/inwards/i1': {'id': 'i1', 'inwardNumber': 'GRN-2612-00001', 'inwardDate': '2026-12-29', 'godown': 'Main Godown', 'status': status, 'submittedByName': 'Rathish', 'items': items},
  '/products': [for (var k = 0; k < 12; k++) {'id': 'p$k', 'manufacturer': k < 6 ? 'Alpha Waters International Private Limited' : 'Beta Foods'}],
  '/inventory/inwards': {'items': [{'id': 'i1', 'inwardNumber': 'GRN-2612-00001', 'inwardDate': '2026-12-29', 'status': status, 'itemCount': 55, 'cases': 55000, 'loosePieces': 0, 'totalPieces': 800000, 'submittedByName': 'Rathish'}], 'total': 1},
});

void main() {
  for (final w in [320.0, 390.0]) {
    for (final status in ['PENDING', 'APPROVED', 'REJECTED']) {
      testWidgets('inward page and list fit at $w px when $status', (t) async {
        size(t, w, 3200);
        await t.pumpWidget(host(const InwardDetailScreen(id: 'i1'), admin, server(status)));
        await t.pumpAndSettle();
        expect(find.text('Beta Foods'), findsOneWidget);
        expect(find.text('1000 cases + 6 pcs'), findsOneWidget);
        expect(find.textContaining('12,006'), findsNothing);
        expect(find.text('Approve'), status == 'PENDING' ? findsOneWidget : findsNothing);
        await t.tap(find.text('Beta Foods'));
        await t.pumpAndSettle();
        expect(find.textContaining('number 11 '), findsNothing);
        await t.enterText(find.byType(TextField), 'number 11');
        await t.pump(const Duration(seconds: 1));
        await t.pumpAndSettle();
        expect(find.textContaining('number 11 '), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(host(const InwardsScreen(), admin, server(status)));
        await t.pumpAndSettle();
        expect(find.text('55 products'), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  }
}
