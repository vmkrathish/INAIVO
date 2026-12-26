import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/order_workspace.dart' show stockText;

import 'create_bill_common_test.dart' show BillServer, open;
import 'order_workspace_test.dart' show adminWithCreate, mango;
import 'place_order_for_customer_test.dart' show product;

/// The product selector is ONE row that scrolls sideways; each card shows image, name, code, brand, pieces per case, approved case price and stock in cases and pieces;
/// a single Select control toggles the product (no Add / Add as complementary); the selection survives a changed search and never duplicates a line.
class FilteringServer extends BillServer {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method == 'GET' && o.path == '/orders/catalogue') {
      calls.add(o);
      final q = '${o.queryParameters['search'] ?? ''}'.toLowerCase();
      final all = [product(), mango()].where((p) => q.isEmpty || '${p['name']} ${p['productCode']} ${p['brand']}'.toLowerCase().contains(q)).toList();
      return ResponseBody.fromString(jsonEncode(all), 200, headers: {Headers.contentTypeHeader: ['application/json']});
    }
    return super.fetch(o, body, cancel);
  }
}

void main() {
  test('stock is shown as cases and pieces', () {
    expect(stockText(12480, 12), '1,040 cases (12,480 pieces)');
    expect(stockText(41, 12), '3 cases + 5 pieces (41 pieces)');
    expect(stockText(12, 12), '1 case (12 pieces)');
    expect(stockText(7, null), '7 pieces');
  });

  testWidgets('products sit in one horizontally scrollable row and the cards show the full product facts', (t) async {
    await open(t, adminWithCreate, server: FilteringServer());
    final list = tester(t);
    expect(list.scrollDirection, Axis.horizontal);
    expect(find.byKey(const Key('product-scroller')), findsOneWidget);
    expect(t.getSize(find.byKey(const Key('product-scroller'))).height, lessThan(450)); // never a tall list
    expect(find.text('Code: BIS-1L'), findsOneWidget);
    expect(find.text('Brand: Bisleri'), findsOneWidget);
    expect(find.text('12 pieces per case'), findsOneWidget);
    expect(find.text('Retail price per case: ₹240.00'), findsOneWidget);
    expect(find.text('Available to order: 50 cases (600 pieces)'), findsOneWidget);
    expect(find.text('Add'), findsNothing); expect(find.textContaining('complementary', findRichText: true), findsNothing);
    expect(find.byKey(const Key('select-p1')), findsOneWidget);
  });

  testWidgets('a mouse drag scrolls the row sideways at a narrow width', (t) async {
    await open(t, adminWithCreate, server: FilteringServer());
    t.view.physicalSize = const Size(390, 2400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); await t.pumpAndSettle();
    final before = tester(t).controller!.offset;
    expect(tester(t).controller!.position.maxScrollExtent, greaterThan(0));
    final g = await t.startGesture(t.getTopLeft(find.byKey(const Key('product-scroller'))) + const Offset(150, 40), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(-30, 0)); await g.moveBy(const Offset(-150, 0)); await g.up(); await t.pumpAndSettle();
    expect(tester(t).controller!.offset, greaterThan(before));
    expect(t.takeException(), isNull);
  });

  testWidgets('Select adds a product once and reads Selected; only removing it brings Select back; search keeps the selection', (t) async {
    await open(t, adminWithCreate, server: FilteringServer());
    final card = find.byKey(const Key('select-p1'));
    bool enabled() => t.widget<ButtonStyleButton>(find.descendant(of: card, matching: find.bySubtype<ButtonStyleButton>())).enabled;
    String cases() => t.widget<TextField>(find.descendant(of: find.byKey(const Key('cart-row-p1')), matching: find.byKey(const Key('qty-cases')))).controller!.text;
    await t.tap(card); await t.pumpAndSettle();
    expect(find.byKey(const Key('cart-row-p1')), findsOneWidget); expect(cases(), '');
    expect(find.descendant(of: card, matching: find.text('Selected')), findsOneWidget); expect(enabled(), isFalse);
    await t.tap(card, warnIfMissed: false); await t.pumpAndSettle();
    expect(find.byKey(const Key('cart-row-p1')), findsOneWidget); expect(cases(), '');   // a second tap neither removes, duplicates nor increments
    final search = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.hintText ?? '').startsWith('Search by product'));
    await t.enterText(search, 'mango'); await t.pumpAndSettle(const Duration(seconds: 1));
    expect(card, findsNothing); expect(find.byKey(const Key('cart-row-p1')), findsOneWidget);
    await t.tap(find.byKey(const Key('select-p2'))); await t.pumpAndSettle();
    expect(find.text('2 selected. Choose more, or enter quantities below.'), findsOneWidget);
    await t.enterText(search, ''); await t.pumpAndSettle(const Duration(seconds: 1));
    expect(enabled(), isFalse);                                                          // still Selected after the search
    await t.ensureVisible(find.byKey(const Key('remove-p1'))); await t.tap(find.byKey(const Key('remove-p1'))); await t.pumpAndSettle();
    expect(find.byKey(const Key('cart-row-p1')), findsNothing); expect(find.byKey(const Key('cart-row-p2')), findsOneWidget);
    expect(enabled(), isTrue); expect(find.descendant(of: card, matching: find.text('Select')), findsOneWidget);
  });
}

ListView tester(WidgetTester t) => t.widget<ListView>(find.byKey(const Key('product-scroller')));
