import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/inward_parts.dart' show InwardProductPicker;
import 'package:inaivo/features/inventory/stock_screens.dart';

import 'role_parity_test.dart' show Server, host, size;

/// Stock inward: the multi-select picker, product cards, summary, confirmation and submit. MOCKED API. The quantity algorithm itself is the shared one and is covered by its own tests;
/// here we check it is the one in use (13 loose pieces at 12 per case become 1 case + 1 piece in the boxes).
const officeWrite = AuthUser(id: '3', fullName: 'Office', role: 'OFFICE_STAFF', phone: '3', permissions: ['inventory:read', 'inventory:write']);
final _products = [
  {'id': 'p1', 'name': 'Sample Soap', 'productCode': 'P1', 'piecesPerCase': 12},
  {'id': 'p2', 'name': 'Blue Cola', 'productCode': 'P2', 'piecesPerCase': 12},
  {'id': 'p3', 'name': 'Loose Item', 'productCode': 'P3', 'piecesPerCase': null},
  {'id': 'p4', 'name': 'Green Tea', 'productCode': 'P4', 'piecesPerCase': 12},
];

/// Answers the product search like the real server (by name or code), everything else as the shared test server does.
class PServer extends Server {
  int failPosts = 0;
  PServer() : super({'GET /inventory/suppliers': <dynamic>[], 'POST /inventory/inwards': {'id': 'i9'}});
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method == 'GET' && o.path == '/products') {
      calls.add(o);
      final q = '${o.queryParameters['search'] ?? ''}'.toLowerCase();
      final hit = _products.where((p) => q.isEmpty || '${p['name']}'.toLowerCase().contains(q) || '${p['productCode']}'.toLowerCase().contains(q)).toList();
      return ResponseBody.fromString(jsonEncode(hit), 200, headers: {Headers.contentTypeHeader: ['application/json']});
    }
    if (o.method == 'POST' && o.path == '/inventory/inwards' && failPosts > 0) {
      failPosts--; calls.add(o);
      return ResponseBody.fromString(jsonEncode({'detail': 'Server said no'}), 500, headers: {Headers.contentTypeHeader: ['application/json']});
    }
    return super.fetch(o, body, cancel);
  }
}

Future<PServer> open(WidgetTester t, {double w = 420}) async {
  size(t, w, 4200); final srv = PServer();
  await t.pumpWidget(host(const InwardFormScreen(), officeWrite, srv)); await t.pumpAndSettle();
  return srv;
}
Future<void> openPicker(WidgetTester t) async { await t.tap(find.byKey(const Key('add-products'))); await t.pumpAndSettle(); }
Future<void> tick(WidgetTester t, String id) async { await t.tap(find.byKey(ValueKey('pick-$id'))); await t.pumpAndSettle(); }
Future<void> addSelected(WidgetTester t) async { await t.tap(find.byKey(const Key('picker-add'))); await t.pumpAndSettle(); }
Future<void> addProducts(WidgetTester t, List<String> ids) async { await openPicker(t); for (final i in ids) { await tick(t, i); } await addSelected(t); }
Finder card(String id) => find.byKey(ValueKey('inward-card-$id'));
Finder inCard(String id, Key k) => find.descendant(of: card(id), matching: find.byKey(k));
Future<void> type(WidgetTester t, String id, Key k, String v) async { await t.enterText(inCard(id, k), v); await t.pumpAndSettle(); }
bool Function() submitOn(WidgetTester t) => () => t.widget<ButtonStyleButton>(find.byKey(const Key('submit-inward'))).onPressed != null;
bool confirmed(WidgetTester t) => t.widget<CheckboxListTile>(find.byKey(const Key('confirm-inward'))).value ?? false;
bool confirmEnabled(WidgetTester t) => t.widget<CheckboxListTile>(find.byKey(const Key('confirm-inward'))).onChanged != null;
String sum(WidgetTester t, String k) => t.widget<Text>(find.byKey(Key(k))).data!;
Future<void> search(WidgetTester t, String q) async { await t.enterText(find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField)), q); await t.pump(const Duration(milliseconds: 500)); await t.pumpAndSettle(); }
const cases = Key('qty-cases'), loose = Key('qty-loose');
Key cost(String id) => Key('cost-$id');

