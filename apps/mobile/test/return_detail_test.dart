import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/return_detail.dart';
import 'package:inaivo/features/orders/assigned_returns.dart';
import 'role_parity_test.dart';

Map<String, Object> detailRoutes(String reason) => {
  '/returns/r1': {'id': 'r1', 'returnNumber': 'RET-20261229-00001', 'status': 'REQUESTED', 'shopName': 'Hill Shop', 'orderNumber': 'ORD-1', 'requestedAt': '2026-12-29T15:35:00Z', 'reason': reason,
    'items': [{'id': 'x', 'productId': 'p1', 'productName': 'BisBeri 1L', 'productCode': 'BBR-1L', 'quantityPieces': 60, 'casePieces': 12, 'unitValue': '9.1667'}]},
  '/returns/inspectors': [{'id': 's1', 'fullName': 'Kumar', 'role': 'SALESMAN'}],
  '/inventory/vehicles': [{'id': 'v1', 'vehicleName': 'Van', 'registrationNumber': 'TN52L1392', 'active': true}],
};

Future<Server> open(WidgetTester t, String reason, {bool admin = false}) async {
  size(t, 420, 2600);
  final server = Server(detailRoutes(reason));
  await t.pumpWidget(host(Builder(builder: (c) => TextButton(onPressed: () => Navigator.of(c, rootNavigator: true).push(MaterialPageRoute<bool>(builder: (_) => const ReturnDetailPage(id: 'r1'))), child: const Text('open'))), admin ? adminUser : officeUser, server));
  await t.pumpAndSettle();
  await t.tap(find.text('open')); await t.pumpAndSettle();
  return server;
}

void main() {
  test('only extra quantity goes back to the godown', () {
    expect(acceptOutcome('Extra quantity'), 'RESTOCK');
    for (final r in ['Damaged', 'Leaking: 2 bottles', 'Expired', 'Wrong product']) { expect(acceptOutcome(r), 'DAMAGED'); }
    expect(acceptOutcome('wrong item'), isNull);
  });

  test('the return note builds', () async {
    final r = Map<String, dynamic>.from(detailRoutes('Expired')['/returns/r1'] as Map);
    expect((await buildReturnNote(r, {'displayName': 'SRS Agencies'})).length, greaterThan(500));
  });

  testWidgets('cases and value are clear; office cannot approve disposal but can reject with a reason', (t) async {
    final server = await open(t, 'Expired');
    expect(find.text('5 cases'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('return-value'))).data, contains('550'));
    expect(find.text('Goods go to'), findsNothing);
    await t.tap(find.byKey(const Key('decide-ACCEPT'))); await t.pumpAndSettle();
    expect(find.textContaining('Only an administrator can accept'), findsOneWidget);
    await t.tap(find.byKey(const Key('decide-REJECTED'))); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('decision-save'))); await t.pumpAndSettle();
    expect(server.posts('/resolve'), isEmpty);
    await t.enterText(find.byKey(const Key('decision-note')), 'Seal broken at shop');
    await t.tap(find.byKey(const Key('decision-save'))); await t.pumpAndSettle();
    expect(server.posts('/resolve').single.data, {'decisions': [{'itemId': 'x', 'outcome': 'REJECTED'}], 'note': 'Seal broken at shop'});
  });

  testWidgets('accepting extra quantity restocks, with no location to choose', (t) async {
    final server = await open(t, 'Extra quantity', admin: true);
    await t.tap(find.byKey(const Key('decide-ACCEPT'))); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('decision-save'))); await t.pumpAndSettle();
    expect(server.posts('/resolve').single.data, {'decisions': [{'itemId': 'x', 'outcome': 'RESTOCK'}]});
  });

  testWidgets('check first gives the return to a chosen person', (t) async {
    final server = await open(t, 'Expired');
    await t.tap(find.byKey(const Key('decide-PENDING_INSPECTION'))); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('decision-save'))); await t.pumpAndSettle();
    expect(server.posts('/assign'), isEmpty);
    await t.tap(find.byKey(const Key('inspector'))); await t.pumpAndSettle();
    await t.tap(find.text('Kumar · Salesman').last); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('decision-save'))); await t.pumpAndSettle();
    expect(server.posts('/assign').single.data, {'userId': 's1'});
  });

  testWidgets('the salesman replies on his return and sees no prices', (t) async {
    size(t, 420, 1400);
    final server = Server({});
    const r = {'id': 'r1', 'returnNumber': 'RET-1', 'status': 'APPROVED', 'shopName': 'Hill Shop', 'reason': 'Expired', 'items': [{'id': 'x', 'productId': 'p1', 'productName': 'BisBeri 1L', 'quantityPieces': 60, 'casePieces': 12}]};
    await t.pumpWidget(host(Builder(builder: (c) => TextButton(onPressed: () => Navigator.of(c, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const InspectReturnPage(r: r))), child: const Text('open'))), salesUser, server));
    await t.pumpAndSettle(); await t.tap(find.text('open')); await t.pumpAndSettle();
    expect(find.text('5 cases'), findsOneWidget);
    expect(find.textContaining('₹'), findsNothing);
    await t.tap(find.byKey(const Key('result-BAD')));
    await t.enterText(find.byKey(const Key('inspect-note')), 'Two cases leaking');
    await t.tap(find.byKey(const Key('inspect-send'))); await t.pumpAndSettle();
    expect(server.posts('/reply').single.data, {'result': 'BAD', 'note': 'Two cases leaking'});
  });
}
