import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/invoices/invoice_editor_screen.dart';
import 'role_parity_test.dart' show Server, adminUser, host, size;

const shop = {'id': 'c1', 'shopName': 'Sri Venkateswara Super Market and General Stores Annex', 'ownerName': 'Venkatesan Ramasamy', 'phone': '9876543210', 'customerCode': 'SRS-CUST-000123456789', 'routeId': 'r1', 'routeName': 'Salem North', 'routeCode': 'R001'};
const product = {'productId': 'p1', 'name': 'Coca-Cola Original Taste 1.25 Litre Pet Bottle', 'productCode': 'COKE125', 'brand': 'Coca-Cola', 'piecesPerCase': 12, 'ratePerCase': '480.00', 'imageFileId': null, 'sellablePieces': 600};

/// The same product as a row of the order catalogue (GET /orders/catalogue): units, approved price and orderable stock.
Map<String, dynamic> catalogueRow(Map<String, dynamic> p) {
  final per = p['piecesPerCase'] as int, rate = p['ratePerCase'] as String?;
  return {'productId': p['productId'], 'productCode': p['productCode'], 'name': p['name'], 'brand': p['brand'], 'imageFileId': p['imageFileId'], 'casePieces': per, 'orderablePieces': p['sellablePieces'],
    'units': [{'id': '${p['productId']}-case', 'unitCode': 'CASE', 'pieceQuantity': per, 'unitPrice': rate}, {'id': '${p['productId']}-piece', 'unitCode': 'PIECE', 'pieceQuantity': 1, 'unitPrice': rate}]};
}

Server server() => Server({
  '/orders/flow': {'enabled': true},
  '/orders/catalogue': [catalogueRow(product)],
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
  testWidgets('the screen is titled New order and offers no invoice, draft, payment or vehicle controls', (t) async {
    size(t, 420, 2400); final s = server();
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    expect(find.text('New order'), findsWidgets); expect(find.text('Proceed Order'), findsOneWidget);
    for (final gone in ['Issue invoice now', 'Save as draft', 'Save and issue invoice', 'Payment received (optional)', 'Amount received', 'Payment reference']) { expect(find.text(gone), findsNothing, reason: gone); }
    expect(find.byKey(const Key('vehicle-field')), findsNothing);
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
    size(t, 420, 3000); final s = server()..routes['/invoices/d1'] = {'id': 'd1', 'status': 'DRAFT', 'sourceType': 'MANUAL', 'shopName': 'Anbu Stores', 'lines': <dynamic>[]};   // the vehicle is printed on an invoice, so only a draft has it
    await t.pumpWidget(host(const InvoiceEditorScreen(id: 'd1'), adminUser, s)); await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('vehicle-field'))); await t.tap(find.byKey(const Key('vehicle-field'))); await t.pumpAndSettle();
    expect(find.text('TN 30 AB 1234'), findsOneWidget); expect(find.text('Tata Ace'), findsOneWidget); expect(find.text('TN 30 ZZ 9999'), findsNothing); expect(find.byKey(const Key('vehicle-none')), findsOneWidget);
    await t.tap(find.text('TN 30 AB 1234')); await t.pumpAndSettle();
    expect(find.text('TN 30 AB 1234 · Tata Ace'), findsOneWidget);
    await t.tap(find.byKey(const Key('vehicle-field'))); await t.pumpAndSettle(); await t.tap(find.byKey(const Key('vehicle-none'))); await t.pumpAndSettle();
    expect(find.text('No vehicle'), findsOneWidget);
    expect(s.calls.where((c) => c.method != 'GET'), isEmpty);
  });
  testWidgets('product card: listed on open; a tick adds one case and clears itself, a second tick raises the same line; stock cap on the line', (t) async {
    size(t, 420, 3000); final s = server();
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    expect(find.text('Coca-Cola Original Taste 1.25 Litre Pet Bottle'), findsOneWidget);                 // nothing typed
    for (final v in ['Coca-Cola', '12 pieces', '50 cases (600 pieces)', '₹480.00 / case']) { expect(find.text(v), findsOneWidget, reason: v); }
    expect(find.textContaining('omplement'), findsNothing);
    final search = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.hintText ?? '').startsWith('Search products'));
    await t.enterText(search, 'zzz'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    expect(find.text('No product matches.'), findsOneWidget);
    await t.enterText(search, ''); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    final button = find.byKey(const Key('select-p1'));
    Checkbox box() => t.widget<Checkbox>(find.descendant(of: button, matching: find.byType(Checkbox)));
    String cases() => t.widget<TextField>(find.byKey(const Key('cases-field'))).controller!.text;
    await t.ensureVisible(button); await t.tap(button); await t.pumpAndSettle();
    expect(find.text('Added'), findsOneWidget); expect(box().value, isTrue); expect(box().onChanged, isNull);
    await t.tap(button, warnIfMissed: false); await t.pumpAndSettle();
    expect(find.byKey(const Key('cases-field')), findsOneWidget); expect(cases(), '1');
    await t.pump(const Duration(seconds: 1)); expect(box().value, isFalse);
    await t.ensureVisible(button); await t.tap(button); await t.pumpAndSettle();
    expect(find.byKey(const Key('cases-field')), findsOneWidget); expect(cases(), '2');
    await t.pump(const Duration(seconds: 1));
    final remove = find.byTooltip('Remove Coca-Cola Original Taste 1.25 Litre Pet Bottle');
    await t.ensureVisible(remove); await t.tap(remove); await t.pumpAndSettle();
    expect(find.byKey(const Key('cases-field')), findsNothing);
    await t.ensureVisible(button); await t.tap(button); await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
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
  testWidgets('a product with no approved price cannot be selected for an order', (t) async {
    size(t, 420, 3000); final s = server()..routes['/orders/catalogue'] = [catalogueRow({...product, 'ratePerCase': null})];
    await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
    expect(find.text('No price yet'), findsOneWidget);
    expect(t.widget<Checkbox>(find.descendant(of: find.byKey(const Key('select-p1')), matching: find.byType(Checkbox))).onChanged, isNull);
  });
}
