import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/invoices/invoice_editor_screen.dart';
import 'role_parity_test.dart' show Server, adminUser, host, size;

/// Create Bill parity with the web redesign: a Bill summary built from the on-screen line amounts, an explicit Issue now / Save as draft choice, and the primary button that follows it.
/// MOCKED API with fictional data. Nothing here creates, issues or edits a real invoice: every request goes to the in-memory Server.
const _product = {'productId': 'p1', 'name': 'Bisleri 1L', 'productCode': 'BIS-1L', 'brand': 'Bisleri', 'piecesPerCase': 12, 'ratePerCase': '150.00', 'pieceMrp': '20.00', 'sellablePieces': 6000};

const _shop = {'id': 'c1', 'shopName': 'Anbu Stores', 'ownerName': 'Anbu', 'phone': '9000000001', 'customerCode': 'CUS-1', 'routeName': null};

Future<Server> _open(WidgetTester t, double w) async {
  size(t, w, 3600);
  final s = Server({'/invoices/lookup/products': [_product], '/invoices/lookup/customers': [_shop], '/routes': [], '/inventory/vehicles': []});
  await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
  return s;
}
Future<void> _pickShop(WidgetTester t) async {
  await t.enterText(find.byType(TextField).first, 'anbu'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('shop-c1'))); await t.pumpAndSettle();
}
Future<void> _addLine(WidgetTester t) async {
  await t.enterText(find.byType(TextField).at(1), 'bis'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('add-product'))); await t.pumpAndSettle();
}
Future<void> _qty(WidgetTester t, String cases, String loose) async {
  await t.enterText(find.byKey(const Key('cases-field')), cases); await t.pump();
  await t.enterText(find.byKey(const Key('loose-field')), loose); await t.pumpAndSettle();
}
String _text(WidgetTester t, String key) => t.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  for (final w in [360.0, 390.0, 768.0]) {
    testWidgets('${w.toInt()}px: no summary before a product; then gross, payable, received and balance follow the quantity and the payment; no overflow', (t) async {
      await _open(t, w);
      expect(find.byKey(const Key('bill-summary')), findsNothing);
      await _addLine(t);
      await _qty(t, '3', '');                                         // 3 cases x 150.00
      await t.ensureVisible(find.byKey(const Key('bill-summary')));
      expect(_text(t, 'sum-gross'), '₹450.00'); expect(_text(t, 'sum-payable'), '₹450.00'); expect(_text(t, 'sum-received'), '₹0.00'); expect(_text(t, 'sum-balance'), '₹450.00');
      expect(find.byKey(const Key('sum-discount')), findsNothing);   // a manual bill has no discount block, so no discount row
      await t.enterText(find.widgetWithText(TextField, 'Amount received'), '100'); await t.pumpAndSettle();
      expect(_text(t, 'sum-received'), '₹100.00'); expect(_text(t, 'sum-balance'), '₹350.00');
      await t.enterText(find.widgetWithText(TextField, 'Amount received'), '9999'); await t.pumpAndSettle();
      expect(_text(t, 'sum-balance'), '₹0.00');                    // paid more than the estimate: the balance never goes negative
      await _qty(t, '0', '3');                                        // 3 loose pieces at 150 / 12 = 12.50
      expect(_text(t, 'sum-gross'), '₹37.50');
      expect(find.textContaining('server calculates the final invoice'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('Issue now / Save as draft: explicit choice, the primary button follows it, and a payment on a draft is explained and blocked', (t) async {
    await _open(t, 390); await _addLine(t); await _pickShop(t); await _qty(t, '1', '');
    await t.ensureVisible(find.byKey(const Key('mode-issue')));
    expect(find.text('Issue invoice now'), findsOneWidget); expect(find.text('Save as draft'), findsOneWidget);
    expect(find.text('Save and issue invoice'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Amount received'), '50'); await t.pumpAndSettle();
    expect(find.text('Save, issue and record payment'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('mode-draft'))); await t.tap(find.byKey(const Key('mode-draft'))); await t.pumpAndSettle();
    expect(find.text('Save draft and preview'), findsOneWidget);
    expect(find.textContaining('A payment can only be recorded on an issued invoice. Choose “Issue invoice now”.'), findsOneWidget);
    expect(t.widget<FilledButton>(find.ancestor(of: find.text('Save draft and preview'), matching: find.byType(FilledButton))).onPressed, isNull);
    await t.enterText(find.widgetWithText(TextField, 'Amount received'), ''); await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.ancestor(of: find.text('Save draft and preview'), matching: find.byType(FilledButton))).onPressed, isNotNull);
    await t.tap(find.byKey(const Key('mode-issue'))); await t.pumpAndSettle();
    expect(find.text('Save and issue invoice'), findsOneWidget);
  });
}
