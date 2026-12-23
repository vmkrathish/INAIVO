import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/invoices/invoice_editor_screen.dart';
import 'role_parity_test.dart' show Server, adminUser, host, size;

const shop = {'id': 'c1', 'shopName': 'Sri Venkateswara Super Market and General Stores Annex', 'ownerName': 'Venkatesan Ramasamy', 'phone': '9876543210', 'customerCode': 'SRS-CUST-000123456789', 'routeId': 'r1', 'routeName': 'Salem North', 'routeCode': 'R001'};
const product = {'productId': 'p1', 'name': 'Coca-Cola Original Taste 1.25 Litre Pet Bottle', 'productCode': 'COKE125', 'brand': 'Coca-Cola', 'piecesPerCase': 12, 'ratePerCase': '480.00', 'imageFileId': null, 'sellablePieces': 600};

Server server() => Server({
  '/invoices/lookup/customers': [shop],
  '/invoices/lookup/products': [product],
  '/routes': [{'id': 'r1', 'name': 'Salem North', 'code': 'R001', 'active': true}, {'id': 'r2', 'name': 'Attur', 'code': 'R002', 'active': true}, {'id': 'r3', 'name': 'Old', 'code': 'R003', 'active': false}],
  '/inventory/vehicles': [{'id': 'v1', 'registrationNumber': 'TN 30 AB 1234', 'vehicleName': 'Tata Ace', 'active': true}, {'id': 'v2', 'registrationNumber': 'TN 30 ZZ 9999', 'vehicleName': 'Retired', 'active': false}],
});

/// Types a quantity in the cases.pieces notation into the two separate boxes.
Future<void> enterQty(WidgetTester t, String v) async {
  final parts = v.split('.');
  await t.enterText(find.byKey(const Key('cases-field')), parts[0]); await t.pump();
  await t.enterText(find.byKey(const Key('loose-field')), parts.length > 1 ? parts[1] : ''); await t.pumpAndSettle();
}

void main() {
  priceRuleTests();
  testWidgets('the manual invoice screen is titled New manual invoice, never Create Bill (Create Bill submits an order)', (t) async {
    size(t, 420, 2400); final s = server();
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    expect(find.text('New manual invoice'), findsWidgets);
    expect(find.text('Create bill'), findsNothing); expect(find.text('Create Bill'), findsNothing);
  });
  testWidgets('no shops before a search; hint shown; nothing fetched', (t) async {
    size(t, 420, 2400); final s = server();
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    expect(find.byKey(const Key('shop-hint')), findsOneWidget);
    expect(find.textContaining('Sri Venkateswara'), findsNothing);
    expect(s.calls.where((c) => c.path == '/invoices/lookup/customers'), isEmpty);
  });
  testWidgets('search + route filter go together, Clear resets, and the summary wraps long values', (t) async {
    size(t, 420, 2400); final s = server();
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, '9876'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    var call = s.calls.where((c) => c.path == '/invoices/lookup/customers').last;
    expect(call.queryParameters['search'], '9876'); expect(call.queryParameters.containsKey('routeId'), isFalse);
    expect(find.textContaining('Sri Venkateswara'), findsOneWidget);
    await t.tap(find.byType(DropdownButtonFormField<String>).first); await t.pumpAndSettle();
    expect(find.text('All Routes'), findsWidgets); expect(find.textContaining('Attur'), findsOneWidget); expect(find.textContaining('Old'), findsNothing);
    await t.tap(find.textContaining('Salem North (R001)').last); await t.pumpAndSettle();
    call = s.calls.where((c) => c.path == '/invoices/lookup/customers').last;
    expect(call.queryParameters, {'search': '9876', 'routeId': 'r1'});
    await t.tap(find.text('Clear')); await t.pumpAndSettle();
    expect(find.byKey(const Key('shop-hint')), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'sri'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('shop-c1'))); await t.pumpAndSettle();
    final box = t.getSize(find.byKey(const Key('shop-summary')));
    expect(find.text('SRS-CUST-000123456789'), findsOneWidget);
    expect(find.text('9876543210'), findsOneWidget);
    expect(find.textContaining('Salem North (R001)'), findsOneWidget);
    // the long name takes the card width and wraps to a few lines (never one letter per line)
    final name = t.getSize(find.text(shop['shopName'] as String));
    expect(name.width, greaterThan(box.width * .6)); expect(name.height, lessThan(90));
    expect(t.takeException(), isNull);
  });
  testWidgets('vehicle list shows active vehicles with names, offers No vehicle and creates nothing', (t) async {
    size(t, 420, 3000); final s = server();
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('vehicle-field'))); await t.tap(find.byKey(const Key('vehicle-field'))); await t.pumpAndSettle();
    expect(find.text('TN 30 AB 1234'), findsOneWidget); expect(find.text('Tata Ace'), findsOneWidget); expect(find.text('TN 30 ZZ 9999'), findsNothing); expect(find.byKey(const Key('vehicle-none')), findsOneWidget);
    await t.tap(find.text('TN 30 AB 1234')); await t.pumpAndSettle();
    expect(find.text('TN 30 AB 1234 · Tata Ace'), findsOneWidget);
    await t.tap(find.byKey(const Key('vehicle-field'))); await t.pumpAndSettle(); await t.tap(find.byKey(const Key('vehicle-none'))); await t.pumpAndSettle();
    expect(find.text('No vehicle'), findsOneWidget);
    expect(s.calls.where((c) => c.method != 'GET'), isEmpty);
  });
  testWidgets('product card: details, distinct Add / complementary buttons, initials when there is no picture, stock cap on the line', (t) async {
    size(t, 420, 3000); final s = server();
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).at(1), 'coke'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    expect(find.text('Coca-Cola Original Taste 1.25 Litre Pet Bottle'), findsOneWidget);
    expect(find.textContaining('COKE125 · Coca-Cola · 12 pieces per case'), findsOneWidget);
    expect(find.textContaining('Approved'), findsWidgets); expect(find.textContaining('Available: 50 cases (600 pieces)'), findsOneWidget);
    final add = t.widget<FilledButton>(find.byKey(const Key('add-product'))), comp = t.widget<FilledButton>(find.byKey(const Key('add-complementary')));
    expect(add.style!.backgroundColor!.resolve({}), isNot(comp.style!.backgroundColor!.resolve({})));
    await t.tap(find.byKey(const Key('add-product'))); await t.pumpAndSettle();
    final qty = find.byKey(const Key('cases-field')); await t.ensureVisible(qty);
    expect(t.widget<TextField>(qty).controller!.text, '1'); expect(t.widget<TextField>(find.byKey(const Key('loose-field'))).controller!.text, '');                       // a new line starts at one case
    await enterQty(t, '53');
    expect(t.widget<TextField>(qty).controller!.text, '50');                                                                   // never left above the stock: cut back to exactly the maximum
    expect(find.text('Adjusted to the maximum available: 50 cases (600 pieces).'), findsOneWidget);
    expect(find.text('50 cases = 600 pieces'), findsOneWidget);
    await enterQty(t, '49.11');
    expect(find.text('49 cases + 11 pieces = 599 pieces'), findsOneWidget); expect(find.byKey(const Key('qty-note')), findsNothing);
    await enterQty(t, '50.01');
    expect(t.widget<TextField>(qty).controller!.text, '50'); expect(find.text('50 cases = 600 pieces'), findsOneWidget);       // one loose piece too many is dropped
    expect(t.takeException(), isNull);
  });
}

