import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/common/common.dart' show ChoiceRow;
import 'package:inaivo/features/payments/payment_screens.dart';

import 'package:inaivo/features/invoices/invoice_screens.dart' show InvoiceDetailScreen;
import 'role_parity_test.dart' show FakePdf, Server, host, invoice, officeUser, size;

const admin = AuthUser(id: 'a1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['payment:read', 'payment:verify', 'payment:reversal:request', 'payment:reverse']);
const office = AuthUser(id: 'o1', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['payment:read', 'payment:verify', 'payment:reversal:request']);
const salesman = AuthUser(id: 's1', fullName: 'Ravi', role: 'SALESMAN', phone: '3', permissions: ['payment:read', 'payment:collect']);
const customer = AuthUser(id: 'c1', fullName: 'Shop', role: 'CUSTOMER', phone: '4', permissions: ['payment:read']);

Map<String, dynamic> pay({String status = 'PENDING', String stage = 'AWAITING_VERIFICATION', bool submitted = true, String collector = 's1', String method = 'UPI', String? openReversal, String? flag}) => {
  'id': 'p1', 'paymentReference': 'PAY-0001', 'status': status, 'stage': stage, 'method': method, 'amount': '500.00', 'reference': method == 'UPI' ? 'UTR123456' : null,
  'receivedAt': '2026-12-01T05:00:00Z', 'submittedAt': submitted ? '2026-12-01T05:10:00Z' : null, 'customerId': 'c1', 'shopName': 'Corner Store', 'invoiceId': 'i1', 'invoiceNumber': 'SRS/001',
  'collectorId': collector, 'collectorName': 'Ravi', 'flagReason': flag, 'openReversalId': openReversal, 'openReversalReason': openReversal == null ? null : 'Wrong shop',
  'allocations': status == 'CONFIRMED' || status == 'REVERSED' ? [{'invoiceId': 'i1', 'invoiceNumber': 'SRS/001', 'amount': '500.00'}] : <Map<String, dynamic>>[],
  'events': [{'event': 'RECORDED', 'createdAt': '2026-12-01T05:00:00Z', 'actorName': 'Ravi'}],
};
Server srv(Map<String, dynamic> p, {Map<String, Object>? extra}) => Server({
  'GET /payments/p1': p, 'GET /payments/counts': {'awaitingVerification': 3, 'notSubmitted': 1, 'flagged': 0, 'openReversalRequests': 2},
  'GET /payments': {'items': [p], 'total': 1}, 'GET /payments/reversals': {'items': [], 'total': 0}, ...?extra,
});

void main() {
  testWidgets('staff list: awaiting tab with counts, shows state, collector and reference', (t) async {
    size(t, 420, 3000); final s = srv(pay());
    await t.pumpWidget(host(const PaymentsScreen(), office, s)); await t.pumpAndSettle();
    expect(find.text('Awaiting verification (3)'), findsOneWidget); expect(find.text('Reversals (2)'), findsOneWidget);
    expect(find.text('Pending verification'), findsOneWidget); expect(find.textContaining('Collected by Ravi'), findsOneWidget); expect(find.textContaining('Ref UTR123456'), findsOneWidget);
    expect(s.calls.firstWhere((c) => c.path == '/payments').queryParameters['stage'], 'awaiting');
  });
  testWidgets('salesman list: own collections, no staff tabs, balance note', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const PaymentsScreen(), salesman, srv(pay())));await t.pumpAndSettle();
    expect(find.text('My collections'), findsWidgets); expect(find.textContaining('does not reduce'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget); expect(find.text('Rejected'), findsOneWidget); expect(find.textContaining('Reversals ('), findsNothing); expect(find.textContaining('Collected by'), findsNothing);
  });
  testWidgets('customer list: only "My payments", no filters', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const PaymentsScreen(), customer, srv(pay(status: 'CONFIRMED', stage: 'CONFIRMED'))));await t.pumpAndSettle();
    expect(find.text('My payments'), findsWidgets); expect(find.text('Confirmed'), findsWidgets); expect(find.textContaining('Awaiting'), findsNothing); expect(find.byType(ChoiceRow), findsNothing);
  });
  testWidgets('office verifies a salesman collection after confirming', (t) async {
    size(t, 420, 3000); final s = srv(pay());
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), office, s)); await t.pumpAndSettle();
    expect(find.text('Verify'), findsOneWidget); expect(find.text('Send back'), findsOneWidget); expect(find.text('Reject'), findsOneWidget); expect(find.text('Reverse payment'), findsNothing);
    await t.tap(find.text('Verify')); await t.pumpAndSettle(); expect(find.text('Verify this collection?'), findsOneWidget);
    await t.tap(find.text('Verify and apply')); await t.pumpAndSettle();
    expect(s.posts('/payments/p1/verify'), hasLength(1));
  });
  testWidgets('reject needs a reason before it is sent', (t) async {
    size(t, 420, 3000); final s = srv(pay());
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), admin, s)); await t.pumpAndSettle();
    await t.tap(find.text('Reject')); await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Reject')).onPressed, isNull);
    await t.enterText(find.byType(TextField), 'No UPI credit'); await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Reject')); await t.pumpAndSettle();
    expect(s.posts('/payments/p1/reject').single.data, {'reason': 'No UPI credit'});
  });
  testWidgets('collector cannot verify their own collection', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), const AuthUser(id: 's1', fullName: 'Ravi', role: 'OFFICE_STAFF', phone: '9', permissions: ['payment:read', 'payment:verify']), srv(pay()))); await t.pumpAndSettle();
    expect(find.text('Verify'), findsNothing); expect(find.text('Reject'), findsNothing);
  });
  testWidgets('salesman submits an unsubmitted collection and has no staff controls', (t) async {
    size(t, 420, 3000); final s = srv(pay(stage: 'NOT_SUBMITTED', submitted: false));
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), salesman, s)); await t.pumpAndSettle();
    expect(find.text('Verify'), findsNothing); expect(find.text('Reject'), findsNothing); expect(find.text('Request reversal'), findsNothing); expect(find.text('Edit reference'), findsOneWidget);
    await t.tap(find.text('Submit for verification')); await t.pumpAndSettle();
    expect(s.posts('/payments/p1/submit'), hasLength(1));
  });
  testWidgets('office may request a reversal but not execute it', (t) async {
    size(t, 420, 3000); final s = srv(pay(status: 'CONFIRMED', stage: 'CONFIRMED'));
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), office, s)); await t.pumpAndSettle();
    expect(find.text('Reverse payment'), findsNothing); expect(find.text('Request reversal'), findsOneWidget);
    await t.tap(find.text('Request reversal')); await t.pumpAndSettle(); await t.enterText(find.byType(TextField), 'Wrong shop'); await t.pump();
    await t.tap(find.text('Send request')); await t.pumpAndSettle();
    expect(s.posts('/payments/p1/reversal-request').single.data, {'reason': 'Wrong shop'}); expect(s.posts('/payments/p1/reverse'), isEmpty);
  });
  testWidgets('admin reverses a confirmed payment with a reason', (t) async {
    size(t, 420, 3000); final s = srv(pay(status: 'CONFIRMED', stage: 'CONFIRMED'));
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), admin, s)); await t.pumpAndSettle();
    expect(find.text('Request reversal'), findsNothing);
    await t.tap(find.text('Reverse payment')); await t.pumpAndSettle(); await t.enterText(find.byType(TextField), 'Entered twice'); await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Reverse payment')); await t.pumpAndSettle();
    expect(s.posts('/payments/p1/reverse').single.data, {'reason': 'Entered twice'});
  });
  testWidgets('a reversed payment keeps its history and offers no actions', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), admin, srv(pay(status: 'REVERSED', stage: 'REVERSED')))); await t.pumpAndSettle();
    expect(find.text('Reversed'), findsWidgets); expect(find.text('Reverse payment'), findsNothing); expect(find.textContaining('no longer counts'), findsOneWidget); expect(find.text('History'), findsOneWidget);
  });
  testWidgets('customer sees a confirmed payment with no actions or staff fields', (t) async {
    size(t, 420, 3000); final p = pay(status: 'CONFIRMED', stage: 'CONFIRMED')..remove('events')..remove('collectorName');
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), customer, srv(p))); await t.pumpAndSettle();
    expect(find.text('Verify'), findsNothing); expect(find.text('Request reversal'), findsNothing); expect(find.text('Collected by'), findsNothing); expect(find.text('History'), findsNothing); expect(find.text('Applied to invoices'), findsOneWidget);
  });
  testWidgets('collection dialog: UPI needs a valid reference and sends an idempotency key', (t) async {
    size(t, 420, 3000); final s = srv(pay());
    await t.pumpWidget(host(Builder(builder: (c) => TextButton(onPressed: () => showDialog<bool>(context: c, builder: (_) => const CollectionDialog(invoiceId: 'i1', outstanding: '500.00')), child: const Text('open'))), salesman, s)); await t.pumpAndSettle();
    await t.tap(find.text('open')); await t.pumpAndSettle();
    await t.tap(find.byType(DropdownButtonFormField<String>)); await t.pumpAndSettle(); await t.tap(find.text('UPI').last); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('collect-ref')), 'abc'); await t.pump();
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Record collection')).onPressed, isNull);
    await t.enterText(find.byKey(const Key('collect-ref')), 'UTR987654'); await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Record collection')); await t.pumpAndSettle();
    final c = s.posts('/invoices/i1/collections').single;
    expect(c.data, {'amount': '500.00', 'method': 'UPI', 'reference': 'UTR987654'}); expect(c.headers['Idempotency-Key'], isNotEmpty);
  });
  testWidgets('regression: an invalid UPI reference shows the reference error and never an amount error (salesman dialog)', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(Builder(builder: (c) => TextButton(onPressed: () => showDialog<bool>(context: c, builder: (_) => const CollectionDialog(invoiceId: 'i1', outstanding: '500.00')), child: const Text('open'))), salesman, srv(pay()))); await t.pumpAndSettle();
    await t.tap(find.text('open')); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('collect-amount')), '100'); await t.tap(find.byType(DropdownButtonFormField<String>)); await t.pumpAndSettle(); await t.tap(find.text('UPI').last); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('collect-ref')), 'ab'); await t.pump();
    expect(find.text('6-40 letters or digits (. _ @ / - allowed)'), findsOneWidget); expect(find.text('Enter an amount with at most 2 decimals'), findsNothing);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Record collection')).onPressed, isNull);
  });
  testWidgets('regression: the same holds in the office "Record payment" dialog, and a bad amount still reports itself', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': invoice()}), pdf: FakePdf())); await t.pumpAndSettle();
    await t.tap(find.text('Record payment')); await t.pumpAndSettle();
    await t.tap(find.byType(DropdownButtonFormField<String>)); await t.pumpAndSettle(); await t.tap(find.text('UPI').last); await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'UPI transaction reference'), 'ab'); await t.pump();
    expect(find.textContaining('Enter an amount with at most 2 decimals'), findsNothing);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Record payment').last).onPressed, isNull);
    await t.enterText(find.widgetWithText(TextField, 'Amount received'), '12.345'); await t.pump();
    expect(find.text('Enter an amount with at most 2 decimals'), findsOneWidget);
  });
  testWidgets('collector withdraws an unsubmitted collection after confirming', (t) async {
    size(t, 420, 3000); final s = srv(pay(stage: 'NOT_SUBMITTED', submitted: false));
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), salesman, s)); await t.pumpAndSettle();
    await t.tap(find.text('Withdraw collection')); await t.pumpAndSettle();
    expect(find.text('Withdraw this collection?'), findsOneWidget); expect(s.posts('/payments/p1/cancel'), isEmpty);       // nothing is sent before confirming
    await t.tap(find.widgetWithText(FilledButton, 'Withdraw collection')); await t.pumpAndSettle();
    expect(s.posts('/payments/p1/cancel'), hasLength(1));
  });
  testWidgets('no withdraw once submitted, for staff, or after a decision; a cancelled one is labelled and has no actions', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), salesman, srv(pay()))); await t.pumpAndSettle();            // submitted
    expect(find.text('Withdraw collection'), findsNothing);
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), office, srv(pay(stage: 'NOT_SUBMITTED', submitted: false, collector: 'o1')))); await t.pumpAndSettle();
    expect(find.text('Withdraw collection'), findsNothing);
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), salesman, srv(pay(status: 'CONFIRMED', stage: 'CONFIRMED', submitted: false)))); await t.pumpAndSettle();
    expect(find.text('Withdraw collection'), findsNothing);
    await t.pumpWidget(host(const PaymentDetailScreen(id: 'p1'), salesman, srv(pay(status: 'CANCELLED', stage: 'CANCELLED', submitted: false)))); await t.pumpAndSettle();
    expect(find.text('Cancelled'), findsWidgets); expect(find.textContaining('Cancelled before it was submitted'), findsOneWidget); expect(find.text('Withdraw collection'), findsNothing); expect(find.text('Submit for verification'), findsNothing);
  });
  test('UPI reference rule matches the server', () {
    expect(validUpiRef('UTR123456'), isTrue); expect(validUpiRef('abc'), isFalse); expect(validUpiRef('-bad123456'), isFalse); expect(validUpiRef('a' * 41), isFalse); expect(validUpiRef('ab@bank/12-3'), isTrue);
  });
}
