import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/qty.dart';
import 'package:inaivo/features/orders/edit_lines.dart';
import 'package:inaivo/features/orders/edit_order_screen.dart';

import 'role_parity_test.dart' show Server, host, officeUser, adminUser, size;

// Create Bill / Edit order quantities: one calculation, cases + loose pieces on every line, agreed prices kept.
Map<String, dynamic> _hit(String id, String name, int per, {int stock = 600}) => {'productId': id, 'productCode': 'C-$id', 'name': name, 'brand': 'B', 'imageFileId': null, 'casePieces': per, 'orderablePieces': stock, 'priced': true,
  'units': [{'id': '$id-case', 'unitCode': 'CASE', 'pieceQuantity': per, 'unitPrice': '240.00'}, {'id': '$id-piece', 'unitCode': 'PIECE', 'pieceQuantity': 1, 'unitPrice': '20.00'}]};
Map<String, dynamic> _item(String item, String product, String unit, String unitId, int per, int qty) => {'id': item, 'productId': product, 'packagingOptionId': unitId, 'productName': 'Product $product', 'productCode': 'C-$product',
  'unitName': unit, 'orderedQuantity': qty, 'quantityPieces': per * qty, 'unitPrice': '10.00', 'lineTotal': '${per * qty * 10}.00'};
Server _server(List<Map<String, dynamic>> items, List<Map<String, dynamic>> catalogue) => Server({
  '/orders/o1': {'id': 'o1', 'orderNumber': 'ORD-1', 'status': 'SUBMITTED', 'shopName': 'Hill Shop', 'editable': true, 'billingRev': 3, 'items': items},
  '/orders/catalogue': catalogue,
  'POST /orders/o1/edit-preview': {'changes': [], 'subtotalBefore': '0', 'subtotalAfter': '0'},
});
Finder _box(String product, String key) => find.descendant(of: find.byKey(ValueKey('edit-$product')), matching: find.byKey(Key(key)));
String _text(WidgetTester t, String product, String key) => t.widget<TextField>(_box(product, key)).controller!.text;
Future<void> _type(WidgetTester t, String product, String key, String v) async { await t.ensureVisible(_box(product, key)); await t.enterText(_box(product, key), v); await t.pumpAndSettle(); }
Future<List> _review(WidgetTester t, Server s) async {
  await t.ensureVisible(find.byKey(const Key('review-changes'))); await t.tap(find.byKey(const Key('review-changes'))); await t.pumpAndSettle();
  final body = s.calls.lastWhere((c) => c.path.endsWith('/edit-preview')).data as Map;
  await t.tap(find.text('Keep editing')); await t.pumpAndSettle();
  return body['items'] as List;
}
bool _canReview(WidgetTester t) => t.widget<FilledButton>(find.byKey(const Key('review-changes'))).onPressed != null;

