import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/inventory/ops_screens.dart';
import 'package:inaivo/features/payments/day_report.dart';

import 'role_parity_test.dart';

Map<String, dynamic> _move(String type, String location, int d, {String ref = 'r1'}) => {'id': '$type$location', 'productId': 'p1', 'productName': 'Cola 600ml', 'movementType': type,
  'location': location, 'quantityDeltaPieces': d, 'casePieces': 24, 'createdAt': '2026-12-29T10:00:00Z', 'createdByName': 'Ravi', 'referenceId': ref};

void main() {
  modes();
  test('the two halves of a load become one row with both places', () {
    final rows = mergeMovements([_move('VEHICLE_LOAD_IN', 'Tempo 1', 48), _move('VEHICLE_LOAD_OUT', 'Godown', -48), _move('INWARD_APPROVED', 'Godown', 240, ref: 'r2')]);
    expect(rows.length, 2);
    expect([rows.first['from'], rows.first['to']], ['Godown', 'Tempo 1']);
  });

  testWidgets('movements: type chips and product search', (t) async {
    size(t, 390, 1600);
    await t.pumpWidget(host(const MovementsScreen(), adminUser, Server({'/inventory/movements': {'items': [_move('DAMAGE_WRITE_OFF', 'Godown', -6)], 'total': 1}})));
    await t.pumpAndSettle();
    expect(find.text('Cola 600ml'), findsOneWidget);
    expect(find.byKey(const Key('move-DAMAGE_WRITE_OFF')), findsOneWidget);
    await t.enterText(find.byKey(const Key('move-search')), 'soap'); await t.pumpAndSettle();
    expect(find.text('Cola 600ml'), findsNothing);
    expect(find.text('No product matches your search.'), findsOneWidget);
  });

  testWidgets('approval needs the tick', (t) async {
    size(t, 390, 1600);
    final server = Server({'/inventory/adjustments': {'items': [{'id': 'a1', 'adjustmentNumber': 'ADJ-1', 'kind': 'DAMAGE', 'status': 'PENDING', 'productId': 'p1', 'productName': 'Cola 600ml', 'location': 'Godown', 'cases': 1, 'loosePieces': 0, 'quantityPieces': 24, 'reason': 'Broken in transport'}], 'total': 1}});
    await t.pumpWidget(host(const AdjustmentsScreen(), adminUser, server)); await t.pumpAndSettle();
    await t.tap(find.text('Check & approve')); await t.pumpAndSettle();
    final approve = find.byKey(const Key('adj-approve'));
    expect(t.widget<FilledButton>(approve).onPressed, isNull);
    await t.tap(find.byKey(const Key('adj-checked'))); await t.pump();
    await t.tap(approve); await t.pumpAndSettle();
    expect(server.posts('/inventory/adjustments/a1/decision'), hasLength(1));
  });

  testWidgets('a new request cannot be sent until place, product, quantity and reason are given', (t) async {
    size(t, 390, 2600);
    final server = Server({'/inventory/locations': [{'id': 'g', 'name': 'Godown', 'locationType': 'GODOWN', 'active': true}, {'id': 'v', 'name': 'Vehicle TN1', 'locationType': 'VEHICLE', 'active': true}]});
    await t.pumpWidget(host(const AdjustmentForm(), adminUser, server)); await t.pumpAndSettle();
    expect(find.text('Stock of Godown'), findsOneWidget);
    expect(find.textContaining('Vehicle'), findsNothing);
    expect(t.widget<FilledButton>(find.byKey(const Key('adj-submit'))).onPressed, isNull);
    expect(find.text('Choose the product.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
// How a shop paid, as printed on the daily collection report.
void modes() {
  test('mode words', () {
    expect(modeWords({'cash': '100', 'upi': '0', 'other': '0'}), 'Cash');
    expect(modeWords({'cash': '5', 'upi': '7'}), 'Cash+UPI');
    expect(modeWords({}), '-');
  });
}