void priceRuleTests() {
  testWidgets('a new bill needs a rate when the product has no approved price; entering one clears the problem', (t) async {
    size(t, 420, 3000);
    final s = Server({'/invoices/lookup/customers': [shop], '/invoices/lookup/products': [{...product, 'ratePerCase': null}], '/routes': <dynamic>[], '/inventory/vehicles': <dynamic>[]});
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'sri'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('shop-c1'))); await t.pumpAndSettle();
    await t.enterText(find.byWidgetPredicate((w) => w is TextField && (w.decoration?.hintText ?? '').startsWith('Add a product')), 'coke'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('add-product'))); await t.pumpAndSettle();
    await t.ensureVisible(find.text('Save and issue invoice'));
    await t.tap(find.text('Save and issue invoice'), warnIfMissed: false); await t.pumpAndSettle();
    expect(find.textContaining('has no approved price, so enter a rate.'), findsWidgets);
    expect(t.widget<FilledButton>(find.byType(FilledButton).last).onPressed, isNull);
    final rate = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText == 'Case rate' || w.decoration?.hintText == 'Approved price'));
    await t.ensureVisible(rate.first); await t.enterText(rate.first, '480'); await t.pumpAndSettle();
    expect(find.textContaining('has no approved price'), findsNothing);
  });
  testWidgets('a UPI payment needs a valid transaction reference before the bill can be issued (the server enforces the same rule)', (t) async {
    size(t, 420, 3000);
    final s = Server({'/invoices/lookup/customers': [shop], '/invoices/lookup/products': [product], '/routes': <dynamic>[], '/inventory/vehicles': <dynamic>[]});
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, 'sri'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('shop-c1'))); await t.pumpAndSettle();
    await t.enterText(find.byWidgetPredicate((w) => w is TextField && (w.decoration?.hintText ?? '').startsWith('Add a product')), 'coke'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('add-product'))); await t.pumpAndSettle();
    final amount = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'Amount received');
    final ref = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'Payment reference');
    await t.ensureVisible(amount); await t.enterText(amount, '100'); await t.pumpAndSettle();
    await t.ensureVisible(find.text('Cash').last); await t.tap(find.text('Cash').last); await t.pumpAndSettle();
    await t.tap(find.text('UPI').last); await t.pumpAndSettle();
    await t.ensureVisible(find.byType(FilledButton).last);
    await t.tap(find.byType(FilledButton).last, warnIfMissed: false); await t.pumpAndSettle();
    expect(find.textContaining('A UPI payment needs its transaction reference'), findsWidgets);
    expect(t.widget<FilledButton>(find.byType(FilledButton).last).onPressed, isNull);
    await t.ensureVisible(ref); await t.enterText(ref, 'ab'); await t.pumpAndSettle();
    expect(find.textContaining('A UPI payment needs its transaction reference'), findsWidgets);
    await t.enterText(ref, 'UPI-123456'); await t.pumpAndSettle();
    expect(find.textContaining('A UPI payment needs its transaction reference'), findsNothing);
  });
}
