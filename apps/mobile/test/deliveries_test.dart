import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/common/common.dart' show ChoiceRow;
import 'package:inaivo/features/deliveries/delivery_screens.dart';

import 'role_parity_test.dart' show Server, host, size;

const office = AuthUser(id: 'o1', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['delivery:read', 'delivery:record', 'delivery:review', 'dispatch:read']);
const salesman = AuthUser(id: 's1', fullName: 'Ravi', role: 'SALESMAN', phone: '3', permissions: ['delivery:read', 'delivery:record', 'dispatch:read']);

Map<String, dynamic> dl({String status = 'OUT_FOR_DELIVERY', int used = 0, bool review = false, String? closedAt, bool onDispatch = true, List<Map<String, dynamic>> attempts = const [], List<Map<String, dynamic>> reminders = const [],
    int delivered = 0, int outstanding = 24}) => {
  'id': 'd1', 'deliveryNumber': 'DLV-000001', 'status': status, 'attemptsUsed': used, 'attemptLimit': 3, 'reviewRequired': review, 'closedAt': closedAt, 'reviewNote': null,
  'invoiceId': 'i1', 'invoiceNumber': 'SRS/001', 'customerId': 'c1', 'shopName': 'Corner Store', 'address': '1 Main Road', 'phone': '9000000001', 'dispatchId': 'x1', 'dispatchInvoiceId': onDispatch ? 'x2' : null,
  'dispatchNumber': 'DSP-1', 'registrationNumber': 'TN01AB1234', 'salesmanId': 's1', 'salesmanName': 'Ravi', 'totalPieces': 24, 'deliveredPieces': delivered, 'returnedPieces': 0, 'outstandingPieces': outstanding,
  'items': [{'id': 'it1', 'productId': 'p1', 'name': 'Biscuit', 'quantityPieces': 24, 'deliveredQuantityPieces': delivered, 'returnedQuantityPieces': 0, 'outstandingPieces': outstanding}],
  'attempts': attempts, 'events': [{'event': 'CREATED', 'createdAt': '2026-12-01T05:00:00Z', 'byName': 'Office'}], 'reminders': reminders,
};
Server srv(Map<String, dynamic> d, {Map<String, Object>? extra}) => Server({
  'GET /deliveries/d1': d, 'GET /deliveries/counts': {'active': 3, 'review': 1, 'delivered': 2, 'total': 6, 'remindersOpen': 1},
  'GET /deliveries': {'items': [d], 'total': 1}, ...?extra,
});

