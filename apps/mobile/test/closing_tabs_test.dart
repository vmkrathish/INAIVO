import 'package:flutter/foundation.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/returns_closing_screens.dart';

import 'role_parity_test.dart' show Server, host, officeUser, salesUser, size;

/// Daily closing tabs: a salesman has only "All" and "Sent back" (as the web); the reviewing roles keep their own set. MOCKED API.
Server _server() => Server({'/closings': {'items': [], 'total': 0}, '/closings/preview': {'items': <dynamic>[], 'today': '2026-12-01'}});

void main() {
  testWidgets('a salesman sees only All and Sent back', (t) async {
    size(t, 390, 1400);
    await t.pumpWidget(host(const ClosingScreen(), salesUser, _server())); await t.pumpAndSettle();
    expect(find.text('All'), findsOneWidget); expect(find.text('Sent back'), findsOneWidget);
    for (final gone in ['Submitted', 'Accepted', 'To check']) { expect(find.text(gone), findsNothing, reason: gone); }
  });
  testWidgets('office staff see All first, then To check / Accepted / Sent back', (t) async {
    size(t, 390, 1400);
    await t.pumpWidget(host(const ClosingScreen(), officeUser, _server())); await t.pumpAndSettle();
    for (final label in ['All', 'To check', 'Accepted', 'Sent back']) { expect(find.text(label), findsOneWidget, reason: label); }
    expect(find.text('Submitted'), findsNothing);
  });
  testWidgets('tapping a closing on a phone opens its details with no layout error, and Accept sends the review', (t) async {
    size(t, 360, 740);
    const head = {'id': 'k1', 'closingNumber': 'CLS-1', 'closingDate': '2026-12-21', 'vehicleName': 'Auto', 'registrationNumber': 'TN1', 'salesmanName': 'Sara', 'status': 'SUBMITTED', 'stage': 'AWAITING_REVIEW', 'varianceLines': 1, 'variancePieces': 5, 'submittedAt': '2026-12-21T10:00:00Z', 'reviewNote': null};
    final server = Server({'/line-sales': {'sales': <dynamic>[], 'products': <dynamic>[], 'totals': <String, dynamic>{}}, '/closings': {'items': [head], 'total': 1}, '/closings/k1': {...head, 'items': [
      {'productId': 'p1', 'productName': 'Water 1L', 'expectedPieces': 10, 'actualPieces': 15, 'variancePieces': 5, 'adjustmentNumber': null},
      {'productId': 'p2', 'productName': 'Water 2L', 'expectedPieces': 9, 'actualPieces': 9, 'variancePieces': 0, 'adjustmentNumber': null}]},
      'POST /closings/k1/review': {...head, 'status': 'REVIEWED'}});
    await t.pumpWidget(host(const ClosingScreen(), officeUser, server)); await t.pumpAndSettle();
    await t.tap(find.text('Auto')); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('5 extra'), findsOneWidget); expect(find.text('Correct'), findsOneWidget); expect(find.text('Should be'), findsNWidgets(2));
    await t.tap(find.text('Accept count')); await t.pumpAndSettle();
    expect(server.posts('/closings/k1/review').single.data, {'approve': true});
    expect(t.takeException(), isNull);
  });
  testWidgets('a salesman counts the vehicle in the pop-up on a phone and sends it', (t) async {
    size(t, 360, 740);
    final server = Server({'/closings': {'items': [], 'total': 0}, '/inventory/my-vehicles': <dynamic>[],
      '/closings/preview': {'vehicle': {'id': 'v1', 'vehicleName': 'Auto'}, 'today': null, 'products': [{'productId': 'p1', 'productName': 'Water 1L'}]},
      'POST /closings': {'closingNumber': 'CLS-9'}});
    await t.pumpWidget(host(const ClosingScreen(), salesUser, server)); await t.pumpAndSettle();
    await t.tap(find.text('Count my vehicle')); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.tap(find.text('Send count (0 of 1 filled)')); await t.pumpAndSettle();
    expect(find.textContaining('Type a number for every product'), findsOneWidget);
    await t.enterText(find.byKey(const Key('count-p1')), '12'); await t.pump();
    await t.tap(find.text('Send count (1 of 1 filled)')); await t.pumpAndSettle();
    expect(server.posts('/closings').single.data, {'vehicleId': 'v1', 'lines': [{'productId': 'p1', 'actualPieces': 12}]});
  });
}
