import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/invoices/invoice_editor_screen.dart';
import 'role_parity_test.dart' show Server, adminUser, host, size;
import 'invoice_editor_test.dart' show shop, product;

/// Create Bill hard cap on Flutter: the boxes are rewritten to the available maximum, per the product's own pack size (mirrors the web tests).
Future<void> open(WidgetTester t, int per, int stock) async {
  size(t, 420, 3000);
  final s = Server({'/invoices/lookup/customers': [shop], '/invoices/lookup/products': [{...product, 'piecesPerCase': per, 'sellablePieces': stock}], '/routes': [], '/inventory/vehicles': []});
  await t.pumpWidget(host(const InvoiceEditorScreen(), adminUser, s)); await t.pumpAndSettle();
  await t.enterText(find.byType(TextField).at(1), 'coke'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('add-product'))); await t.pumpAndSettle();
  await t.ensureVisible(find.byKey(const Key('cases-field')));
}
String cases(WidgetTester t) => t.widget<TextField>(find.byKey(const Key('cases-field'))).controller!.text;
String loose(WidgetTester t) => t.widget<TextField>(find.byKey(const Key('loose-field'))).controller!.text;
/// One box at a time, as a user types.
Future<void> type(WidgetTester t, String c, String l) async {
  await t.enterText(find.byKey(const Key('cases-field')), c); await t.pump();
  if (l.isNotEmpty) { await t.enterText(find.byKey(const Key('loose-field')), l); await t.pump(); }
  await t.pumpAndSettle();
}

void main() {
  // [pack size, stock in pieces, cases typed, loose typed, expected cases, expected loose]
  final table = <List<Object>>[
    [12, 3600, '500000', '', 300, 0], [12, 3600, '301', '', 300, 0], [12, 3600, '300', '1', 300, 0], [12, 3600, '0', '13', 1, 1], [12, 3600, '0', '999', 83, 3],
    [12, 3605, '300', '5', 300, 5], [12, 3605, '300', '6', 300, 5], [12, 3605, '301', '', 300, 5],
    [12, 1808, '151', '', 150, 8], [12, 1808, '150', '9', 150, 8], [12, 1808, '150', '8', 150, 8], [12, 1808, '150', '7', 150, 7], [12, 1808, '500000', '', 150, 8],
    [1, 150, '500000', '', 150, 0], [1, 150, '0', '5', 5, 0], [1, 150, '151', '', 150, 0],
    [9, 90, '10', '1', 10, 0], [9, 90, '0', '27', 3, 0], [9, 90, '0', '999', 10, 0], [9, 90, '9', '8', 9, 8], [9, 90, '0', '10', 1, 1],
    [24, 100, '4', '5', 4, 4], [24, 100, '0', '100', 4, 4], [24, 100, '5', '', 4, 4],
  ];
  for (final r in table) {
    final per = r[0] as int, stock = r[1] as int, c = r[2] as String, l = r[3] as String, ec = r[4] as int, el = r[5] as int;
    testWidgets('pack $per, stock $stock: cases "$c" then loose "$l" ends as $ec cases + $el loose', (t) async {
      await open(t, per, stock); await type(t, c, l);
      expect([int.parse(cases(t).isEmpty ? '0' : cases(t)), int.parse(loose(t).isEmpty ? '0' : loose(t))], [ec, el]);
      expect(int.parse(cases(t).isEmpty ? '0' : cases(t)) * per + int.parse(loose(t).isEmpty ? '0' : loose(t)), lessThanOrEqualTo(stock));
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('digits only: negative, fractional and malformed text cannot be kept; empty and zero give a clear message', (t) async {
    await open(t, 12, 3600);
    await t.enterText(find.byKey(const Key('cases-field')), '-5'); await t.pump(); expect(cases(t), '5');
    await t.enterText(find.byKey(const Key('cases-field')), '1.5'); await t.pump(); expect(cases(t), '15');
    await t.enterText(find.byKey(const Key('cases-field')), 'abc'); await t.pump(); expect(cases(t), ''); expect(find.textContaining('Enter a quantity'), findsWidgets);
    await t.enterText(find.byKey(const Key('cases-field')), '0'); await t.pump(); expect(find.textContaining('greater than zero'), findsWidgets);
  });
  testWidgets('the amount follows the corrected quantity', (t) async {
    await open(t, 12, 600);                                      // stock: 50 cases at Rs.480 a case
    await t.enterText(find.byKey(const Key('case-rate-field')), '480'); await t.pump();
    await type(t, '500000', '');
    expect(cases(t), '50'); expect(find.textContaining('24,000.00'), findsWidgets);
  });
  testWidgets('a line added when less than one case is left starts at what exists, not above it', (t) async {
    await open(t, 12, 5);
    expect(cases(t), '0'); expect(loose(t), '5');
    expect(find.text('Adjusted to the maximum available: 5 pieces.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