void main() {
  testWidgets('staff list: review tab with count, review banner and reminder check', (t) async {
    size(t, 420, 3000); final s = srv(dl(review: true, status: 'FAILED', used: 3));
    await t.pumpWidget(host(const DeliveriesScreen(), office, s)); await t.pumpAndSettle();
    expect(find.text('Needs review (1)'), findsOneWidget); expect(find.textContaining('used every attempt'), findsOneWidget); expect(find.text('Run reminder check'), findsOneWidget);
    expect(find.text('Needs review'), findsOneWidget);   // the chip on the exhausted delivery
    expect(s.calls.firstWhere((c) => c.path == '/deliveries').queryParameters['stage'], 'active');
    await t.tap(find.text('Needs review (1)')); await t.pumpAndSettle();
    expect(s.calls.where((c) => c.path == '/deliveries').any((c) => c.queryParameters['stage'] == 'review'), isTrue);
    await t.tap(find.text('Run reminder check')); await t.pumpAndSettle();
    expect(s.posts('/deliveries/reminders/run'), hasLength(1));
  });
  testWidgets('salesman list: My deliveries, no review tab, no reminder button, no salesman line', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const DeliveriesScreen(), salesman, srv(dl()))); await t.pumpAndSettle();
    expect(find.text('My deliveries'), findsWidgets); expect(find.textContaining('Needs review'), findsNothing); expect(find.text('Run reminder check'), findsNothing);
    expect(find.textContaining('Salesman Ravi'), findsNothing); expect(find.textContaining('0 pieces delivered of 24 pieces'), findsOneWidget); expect(find.byType(ChoiceRow), findsOneWidget);
  });
  testWidgets('empty list explains itself', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const DeliveriesScreen(), office, srv(dl(), extra: {'GET /deliveries': {'items': [], 'total': 0}, 'GET /deliveries/counts': {'active': 0, 'review': 0, 'delivered': 0, 'total': 0, 'remindersOpen': 0}}))); await t.pumpAndSettle();
    expect(find.text('No deliveries yet.'), findsOneWidget); expect(find.textContaining('are created when invoices'), findsOneWidget);
  });
  testWidgets('a tab with no results while deliveries exist says no deliveries match the selected filters', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const DeliveriesScreen(), office, srv(dl(), extra: {'GET /deliveries': {'items': [], 'total': 0}}))); await t.pumpAndSettle();   // counts say 6 exist
    expect(find.text('No deliveries match the selected filters.'), findsOneWidget); expect(find.text('No deliveries yet.'), findsNothing);
  });
  testWidgets('a search with no results says no deliveries match your search', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const DeliveriesScreen(), office, srv(dl(), extra: {'GET /deliveries': {'items': [], 'total': 0}}))); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'zzzz-nothing'); await t.pump(const Duration(seconds: 1)); await t.pumpAndSettle();
    expect(find.text('No deliveries match your search.'), findsOneWidget); expect(find.text('No deliveries yet.'), findsNothing); expect(find.textContaining('are created when invoices'), findsNothing);
  });
  testWidgets('delivered in full posts one attempt with an idempotency key', (t) async {
    size(t, 420, 3000); final s = srv(dl());
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), salesman, s)); await t.pumpAndSettle();
    await t.tap(find.text('Record outcome')); await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Record outcome').last); await t.pumpAndSettle();
    final p = s.posts('/deliveries/d1/attempts').toList(); expect(p, hasLength(1));
    expect(p.first.data, {'outcome': 'DELIVERED', 'lines': []}); expect((p.first.headers['Idempotency-Key'] as String).length, greaterThan(8));
  });
  testWidgets('not delivered needs a reason first', (t) async {
    size(t, 420, 3000); final s = srv(dl());
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), salesman, s)); await t.pumpAndSettle();
    await t.tap(find.text('Record outcome')); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('outcome'))); await t.pumpAndSettle(); await t.tap(find.text('Not delivered').last); await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Record outcome').last).onPressed, isNull);
    await t.enterText(find.byKey(const Key('reason')), 'shop closed'); await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Record outcome').last); await t.pumpAndSettle();
    expect(s.posts('/deliveries/d1/attempts').first.data, {'outcome': 'FAILED', 'reason': 'shop closed', 'lines': []});
  });
  testWidgets('partly delivered sends per-line quantities and refuses more than outstanding', (t) async {
    size(t, 420, 3000); final s = srv(dl());
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), salesman, s)); await t.pumpAndSettle();
    await t.tap(find.text('Record outcome')); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('outcome'))); await t.pumpAndSettle(); await t.tap(find.text('Partly delivered').last); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('reason')), 'took less'); await t.pump();
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Record outcome').last).onPressed, isNull);
    await t.enterText(find.byKey(const Key('delivered-it1')), '30'); await t.pump();
    expect(find.textContaining('more than the quantity still to deliver'), findsOneWidget);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Record outcome').last).onPressed, isNull);
    await t.enterText(find.byKey(const Key('delivered-it1')), '20'); await t.enterText(find.byKey(const Key('returned-it1')), '4'); await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Record outcome').last); await t.pumpAndSettle();
    expect(s.posts('/deliveries/d1/attempts').first.data, {'outcome': 'PARTIAL', 'reason': 'took less', 'lines': [{'itemId': 'it1', 'delivered': 20, 'returned': 4}]});
  });
  testWidgets('earlier attempts and progress are shown for a partly delivered stop', (t) async {
    size(t, 420, 4000);
    final d = dl(status: 'PARTIALLY_DELIVERED', used: 1, delivered: 9, outstanding: 15, attempts: [{'id': 'a1', 'attemptNo': 1, 'outcome': 'PARTIAL', 'reason': 'took less', 'recordedAt': '2026-12-01T06:00:00Z',
      'dispatchNumber': 'DSP-1', 'recordedByName': 'Ravi', 'lines': [{'itemId': 'it1', 'deliveredPieces': 9, 'returnedPieces': 0, 'stockPosted': false}]}]);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), salesman, srv(d))); await t.pumpAndSettle();
    expect(find.byKey(const Key('attempt-1')), findsOneWidget); expect(find.textContaining('Attempt 1 · Partly delivered'), findsOneWidget); expect(find.text('Biscuit: 9 delivered'), findsOneWidget);
    expect(find.text('15 pieces'), findsOneWidget);
  });
  testWidgets('after the last attempt a salesman cannot record; the office decides with a note', (t) async {
    size(t, 420, 4000); final d = dl(status: 'FAILED', used: 3, review: true);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), salesman, srv(d))); await t.pumpAndSettle();
    expect(find.textContaining('All 3 attempts were used'), findsOneWidget); expect(find.text('Record outcome'), findsNothing); expect(find.text('Allow another attempt'), findsNothing); expect(find.text('Close delivery'), findsNothing);
    final s = srv(d);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), office, s)); await t.pumpAndSettle();
    expect(find.text('Record outcome'), findsNothing);
    await t.tap(find.text('Allow another attempt')); await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Allow another attempt').last).onPressed, isNull);
    await t.enterText(find.byType(TextField), 'customer called'); await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Allow another attempt').last); await t.pumpAndSettle();
    expect(s.posts('/deliveries/d1/review').first.data, {'decision': 'RETRY', 'note': 'customer called'});
  });
  testWidgets('staff acknowledge an open reminder; a salesman has no reminder controls', (t) async {
    size(t, 420, 4000); final d = dl(reminders: [{'sequence': 1, 'reminderType': 'FIRST_DAY', 'status': 'SENT', 'sentAt': '2026-12-02T04:30:00Z'}]);
    final s = srv(d);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), office, s)); await t.pumpAndSettle();
    await t.tap(find.text('Acknowledge reminder')); await t.pumpAndSettle();
    expect(s.posts('/deliveries/d1/reminders/acknowledge'), hasLength(1));
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), salesman, srv(d))); await t.pumpAndSettle();
    expect(find.text('Acknowledge reminder'), findsNothing); expect(find.text('Reminders'), findsNothing);
  });
  testWidgets('a delivery waiting for a dispatch cannot be recorded', (t) async {
    size(t, 420, 4000);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), salesman, srv(dl(status: 'FAILED', used: 1, onDispatch: false)))); await t.pumpAndSettle();
    expect(find.textContaining('waiting for its next dispatch'), findsOneWidget); expect(find.text('Record outcome'), findsNothing);
  });
  testWidgets('closed as not delivered is its own outcome, not returned', (t) async {
    size(t, 420, 4000); final d = dl(status: 'FAILED', used: 3, closedAt: '2026-12-02T05:00:00Z', outstanding: 0)..['closureKind'] = 'CLOSED_UNDELIVERED'..['closedUndeliveredPieces'] = 24..['reviewNote'] = 'shop shut for good';
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), office, srv(d))); await t.pumpAndSettle();
    expect(find.text('Closed - not delivered'), findsOneWidget);
    expect(find.textContaining('Nothing is recorded as returned'), findsOneWidget);
    expect(find.text('Closed, not delivered'), findsOneWidget);
    expect(find.text('Returned at the door'), findsOneWidget);
    expect(find.text('Record outcome'), findsNothing);
  });
  testWidgets('an order not yet fulfilled blocks delivered quantities but not a failed attempt', (t) async {
    size(t, 420, 4000); final d = dl()..['fulfilmentBlocked'] = true;
    (d['items'] as List)[0]['deliverablePieces'] = 0;
    final s = srv(d);
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), salesman, s)); await t.pumpAndSettle();
    expect(find.textContaining('has not released this order'), findsOneWidget);
    await t.tap(find.text('Record outcome')); await t.pumpAndSettle();
    expect(find.textContaining('has not fulfilled this order yet'), findsOneWidget);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Record outcome').last).onPressed, isNull);
  });
  testWidgets('staff see confirmed orders waiting for a dispatch and acknowledge the reminder; a salesman never asks', (t) async {
    size(t, 420, 4000);
    final rem = {'items': [{'orderId': 'o9', 'orderNumber': 'ORD-000007', 'orderStatus': 'CONFIRMED', 'orderDate': '2026-12-01T05:00:00Z', 'shopName': 'Gamma Stores', 'sequence': 1, 'status': 'SENT'}], 'total': 1};
    final s = srv(dl(), extra: {'GET /deliveries/order-reminders': rem, 'POST /deliveries/order-reminders/o9/acknowledge': {'items': [], 'total': 0}});
    await t.pumpWidget(host(const DeliveriesScreen(), office, s)); await t.pumpAndSettle();
    expect(find.textContaining('Confirmed orders waiting for a dispatch (1)'), findsOneWidget); expect(find.textContaining('ORD-000007'), findsOneWidget);
    await t.tap(find.text('Acknowledge')); await t.pumpAndSettle();
    expect(s.posts('/deliveries/order-reminders/o9/acknowledge'), hasLength(1));
    final s2 = srv(dl(), extra: {'GET /deliveries/order-reminders': rem});
    await t.pumpWidget(host(const DeliveriesScreen(), salesman, s2)); await t.pumpAndSettle();
    expect(find.textContaining('waiting for a dispatch ('), findsNothing);
  });
  testWidgets('a new delivery after a closure links back to the closed one', (t) async {
    size(t, 420, 4000); final d = dl()..['previousDeliveryId'] = 'd0'..['previousDeliveryNumber'] = 'DLV-000009';
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), office, srv(d))); await t.pumpAndSettle();
    expect(find.textContaining('DLV-000009'), findsOneWidget); expect(find.text('Open earlier delivery'), findsOneWidget);
    final c = dl(status: 'FAILED', used: 3, closedAt: '2026-12-02T05:00:00Z', outstanding: 0)..['closureKind'] = 'CLOSED_UNDELIVERED'..['closedUndeliveredPieces'] = 24..['nextDeliveryId'] = 'd2';
    await t.pumpWidget(host(const DeliveryDetailScreen(id: 'd1'), office, srv(c))); await t.pumpAndSettle();
    expect(find.text('Open the new delivery'), findsOneWidget); expect(find.text('Record outcome'), findsNothing);
  });
}
