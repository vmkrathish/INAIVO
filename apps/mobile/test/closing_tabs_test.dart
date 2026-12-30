import 'dart:io';

import 'package:flutter/foundation.dart' show Key, ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/closing_day.dart';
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

  testWidgets('the count shows what the records say: tick a match, or type cases and pieces and see the difference', (t) async {
    size(t, 390, 1400);
    final server = Server({'/closings': {'items': [], 'total': 0}, '/inventory/my-vehicles': <dynamic>[],
      '/closings/preview': {'vehicle': {'id': 'v1', 'vehicleName': 'Auto'}, 'today': null, 'products': [
        {'productId': 'p1', 'productName': 'Water 1L', 'piecesPerCase': 12}, {'productId': 'p2', 'productName': 'Water 2L', 'piecesPerCase': 9}]},
      '/inventory/my-stock': {'flow': [{'productId': 'p1', 'currentPieces': 120}, {'productId': 'p2', 'currentPieces': 20}]},
      'POST /closings': {'closingNumber': 'CLS-9'}});
    await t.pumpWidget(host(const ClosingScreen(), salesUser, server)); await t.pumpAndSettle();
    await t.tap(find.text('Count my vehicle')); await t.pumpAndSettle();
    expect(find.text('10 cases'), findsOneWidget); expect(find.text('2 cases + 2 pieces'), findsOneWidget);
    await t.tap(find.byKey(const Key('match-p1'))); await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('differs-p2'))); await t.tap(find.byKey(const Key('differs-p2'))); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('cases-p2')), '2'); await t.enterText(find.byKey(const Key('loose-p2')), '1'); await t.pumpAndSettle();
    expect(find.text('2 × 9 + 1 = 19 pieces'), findsOneWidget); expect(find.text('1 piece short'), findsOneWidget);
    await t.tap(find.text('Send count (2 of 2 filled)')); await t.pumpAndSettle();
    expect(server.posts('/closings').single.data, {'vehicleId': 'v1', 'lines': [{'productId': 'p1', 'actualPieces': 120}, {'productId': 'p2', 'actualPieces': 19}]});
    expect(t.takeException(), isNull);
  });
  testWidgets('past days are grouped by date, each with its own day sheet', (t) async {
    size(t, 390, 1400);
    const head = {'id': 'k1', 'closingDate': '2026-12-21', 'vehicleId': 'v1', 'vehicleName': 'Auto', 'salesmanName': 'Sara', 'status': 'REVIEWED', 'stage': 'CLOSED', 'varianceLines': 0};
    await t.pumpWidget(host(const ClosingScreen(), officeUser, Server({'/closings': {'items': [head, {...head, 'id': 'k2', 'closingDate': '2026-12-20'}], 'total': 2}})));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('closing-history'))); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('day-2026-12-21')), findsOneWidget); expect(find.byKey(const ValueKey('day-2026-12-20')), findsOneWidget);
    expect(find.text('View sheet'), findsNWidgets(2));
    expect(t.takeException(), isNull);
  });
  test('the day sheet builds as a PDF', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final bytes = await buildClosingDaySheet([
      (closing: {'vehicleName': 'Bisleri Auto', 'registrationNumber': 'TN52L1392', 'salesmanName': 'Gokul', 'closingNumber': 'CLS-20261229-00001', 'stage': 'AWAITING_ADMIN', 'reviewedByName': 'Office', 'notes': 'One bottle broke', 'items': [
        {'productName': 'Bisleri 1L', 'casePieces': 12, 'expectedPieces': 120, 'actualPieces': 120, 'variancePieces': 0},
        {'productName': 'Bovonto 500ml with a much longer product name', 'casePieces': 24, 'expectedPieces': 245, 'actualPieces': 218, 'variancePieces': -27},
        {'productName': 'Vibro 300ml', 'casePieces': 24, 'expectedPieces': 48, 'actualPieces': 50, 'variancePieces': 2}]},
        sales: {'totals': {'bills': 4, 'cash': '23317.00', 'upi': '6450.00', 'credit': '0.00', 'total': '29767.00'}})], '2026-12-29', agency: 'SRS Agencies');
    File('../../build/local_sheet_preview/closing-day.pdf')..createSync(recursive: true)..writeAsBytesSync(bytes);
    expect(bytes.length, greaterThan(1000));
  });
}

