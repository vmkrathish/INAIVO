import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/features/admin/my_shop_card.dart';
import 'package:inaivo/features/invoices/invoice_editor_screen.dart';
import 'package:inaivo/features/invoices/invoice_screens.dart';

import 'role_parity_test.dart' show Server, host, invoice, officeUser, customerUser, FakePdf, size;

Map<String, dynamic> line(int n, {String type = 'ORDERED'}) => {'lineNo': n, 'productId': 'p$n', 'productCode': 'P$n', 'productName': 'Bisleri 1L', 'quantityPieces': 36, 'piecesPerCase': 12, 'ratePerCase': '150.00', 'pieceMrp': '20.00', 'pieceRate': '12.50', 'lineTotal': '450.00', 'lineType': type};

Map<String, dynamic> bill({Map<String, dynamic> over = const {}}) => {
  ...invoice(), 'subtotal': '1200.00', 'roundOff': '0.00', 'grandTotal': '1100.00', 'balancePayable': '500.00', 'amountPayable': '1600.00', 'paidTotal': '300.00', 'outstanding': '800.00',
  'discountTotal': '100.00', 'discountType': 'FIXED', 'discountValue': '100.00', 'receivedOnInvoice': '300.00', 'previousOutstanding': '500.00', 'totalPayable': '1600.00', 'remainingBalance': '1300.00',
  'lines': [line(1)], 'buyer': {'shopName': 'Corner Store', 'gstin': '33AAAPL1234C1Z5'}, ...over,
};