void main() {
  test('total pieces = cases x pieces per case + loose pieces', () {
    for (final (per, c, l, total) in [(12, '1', '0', 12), (12, '3', '5', 41), (9, '2', '4', 22), (30, '2', '0', 60), (30, '0', '7', 7), (24, '1', '25', 49), (12, '', '', 0), (12, '0', '0', 0)]) {
      expect(totalFor(c, l, per), total, reason: '$per $c $l');
    }
    for (final bad in ['-1', '1.5', 'abc', '1e3']) { expect(totalFor(bad, '0', 12), isNull); expect(totalFor('0', bad, 12), isNull); }
    expect(normalizeQty('1', '25', 24), const Normalized(2, 1, 49));   // loose pieces of a case or more become whole cases; nothing is lost
    expect(checkQty('', '', 12, 600), isNotNull);
    expect(checkQty('51', '', 12, 600), isNotNull);
  });

  test('what an order edit sends: kept lines by id, new units by product, empty boxes not at all', () {
    expect(boxItems(productId: 'p', cases: 2, loose: 3, caseItemId: 'i1', pieceUnitId: 'u'), [{'itemId': 'i1', 'quantity': 2}, {'productId': 'p', 'packagingOptionId': 'u', 'quantity': 3}]);
    expect(boxItems(productId: 'p', cases: 0, loose: 4, caseItemId: 'i1', pieceItemId: 'i2'), [{'itemId': 'i2', 'quantity': 4}]);
    expect(isPieceLine('Piece', 1), isTrue); expect(isCaseLine('Case', 12), isTrue); expect(isCaseLine('Half case', 6), isFalse);
  });

  for (final user in [adminUser, officeUser]) {
    testWidgets('${user.role}: existing case and loose lines load into both boxes, stay editable and keep their ids', (t) async {
      size(t, 390, 2400);
      final s = _server([_item('i1', 'p1', 'Case', 'p1-case', 12, 3), _item('i2', 'p1', 'Piece', 'p1-piece', 1, 5)], [_hit('p1', 'Product p1', 12)]);
      await t.pumpWidget(host(const EditOrderScreen(id: 'o1'), user, s)); await t.pumpAndSettle();
      expect((_text(t, 'p1', 'qty-cases'), _text(t, 'p1', 'qty-loose')), ('3', '5'));
      expect(find.text('Total quantity: 41 pieces'), findsOneWidget);
      await _type(t, 'p1', 'qty-cases', '4');
      expect(find.text('Total quantity: 53 pieces'), findsOneWidget);
      expect(await _review(t, s), [{'itemId': 'i1', 'quantity': 4}, {'itemId': 'i2', 'quantity': 5}]);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a new product takes cases and loose pieces; a removed one can be selected again and returns with its agreed lines', (t) async {
    size(t, 820, 2600);
    final s = _server([_item('i1', 'p1', 'Case', 'p1-case', 12, 2)], [_hit('p1', 'Product p1', 12), _hit('p2', 'Mango', 9)]);
    await t.pumpWidget(host(const EditOrderScreen(id: 'o1'), officeUser, s)); await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('select-p2'))); await t.tap(find.byKey(const ValueKey('select-p2'))); await t.pumpAndSettle();
    expect((_text(t, 'p2', 'qty-cases'), _text(t, 'p2', 'qty-loose')), ('', ''));
    expect(_canReview(t), isFalse);   // zero is refused
    await _type(t, 'p2', 'qty-cases', '2'); await _type(t, 'p2', 'qty-loose', '4');
    expect(find.text('Total quantity: 22 pieces'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('remove-p1'))); await t.tap(find.byKey(const Key('remove-p1'))); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('edit-p1')), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('select-p1'))); await t.tap(find.byKey(const ValueKey('select-p1'))); await t.pumpAndSettle();
    expect(_text(t, 'p1', 'qty-cases'), '2');
    expect(await _review(t, s), [
      {'productId': 'p2', 'packagingOptionId': 'p2-case', 'quantity': 2}, {'productId': 'p2', 'packagingOptionId': 'p2-piece', 'quantity': 4}, {'itemId': 'i1', 'quantity': 2}]);
  });

  testWidgets('decimals and minus signs change nothing and say so; more than the stock is kept as typed with an error and blocks review; loose pieces become cases', (t) async {
    size(t, 1440, 2400);
    final s = _server([_item('i1', 'p1', 'Case', 'p1-case', 12, 2)], [_hit('p1', 'Product p1', 12, stock: 60)]);
    await t.pumpWidget(host(const EditOrderScreen(id: 'o1'), officeUser, s)); await t.pumpAndSettle();
    for (final bad in ['1.5', '-3', 'ab']) {
      await _type(t, 'p1', 'qty-cases', bad);
      expect(_text(t, 'p1', 'qty-cases'), '2', reason: bad); expect(find.byKey(const Key('qty-invalid')), findsOneWidget);
    }
    await _type(t, 'p1', 'qty-loose', '13');
    expect((_text(t, 'p1', 'qty-cases'), _text(t, 'p1', 'qty-loose')), ('3', '1')); expect(find.byKey(const Key('qty-invalid')), findsNothing);
    await _type(t, 'p1', 'qty-cases', '9');
    expect((_text(t, 'p1', 'qty-cases'), _text(t, 'p1', 'qty-loose')), ('9', '1'));
    expect(find.text('Not enough stock. Requested 9 cases + 1 loose = 109 pieces; available 5 cases (60 pieces).'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('review-changes'))).onPressed, isNull);
  });
}
