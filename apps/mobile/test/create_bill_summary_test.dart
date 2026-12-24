import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/invoices/invoice_editor_screen.dart';
import 'role_parity_test.dart' show Server, adminUser, host, size;
import 'invoice_editor_test.dart' show catalogueRow;

/// New order: the on-screen summary, what "Proceed Order" sends, and the agency switch.
/// MOCKED API with fictional data. Nothing here creates, issues or edits a real invoice: every request goes to the in-memory Server.
const _product = {'productId': 'p1', 'name': 'Bisleri 1L', 'productCode': 'BIS-1L', 'brand': 'Bisleri', 'piecesPerCase': 12, 'ratePerCase': '150.00', 'pieceMrp': '20.00', 'sellablePieces': 6000};

const _shop = {'id': 'c1', 'shopName': 'Anbu Stores', 'ownerName': 'Anbu', 'phone': '9000000001', 'customerCode': 'CUS-1', 'routeName': null};

Future<Server> _open(WidgetTester t, double w, {bool flow = true}) async {
  size(t, w, 3600);
  final s = Server({'/orders/flow': {'enabled': flow}, '/orders/catalogue': [catalogueRow(_product)], '/invoices/lookup/customers': [_shop], '/routes': [],
    'POST /orders': {'id': 'o1', 'orderNumber': 'ORD-000001'}});
  await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
  return s;
}
Future<void> _pickShop(WidgetTester t) async {
  await t.enterText(find.byType(TextField).first, 'anbu'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('shop-c1'))); await t.pumpAndSettle();
}
Future<void> _addLine(WidgetTester t) async {
  await t.ensureVisible(find.byKey(const Key('select-p1'))); await t.tap(find.byKey(const Key('select-p1'))); await t.pumpAndSettle();
}
Future<void> _qty(WidgetTester t, String cases, String loose) async {
  await t.enterText(find.byKey(const Key('cases-field')), cases); await t.pump();
  await t.enterText(find.byKey(const Key('loose-field')), loose); await t.pumpAndSettle();
}
String _text(WidgetTester t, String key) => t.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  for (final w in [360.0, 390.0, 768.0]) {
    testWidgets('${w.toInt()}px: no summary before a product; then the order total follows the quantity; no overflow', (t) async {
      await _open(t, w);
      expect(find.byKey(const Key('bill-summary')), findsNothing);
      await _addLine(t);
      await _qty(t, '3', '');                                         // 3 cases x 150.00
      await t.ensureVisible(find.byKey(const Key('bill-summary')));
      expect(_text(t, 'sum-payable'), '₹450.00');
      expect(find.byKey(const Key('sum-received')), findsNothing); expect(find.byKey(const Key('sum-balance')), findsNothing);
      await _qty(t, '0', '3');                                        // 3 loose pieces at 150 / 12 = 12.50
      expect(_text(t, 'sum-payable'), '₹37.50');
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('Proceed Order places an order (case and piece units, idempotency key) and never touches invoices or payments', (t) async {
    final s = await _open(t, 390); await _addLine(t); await _pickShop(t); await _qty(t, '2', '3');
    final button = find.byKey(const Key('proceed-order'));
    await t.ensureVisible(button); await t.tap(button); await t.pumpAndSettle();
    final posts = s.calls.where((c) => c.method != 'GET').toList();
    expect(posts.map((c) => '${c.method} ${c.path}'), ['POST /orders']);
    expect(posts.single.data, {'customerId': 'c1', 'items': [
      {'productId': 'p1', 'packagingOptionId': 'p1-case', 'quantity': 2}, {'productId': 'p1', 'packagingOptionId': 'p1-piece', 'quantity': 3}]});
    expect('${posts.single.headers['Idempotency-Key']}', isNotEmpty);
  });
  testWidgets('with ordering for shops switched off, the reason is shown and nothing can be sent', (t) async {
    final s = await _open(t, 390, flow: false); await _addLine(t); await _pickShop(t);
    expect(find.textContaining('not switched on yet'), findsOneWidget);
    expect(t.widget<ButtonStyleButton>(find.byKey(const Key('proceed-order'))).enabled, isFalse);
    expect(s.calls.where((c) => c.method != 'GET'), isEmpty);
  });
}