void main() {
  group('discount rules (same as the server and the web)', () {
    for (final (type, v, bill, msg) in [
      ('FIXED', '100', 100000, null), ('FIXED', '1000', 100000, null), ('FIXED', '1000.01', 100000, 'bill amount'), ('PERCENT', '5', 0, null), ('PERCENT', '100', 0, null),
      ('PERCENT', '100.01', 0, 'more than 100'), ('FIXED', '-5', 100000, 'positive'), ('FIXED', '10.005', 100000, '2 decimals'), ('FIXED', '0', 100000, 'more than zero'), ('FIXED', '', 100000, 'Enter the discount'), ('NONE', '', 100000, null),
    ]) {
      test('$type "$v" -> ${msg ?? 'ok'}', () {
        final e = discountProblem(type, v, bill);
        if (msg == null) { expect(e, isNull); } else { expect(e, contains(msg)); }
      });
    }
    test('percentages read naturally', () { expect(trimPercent('5.00'), '5'); expect(trimPercent('7.50'), '7.5'); expect(trimPercent('12'), '12'); });
  });

  group('invoice totals block', () {
    testWidgets('shows previous outstanding, current invoice, discount, total payable, payment received and remaining balance', (t) async {
      size(t, 700, 2400);
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': bill()}), pdf: FakePdf()));
      await t.pumpAndSettle();
      final totals = find.byKey(const Key('invoice-totals'));
      expect(totals, findsOneWidget);
      String row(String label) => ((t.widget(find.descendant(of: totals, matching: find.text(label)).first) as Text).data!);
      for (final l in ['Gross Product Amount', 'Discount', 'Current Invoice Amount', 'Previous Outstanding', 'Total Payable', 'Payment Received', 'Remaining Balance']) { expect(row(l), l); }
      expect(find.descendant(of: totals, matching: find.text('-₹100.00')), findsOneWidget);          // discount
      expect(find.descendant(of: totals, matching: find.text('₹500.00')), findsOneWidget);           // previous outstanding
      expect(find.descendant(of: totals, matching: find.text('₹1,600.00')), findsOneWidget);         // total payable
      expect(find.descendant(of: totals, matching: find.text('-₹300.00')), findsOneWidget);          // payment received
      expect(find.descendant(of: totals, matching: find.text('₹1,300.00')), findsOneWidget);         // remaining
      expect(find.text('33AAAPL1234C1Z5'), findsOneWidget);                                             // buyer GST under Bill to
    });
    testWidgets('no discount row without a discount; a percentage discount is labelled; the old balance labels are gone', (t) async {
      size(t, 700, 2400);
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': bill(over: {'discountTotal': '0.00', 'discountType': null, 'discountValue': null})}), pdf: FakePdf()));
      await t.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const Key('invoice-totals')), matching: find.text('Discount')), findsNothing);
      expect(find.text('Amount payable'), findsNothing); expect(find.text('Previous balance'), findsNothing);
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), officeUser, Server({'/invoices/i1': bill(over: {'discountType': 'PERCENT', 'discountValue': '5.00'})}), pdf: FakePdf()));
      await t.pumpAndSettle();
      expect(find.text('Discount (5%)'), findsOneWidget);
    });
    testWidgets('an older invoice without the new fields still shows a sensible block, and a customer sees their payments', (t) async {
      size(t, 700, 2400);
      final old = {...invoice(), 'subtotal': '960.00', 'roundOff': '0.00', 'lines': [line(1)], 'payments': [{'paymentReference': 'PAY-1', 'method': 'CASH', 'receivedAt': '2026-11-16T06:00:00Z', 'amount': '100.00'}]};
      await t.pumpWidget(host(const InvoiceDetailScreen(id: 'i1'), customerUser, Server({'/invoices/i1': old}), pdf: FakePdf()));
      await t.pumpAndSettle();
      expect(find.text('Remaining Balance'), findsOneWidget);
      expect(find.text('Payments'), findsOneWidget);
    });
  });

  group('editor: discount belongs to order conversion only', () {
    Map<String, dynamic> draft(String source, {Map<String, dynamic> over = const {}}) => {...bill(), 'status': 'DRAFT', 'displayStatus': 'DRAFT', 'invoiceNumber': null, 'sourceType': source, 'orderNumber': 'ORD-1', 'customerCode': 'CUS-1',
      'discountTotal': '0.00', 'discountType': null, 'discountValue': null, 'updatedAt': '2026-11-17T00:00:00Z', 'lines': [line(1)], ...over};
    Future<Server> open(WidgetTester t, Map<String, dynamic> d) async {
      size(t, 700, 3000);
      final server = Server({'/invoices/i1': d, '/invoices/lookup/products': <dynamic>[], '/inventory/vehicles': <dynamic>[]});
      await t.pumpWidget(host(const InvoiceEditorScreen(id: 'i1'), officeUser, server)); await t.pumpAndSettle();
      return server;
    }
    testWidgets('an order draft shows the Discount card, a manual draft and Create Bill do not', (t) async {
      await open(t, draft('ORDER')); expect(find.byKey(const Key('discount-card')), findsOneWidget);
      await open(t, draft('MANUAL')); expect(find.byKey(const Key('discount-card')), findsNothing);
      size(t, 700, 3000);
      await t.pumpWidget(host(const InvoiceEditorScreen(), officeUser, Server({'/routes': <dynamic>[], '/inventory/vehicles': <dynamic>[]}))); await t.pumpAndSettle();
      expect(find.byKey(const Key('discount-card')), findsNothing);
    });
    testWidgets('a percentage discount is estimated, over 100% is refused, and saving without touching it sends no discount', (t) async {
      final server = await open(t, draft('ORDER'));
      // saving untouched: no discount in the request
      final save = find.text('Save draft and preview'); await t.ensureVisible(save);
      await t.tap(save); await t.pumpAndSettle();
      final put = server.calls.firstWhere((c) => c.method == 'PUT'); expect((put.data as Map).containsKey('discount'), isFalse);
    });
    testWidgets('choosing a discount sends it, with the type, value and reason', (t) async {
      final server = await open(t, draft('ORDER'));
      await t.tap(find.byKey(const Key('discount-type'))); await t.pumpAndSettle(); await t.tap(find.text('Percentage (%)').last); await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('discount-value')), '101'); await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byKey(const Key('discount-value'))).controller!.text, isEmpty, reason: 'above 100 is not accepted');
      await t.enterText(find.byKey(const Key('discount-value')), '10'); await t.enterText(find.byKey(const Key('discount-reason')), 'Festival'); await t.pumpAndSettle();
      expect(find.byKey(const Key('discount-estimate')), findsOneWidget);
      expect((t.widget(find.byKey(const Key('discount-estimate'))) as Text).data, contains('discount ₹45.00'));
      final save = find.text('Save draft and preview'); await t.ensureVisible(save); await t.tap(save); await t.pumpAndSettle();
      final put = server.calls.firstWhere((c) => c.method == 'PUT'); expect((put.data as Map)['discount'], {'type': 'PERCENT', 'value': '10', 'reason': 'Festival'});
    });
  });

  group('customer shop details', () {
    final shop = {'customerId': 'c1', 'customerCode': 'CUS-1', 'shopName': 'Test Shop', 'ownerName': 'Owner', 'phone': '9000000001', 'address': '12 Street', 'city': 'Salem', 'postalCode': '636001', 'state': 'Tamil Nadu', 'gstin': null, 'latitude': 11.5, 'longitude': 77.9, 'routeName': 'R'};
    Future<Server> open(WidgetTester t) async {
      size(t, 700, 3000);
      final server = Server({'/customers/me': shop});
      final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = server;
      await t.pumpWidget(ProviderScope(overrides: [dioProvider.overrideWithValue(dio)], child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: MyShopCard())))));
      await t.pumpAndSettle(); return server;
    }
    Finder k(String key) => find.byKey(Key('shop-$key'));
    Future<void> save(WidgetTester t) async { await t.ensureVisible(find.byKey(const Key('shop-save'))); await t.tap(find.byKey(const Key('shop-save'))); await t.pumpAndSettle(); }
    Map patchBody(Server s) => s.calls.firstWhere((c) => c.method == 'PATCH').data as Map;

    testWidgets('shows the saved details; Save is off until something changes; only the changed field is sent', (t) async {
      final s = await open(t);
      expect(t.widget<TextFormField>(k('shopName')).controller!.text, 'Test Shop');
      expect(t.widget<FilledButton>(find.byKey(const Key('shop-save'))).onPressed, isNull);
      await t.enterText(k('shopName'), 'Corrected Shop'); await t.pump(); await save(t);
      expect(patchBody(s), {'shopName': 'Corrected Shop'});
    });
    testWidgets('changing the address does not send coordinates', (t) async {
      final s = await open(t);
      await t.enterText(k('address'), 'New address'); await t.pump(); await save(t);
      expect(patchBody(s), {'address': 'New address'});
    });
    testWidgets('changing a coordinate does not send the address', (t) async {
      final s = await open(t);
      await t.enterText(k('latitude'), '11.6'); await t.pump(); await save(t);
      expect(patchBody(s), {'latitude': '11.6', 'longitude': '77.9'});
    });
    testWidgets('GST and PIN are validated; the GST number is upper-cased', (t) async {
      final s = await open(t);
      await t.enterText(k('gstin'), 'BAD'); await t.enterText(k('postalCode'), '12'); await t.pump(); await save(t);
      expect(find.text('Enter a valid 15-character GSTIN'), findsOneWidget); expect(find.text('Enter a 6-digit PIN code'), findsOneWidget);
      expect(s.calls.where((c) => c.method == 'PATCH'), isEmpty);
      await t.enterText(k('gstin'), '33aaapl1234c1z5'); await t.enterText(k('postalCode'), '636002'); await t.pump(); await save(t);
      expect(patchBody(s), {'postalCode': '636002', 'gstin': '33AAAPL1234C1Z5'});
    });
  });
}
