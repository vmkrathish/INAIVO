import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/invoices/invoice_screens.dart';

import 'role_parity_test.dart' show Server, host, invoice, officeUser, size;

/// Invoice detail summary row, order and replacement links, and the payment dialog wording match the web page. MOCKED API.
void main() {
  Map<String, dynamic> live() => {...invoice(), 'previousOutstanding': '100.00', 'totalPayable': '1060.00', 'paidTotal': '60.00', 'outstanding': '900.00', 'remainingBalance': '1000.00', 'orderId': 'o9', 'orderNumber': 'ORD-0009', 'sourceType': 'ORDER'};

  testWidgets('live invoice: web summary wording, still-due amount and an order link', (t) async {
    size(t, 1280, 1400);
    await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': live()}))); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    for (final s in ['Current invoice ₹960.00', 'Previous outstanding ₹100.00', 'Total payable ₹1,060.00', 'Paid ₹60.00', 'This invoice still due ₹900.00', 'Remaining balance ₹1,000.00']) { expect(find.text(s), findsOneWidget, reason: s); }
    expect(find.byKey(const Key('invoice-order-link')), findsOneWidget); expect(find.text('Order ORD-0009'), findsOneWidget);
  });
  testWidgets('a manual invoice has no order link', (t) async {
    size(t, 1280, 1400);
    await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': invoice()}))); await t.pumpAndSettle();
    expect(find.byKey(const Key('invoice-order-link')), findsNothing);
  });
  testWidgets('cancelled invoice links to its replacement; a replacement links back', (t) async {
    size(t, 1280, 1400);
    final c = {...invoice(), 'status': 'ISSUED', 'displayStatus': 'CANCELLED', 'cancelledAt': '2026-11-20T05:00:00Z', 'cancelReason': 'Wrong shop', 'replacedById': 'i2'};
    await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': c}))); await t.pumpAndSettle();
    expect(find.byKey(const Key('invoice-replaced-link')), findsOneWidget);
    final r = {...invoice(), 'replacesInvoiceId': 'i0', 'replacesNumber': 'SRS/000'};
    await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': r}))); await t.pumpAndSettle();
    expect(find.byKey(const Key('invoice-replaces-link')), findsOneWidget); expect(find.text('Open SRS/000'), findsOneWidget);
  });
  testWidgets('Record payment explains that extra settles older invoices', (t) async {
    size(t, 1280, 1400);
    await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': live()}))); await t.pumpAndSettle();
    await t.tap(find.text('Record payment').first); await t.pumpAndSettle();
    expect(find.textContaining('This invoice still due: ₹900.00.'), findsOneWidget);
  });
  testWidgets('Record payment: UPI is changed to everything owed; cash may be more and says where it goes', (t) async {
    size(t, 1280, 1400);
    final server = Server({'/invoices/i1': live(), '/invoices/i1/payable': {'thisDue': '900.00', 'olderDue': '100.00', 'awaitingOffice': '0.00', 'payable': '1000.00'}});
    await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, server)); await t.pumpAndSettle();
    await t.tap(find.text('Record payment').first); await t.pumpAndSettle();
    final amount = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).first;
    await t.enterText(amount, '1200'); await t.pumpAndSettle();
    expect(find.text('₹300.00 extra: old bills ₹100.00 · shop wallet ₹200.00'), findsOneWidget);
    await t.tap(find.byKey(const Key('pay-UPI'))); await t.pumpAndSettle();
    expect(t.widget<TextField>(amount).controller!.text, '1000.00');
    expect(find.textContaining('UPI cannot be more than ₹1,000.00'), findsOneWidget);
  });
  testWidgets('Record payment: a UPI payment needs a trimmed 6-40 character reference; cash keeps it optional', (t) async {
    size(t, 1280, 1400);
    await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': live(), '/payments/rules': {'upiReferenceRequired': true, 'officeVerificationRequired': true}}))); await t.pumpAndSettle();
    await t.tap(find.text('Record payment').first); await t.pumpAndSettle();
    FilledButton go() => t.widget<FilledButton>(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Record payment')));
    expect(go().onPressed, isNotNull);                                         // cash: no reference needed
    expect(find.textContaining('Optional: cheque number'), findsWidgets);
    await t.tap(find.byKey(const Key('pay-UPI'))); await t.pumpAndSettle();
    expect(find.textContaining('Required: 6-40'), findsOneWidget);
    expect(go().onPressed, isNull);                                            // empty
    final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).last;     // Amount is first, the reference is last
    await t.enterText(field, '  abc12  '); await t.pump();
    expect(go().onPressed, isNull);                                            // 5 characters once trimmed
    await t.enterText(field, 'x' * 41); await t.pump();
    expect(go().onPressed, isNull);
    await t.enterText(field, '  UTR123456  '); await t.pump();
    expect(go().onPressed, isNotNull);
  });
}