void main() {
  testWidgets('starts with no products: Submit and the confirmation are disabled and the reason is shown', (t) async {
    await open(t);
    expect(find.byKey(const Key('no-products')), findsOneWidget); expect(submitOn(t)(), isFalse); expect(confirmEnabled(t), isFalse);
    expect(find.text('• Add at least one product.'), findsOneWidget);
    expect(find.text('I confirm that all product quantities and purchase details entered above are correct.'), findsOneWidget);
    expect(sum(t, 'sum-products'), '0'); expect(sum(t, 'sum-pieces'), '0');
  });

  testWidgets('the picker button is disabled at zero and reads Add 1 product / Add N products; ticks can be undone', (t) async {
    await open(t); await openPicker(t);
    expect(find.text('Add selected products'), findsOneWidget); expect(t.widget<ButtonStyleButton>(find.byKey(const Key('picker-add'))).onPressed, isNull);
    await tick(t, 'p1'); expect(find.text('Add 1 product'), findsOneWidget);
    await tick(t, 'p2'); await tick(t, 'p4'); expect(find.text('Add 3 products'), findsOneWidget);
    await tick(t, 'p2'); expect(find.text('Add 2 products'), findsOneWidget); expect(find.text('2 selected'), findsOneWidget);
    await tick(t, 'p1'); await tick(t, 'p4'); expect(t.widget<ButtonStyleButton>(find.byKey(const Key('picker-add'))).onPressed, isNull);
  });

  testWidgets('selections survive searching; confirming adds them all, closes the picker and fills in the cards in order', (t) async {
    await open(t); await openPicker(t);
    await tick(t, 'p1');
    await search(t, 'cola'); expect(find.byKey(const ValueKey('pick-p1')), findsNothing); await tick(t, 'p2');
    expect(find.text('Add 2 products'), findsOneWidget);                           // the first tick was kept while it was out of view
    await search(t, ''); expect(t.widget<CheckboxListTile>(find.descendant(of: find.byKey(const ValueKey('pick-p1')), matching: find.byType(CheckboxListTile))).value, isTrue);
    await addSelected(t);
    expect(find.byKey(const Key('picker-add')), findsNothing);                      // closed
    expect(card('p1'), findsOneWidget); expect(card('p2'), findsOneWidget); expect(card('p3'), findsNothing);
    expect(sum(t, 'sum-products'), '2');
  });

  testWidgets('a product already on the inward cannot be picked again, and what was typed is kept when more are added', (t) async {
    await open(t); await addProducts(t, ['p1']);
    await type(t, 'p1', cases, '2');
    await openPicker(t);
    final row = t.widget<CheckboxListTile>(find.descendant(of: find.byKey(const ValueKey('pick-p1')), matching: find.byType(CheckboxListTile)));
    expect(row.onChanged, isNull); expect(row.value, isTrue); expect(find.textContaining('Already added'), findsOneWidget);
    await tick(t, 'p4'); await addSelected(t);
    expect(card('p1'), findsOneWidget); expect(card('p4'), findsOneWidget);
    expect(t.widget<TextField>(inCard('p1', cases)).controller!.text, '2');
  });

  testWidgets('removing one product leaves the others and their entries untouched', (t) async {
    await open(t); await addProducts(t, ['p1', 'p2', 'p4']);
    await type(t, 'p2', loose, '5');
    await t.tap(find.byTooltip('Remove Sample Soap')); await t.pumpAndSettle();
    expect(card('p1'), findsNothing); expect(card('p2'), findsOneWidget); expect(card('p4'), findsOneWidget);
    expect(t.widget<TextField>(inCard('p2', loose)).controller!.text, '5'); expect(sum(t, 'sum-products'), '2');
  });

  testWidgets('cases only, loose only and combined entry feed the summary; extra loose pieces become cases by the existing rule', (t) async {
    await open(t); await addProducts(t, ['p1', 'p2', 'p4']);
    await type(t, 'p1', cases, '2');                                   // 24 pieces
    await type(t, 'p2', loose, '7');                                   // 7 pieces
    await type(t, 'p4', cases, '1'); await type(t, 'p4', loose, '13'); // 13 loose at 12 per case -> 2 cases + 1 loose = 25
    expect(t.widget<TextField>(inCard('p4', cases)).controller!.text, '2'); expect(t.widget<TextField>(inCard('p4', loose)).controller!.text, '1');
    expect(sum(t, 'sum-products'), '3'); expect(sum(t, 'sum-cases'), '4'); expect(sum(t, 'sum-loose'), '8'); expect(sum(t, 'sum-pieces'), '56');
  });

  testWidgets('zero quantity blocks and says so; a malformed cost blocks; an empty cost is fine; a product with no case size takes loose pieces only', (t) async {
    await open(t); await addProducts(t, ['p1', 'p3']);
    expect(submitOn(t)(), isFalse); expect(find.textContaining('Sample Soap: Enter a quantity greater than zero'), findsOneWidget);
    expect(t.widget<TextField>(inCard('p3', cases)).enabled, isFalse);
    await type(t, 'p1', cases, '1'); await type(t, 'p3', loose, '4');
    await type(t, 'p1', cost('p1'), '1.2.3'); expect(find.textContaining('Enter the cost as a number'), findsWidgets); expect(confirmEnabled(t), isFalse);
    await type(t, 'p1', cost('p1'), ''); expect(confirmEnabled(t), isTrue);
  });

  testWidgets('Submit stays disabled until the confirmation is ticked, and any edit un-ticks it', (t) async {
    await open(t); await addProducts(t, ['p1', 'p2']);
    await type(t, 'p1', cases, '2'); await type(t, 'p2', loose, '3');
    expect(confirmed(t), isFalse); expect(submitOn(t)(), isFalse); expect(confirmEnabled(t), isTrue);
    await t.tap(find.byKey(const Key('confirm-inward'))); await t.pumpAndSettle(); expect(confirmed(t), isTrue); expect(submitOn(t)(), isTrue);
    await type(t, 'p1', cases, '3'); expect(confirmed(t), isFalse); expect(submitOn(t)(), isFalse);
    await t.tap(find.byKey(const Key('confirm-inward'))); await t.pumpAndSettle();
    await t.tap(find.byTooltip('Remove Blue Cola')); await t.pumpAndSettle(); expect(confirmed(t), isFalse);
  });

  testWidgets('submit sends the unchanged payload to the existing endpoint exactly once, even when tapped twice', (t) async {
    final srv = await open(t); await addProducts(t, ['p1', 'p2']);
    await type(t, 'p1', cases, '2'); await type(t, 'p2', loose, '3'); await type(t, 'p2', cost('p2'), '12.50');
    await t.tap(find.byKey(const Key('confirm-inward'))); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('submit-inward'))); await t.tap(find.byKey(const Key('submit-inward')), warnIfMissed: false); await t.pump(); await t.pump(const Duration(milliseconds: 50));
    final posts = srv.posts('/inventory/inwards').toList();
    expect(posts.length, 1);
    expect(posts.single.data, {'items': [{'productId': 'p1', 'cases': 2, 'loose': 0, 'unitCost': 0.0}, {'productId': 'p2', 'cases': 0, 'loose': 3, 'unitCost': 12.5}]});
  });

  testWidgets('a failed submit shows the reason, keeps everything typed and allows another try', (t) async {
    final srv = await open(t); srv.failPosts = 1; await addProducts(t, ['p1']);
    await type(t, 'p1', cases, '2');
    await t.tap(find.byKey(const Key('confirm-inward'))); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('submit-inward'))); await t.pump(); await t.pump(const Duration(milliseconds: 200));
    expect(find.byType(SnackBar), findsOneWidget); expect(card('p1'), findsOneWidget); expect(confirmed(t), isTrue); expect(submitOn(t)(), isTrue);
    await t.pump(const Duration(seconds: 5)); await t.tap(find.byKey(const Key('submit-inward'))); await t.pump(); await t.pump(const Duration(milliseconds: 50));
    expect(srv.posts('/inventory/inwards').length, 2);
  });

  testWidgets('on a wide screen the picker is a dialog with its button at the bottom right, and the cards keep Cases / Loose / Cost on one row', (t) async {
    await open(t, w: 1100); await openPicker(t);
    expect(find.byType(Dialog), findsOneWidget); expect(find.byType(BottomSheet), findsNothing);
    final dlg = t.getRect(find.byType(InwardProductPicker)), btn = t.getRect(find.byKey(const Key('picker-add')));
    expect(btn.right, greaterThan(dlg.right - 40)); expect(btn.bottom, greaterThan(dlg.bottom - 40));
    await tick(t, 'p1'); await addSelected(t);
    final a = t.getRect(inCard('p1', cases)), b = t.getRect(inCard('p1', loose)), c = t.getRect(find.byKey(cost('p1')));
    expect((a.top - b.top).abs(), lessThan(2)); expect((a.top - c.top).abs(), lessThan(2));
  });

  for (final w in [320.0, 360.0, 390.0, 430.0, 600.0, 768.0, 1024.0, 1440.0]) {
    testWidgets('no overflow at ${w.toInt()} px with the picker open and three filled cards', (t) async {
      await open(t, w: w); await addProducts(t, ['p1', 'p2', 'p4']);
      await type(t, 'p1', cases, '2'); await type(t, 'p2', loose, '7'); await type(t, 'p4', cost('p4'), '9.5');
      await openPicker(t); expect(t.takeException(), isNull);
      await t.tap(find.byTooltip('Close').evaluate().isNotEmpty ? find.byTooltip('Close') : find.byKey(const Key('picker-add')), warnIfMissed: false); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('the company is chosen first, then only its products are listed, with Select all and Clear all', (t) async {
    size(t, 390, 1800);
    Map<String, dynamic> p(String id, String name, String maker, String company) => {'id': id, 'name': name, 'productCode': id.toUpperCase(), 'piecesPerCase': 12, 'manufacturerId': maker, 'manufacturer': company};
    final server = Server({'/products': [p('a', 'Alpha 1L', 'm1', 'Alpha Waters'), p('b', 'Alpha 2L', 'm1', 'Alpha Waters'), p('c', 'Beta Cola', 'm2', 'Beta Foods')], '/inventory/suppliers': <dynamic>[]});
    await t.pumpWidget(host(const InwardFormScreen(), officeWrite, server));
    await t.pumpAndSettle();
    final add = find.byKey(const Key('add-products'));
    expect(t.widget<ButtonStyleButton>(add).onPressed, isNull, reason: 'no company chosen yet');
    await t.ensureVisible(find.byKey(const Key('inward-company')));
    await t.tap(find.byKey(const Key('inward-company')));
    await t.pumpAndSettle();
    await t.tap(find.text('Alpha Waters').last);
    await t.pumpAndSettle();
    await t.ensureVisible(add);
    await t.tap(add);
    await t.pumpAndSettle();
    expect(find.text('Alpha 1L'), findsOneWidget);
    expect(find.text('Beta Cola'), findsNothing);
    await t.tap(find.byKey(const Key('picker-all')));
    await t.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await t.tap(find.byKey(const Key('picker-clear')));
    await t.pumpAndSettle();
    expect(find.text('No products selected'), findsOneWidget);
    await t.tap(find.byKey(const Key('picker-all')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('picker-add')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('inward-card-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('inward-card-b')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

}
