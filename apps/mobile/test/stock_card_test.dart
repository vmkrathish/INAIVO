import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/location_name.dart';
import 'package:inaivo/features/inventory/stock_card.dart';
import 'package:inaivo/features/inventory/stock_screens.dart';

import 'role_parity_test.dart' show Server, adminUser, host, size;

/// Godown Stock redesign: image or neutral placeholder, packaging, Physical / Reserved / Available tiles, status badges, threshold row, filters, narrow screens, display name.
Map<String, dynamic> row(String id, String name, {int per = 12, int total = 3610, int reserved = 10, int? available, int low = 12, String status = 'IN_STOCK', String? brand = 'Sparkle', String? category = 'Drinks', int damaged = 0, int incoming = 0, String location = '[DEMO] Main godown'}) => {
  'productId': id, 'productCode': 'C-$id', 'productName': name, 'brand': brand, 'category': category, 'location': location, 'locationId': 'l1', 'piecesPerCase': per == 0 ? null : per,
  'cases': per == 0 ? 0 : total ~/ per, 'loosePieces': per == 0 ? total : total % per, 'totalPieces': total, 'status': status, 'lowStockAt': low, 'pendingInwardPieces': incoming, 'pendingOutPieces': 0,
  'reservedPieces': reserved, 'damagedPieces': damaged, 'availablePieces': available ?? total - reserved,
};
Server serve(List<Map<String, dynamic>> items, {List<Map<String, dynamic>>? products}) => Server({
  '/inventory/stock': {'items': items, 'total': items.length, 'categories': [{'id': 'c1', 'name': 'Drinks', 'products': 2}, {'id': 'c2', 'name': 'Snacks', 'products': 1}],
    'summary': {'products': items.length, 'totalPieces': 5000, 'low': 1, 'outOfStock': 1}},
  '/products': products ?? <Map<String, dynamic>>[],
  '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]},
});
Finder inTile(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: find.text(text));


Server serveEmpty() => Server({
  '/inventory/stock': {'items': [row('p1', 'A', total: 0, reserved: 0, status: 'OUT_OF_STOCK')], 'total': 1, 'categories': <dynamic>[], 'summary': {'products': 1, 'totalPieces': 0, 'low': 0, 'outOfStock': 1}},
  '/products': <Map<String, dynamic>>[], '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]},
});

void main() {
  testWidgets('Godown Stock says "Stock is not verified yet" while nothing is on hand, and not once stock exists (as the web)', (t) async {
    size(t, 900);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, serveEmpty())); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('stock-not-verified')), findsOneWidget);
    expect(find.textContaining('Stock is not verified yet'), findsOneWidget);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, serve([row('p1', 'A')]))); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('stock-not-verified')), findsNothing);
  });
  group('quantity layout (same arithmetic as describeQty)', () {
    test('cases + loose pieces and the total', () {
      expect(qtyView(3610, 12), (primary: '300 cases', loose: '+ 10 pieces', total: '3,610 pieces'));
      expect(qtyView(15, 1), (primary: '15 cases', loose: null, total: '15 pieces'));
      expect(qtyView(0, 12), (primary: '0 pieces', loose: null, total: null));
      expect(qtyView(5, 12), (primary: '5 pieces', loose: null, total: null));       // less than a case: loose pieces only, never rounded up
      expect(qtyView(120, 12), (primary: '10 cases', loose: null, total: '120 pieces'));
      expect(qtyView(7, null), (primary: '7 pieces', loose: null, total: null));     // no case size on record
      expect(qtyView(1234567, 24).primary, '51,440 cases');                          // Indian digit grouping
    });
    test('threshold text is the existing wording', () {
      expect(thresholdText(12, 12), '1 case (12 pieces)');
      expect(thresholdText(28, 12), '2 cases + 4 pieces (28 pieces)');
    });
    test('display name: demo prefix and capitalisation are presentation only', () {
      expect(locationLabel('[DEMO] Main godown'), 'Main Godown');
      expect(locationLabel('[demo]   Main godown'), 'Main Godown');
      expect(locationLabel('Main godown'), 'Main Godown');
      expect(locationLabel('Vehicle TN52L1392'), 'Vehicle TN52L1392');
      expect(locationLabel('[DEMO] Overflow shed'), 'Overflow shed');
      expect(locationLabel(null), '');
    });
  });

  testWidgets('card: name, code, brand, category, packaging, three tiles with the real figures, threshold row, "Main Godown"', (t) async {
    size(t, 390, 2400);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, serve([row('p1', 'Sparkle Cola 1.25L')])));
    await t.pumpAndSettle();
    expect(find.text('Sparkle Cola 1.25L'), findsOneWidget); expect(find.text('C-p1'), findsOneWidget);
    expect(find.text('Sparkle'), findsOneWidget); expect(find.text('12 pieces per case'), findsOneWidget);
    expect(find.descendant(of: find.byType(StockProductCard), matching: find.text('Drinks')), findsOneWidget);
    expect(inTile('tile-physical', '300 cases'), findsOneWidget); expect(inTile('tile-physical', '+ 10 pieces'), findsOneWidget); expect(inTile('tile-physical', '3,610 pieces'), findsOneWidget);
    expect(inTile('tile-reserved', '10 pieces'), findsOneWidget);
    expect(inTile('tile-available', '300 cases'), findsOneWidget); expect(inTile('tile-available', '3,600 pieces'), findsOneWidget);   // 3610 - 10, as sent by the server
    expect(find.text('Alert threshold: 1 case (12 pieces) · Default'), findsOneWidget);
    expect(find.text('Main Godown'), findsOneWidget); expect(find.textContaining('[DEMO]'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('three tones: Physical blue, Reserved amber, Available green', (t) async {
    size(t, 390, 2400);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, serve([row('p1', 'A')]))); await t.pumpAndSettle();
    Color bg(String k) => ((t.widget<Container>(find.byKey(Key(k))).decoration) as BoxDecoration).color!;
    expect(bg('tile-physical'), kPhysicalTone.tint); expect(bg('tile-reserved'), kReservedTone.tint); expect(bg('tile-available'), kAvailableTone.tint);
    expect(kPhysicalTone.fg.b, greaterThan(kPhysicalTone.fg.r)); expect(kReservedTone.fg.r, greaterThan(kReservedTone.fg.b)); expect(kAvailableTone.fg.g, greaterThan(kAvailableTone.fg.r));
  });

  testWidgets('three statuses use the server status: In stock green, Low stock amber, Out of stock red', (t) async {
    size(t, 390, 3200);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, serve([row('p1', 'Full'), row('p2', 'Few', status: 'LOW', total: 12, reserved: 0), row('p3', 'None', status: 'OUT_OF_STOCK', total: 0, reserved: 0)]))); await t.pumpAndSettle();
    Finder pill(String l) => find.descendant(of: find.byType(StockStatusPill), matching: find.text(l));
    expect(pill('In stock'), findsOneWidget); expect(pill('Low stock'), findsOneWidget); expect(pill('Out of stock'), findsOneWidget);
    final low = t.widget<Text>(pill('Low stock')).style!.color!, out = t.widget<Text>(pill('Out of stock')).style!.color!, inn = t.widget<Text>(pill('In stock')).style!.color!;
    expect(inn.g, greaterThan(inn.r)); expect(low.r, greaterThan(low.b)); expect(out.r, greaterThan(out.g));
    expect(inTile('tile-physical', '0 pieces'), findsOneWidget);   // out of stock: 0 pieces, no "0 cases" noise
  });

  testWidgets('different packaging sizes and no case size', (t) async {
    size(t, 390, 4000);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, serve([
      row('p1', 'Pack 1', per: 1, total: 15, reserved: 0),
      row('p2', 'Pack 24', per: 24, total: 100, reserved: 4, low: 24),
      row('p3', 'Pack 40', per: 40, total: 85, reserved: 0, low: 40),
      row('p4', 'Loose only', per: 0, total: 7, reserved: 2, low: 3, brand: null, category: null),
    ]))); await t.pumpAndSettle();
    expect(find.text('1 pieces per case'), findsOneWidget); expect(find.text('24 pieces per case'), findsOneWidget); expect(find.text('40 pieces per case'), findsOneWidget); expect(find.text('Sold in pieces'), findsOneWidget);
    expect(find.text('4 cases'), findsWidgets); expect(find.text('+ 4 pieces'), findsWidgets);   // 100 at 24 per case = 4 cases + 4
    expect(find.text('2 cases'), findsWidgets); expect(find.text('+ 5 pieces'), findsWidgets);   // 85 at 40 per case = 2 cases + 5
    expect(find.text('Alert threshold: 3 pieces · Default'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a damaged and an incoming line appear only when there is some', (t) async {
    size(t, 390, 2400);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, serve([row('p1', 'A', damaged: 4, incoming: 24), row('p2', 'B')]))); await t.pumpAndSettle();
    expect(find.textContaining('Damaged (kept apart, not sellable): 4 pieces'), findsOneWidget);
    expect(find.text('Incoming: 24 pieces'), findsOneWidget);
  });

  testWidgets('pictures: the stored picture is requested once for the product; products without one show the neutral placeholder', (t) async {
    size(t, 390, 3000);
    final srv = serve([row('p1', 'Has picture'), row('p2', 'No picture'), row('p3', 'Same picture again')], products: [
      {'id': 'p1', 'name': 'Has picture', 'imageFileId': 'f-1'}, {'id': 'p2', 'name': 'No picture', 'imageFileId': null}, {'id': 'p3', 'name': 'Same picture again', 'imageFileId': 'f-1'}]);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, srv)); await t.pumpAndSettle();
    final urlCalls = srv.calls.where((c) => c.path == '/files/download-urls').toList();
    expect(urlCalls.length, lessThanOrEqualTo(2));
    final ids = urlCalls.expand((c) => '${c.queryParameters['ids']}'.split(',')).toList();
    expect(ids.where((i) => i == 'f-1').length, lessThanOrEqualTo(urlCalls.length));    // one file id per request, never duplicated inside one
    expect(ids, isNot(contains('null')));
    expect(find.byIcon(Icons.image_outlined), findsWidgets);                              // placeholder for p2 (and for p1/p3 while their picture cannot load)
    expect(t.takeException(), isNull);
  });

  testWidgets('a failed products list never breaks the stock list: placeholders, no error', (t) async {
    size(t, 390, 2000);
    final srv = Server({'/inventory/stock': {'items': [row('p1', 'A')], 'total': 1, 'categories': [], 'summary': {'products': 1}}});   // /products answers 404
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, srv)); await t.pumpAndSettle();
    expect(find.descendant(of: find.byType(StockProductCard), matching: find.text('A')), findsOneWidget); expect(find.byIcon(Icons.image_outlined), findsOneWidget); expect(t.takeException(), isNull);
  });

  testWidgets('filters: the chosen status and category are filled and ticked, and each refetches with the same parameters as before', (t) async {
    size(t, 390, 3000);
    final srv = serve([row('p1', 'A')]);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, srv)); await t.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsNWidgets(2));       // All + All categories
    await t.tap(find.text('Low')); await t.pumpAndSettle();
    expect(srv.calls.where((c) => c.path == '/inventory/stock').last.queryParameters['status'], 'LOW');
    await t.ensureVisible(find.text('Snacks (1)')); await t.pumpAndSettle();
    await t.tap(find.text('Snacks (1)')); await t.pumpAndSettle();
    expect(srv.calls.where((c) => c.path == '/inventory/stock').last.queryParameters['categoryId'], 'c2');
    await t.enterText(find.byType(TextField), 'cola'); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
    expect(srv.calls.where((c) => c.path == '/inventory/stock').last.queryParameters['search'], 'cola');
    await t.tap(find.text('All')); await t.pumpAndSettle();
    expect(srv.calls.where((c) => c.path == '/inventory/stock').last.queryParameters.containsKey('status'), isFalse);
    expect(find.text('Total products'), findsOneWidget); expect(find.text('Total pieces'), findsOneWidget); expect(find.text('5,000'), findsOneWidget);
  });

  group('no overflow on narrow Android screens (320, 360, 390, 412) with long names and big numbers', () {
    for (final w in [320.0, 360.0, 390.0, 412.0]) {
      testWidgets('at $w', (t) async {
        size(t, w, 3000);
        await t.pumpWidget(host(const GodownStockScreen(), adminUser, serve([
          row('p1', 'Extra Long Product Name With Many Words 1.25 Litre Family Value Pack (Assorted Flavours)', brand: 'A Very Long Brand Name Limited', category: 'Carbonated Soft Drinks And Beverages', total: 123456789, reserved: 1234567, low: 120000, damaged: 100000, incoming: 12345),
          row('p2', 'Tiny', per: 1, total: 1, reserved: 0, status: 'LOW'),
        ]))); await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'overflow at $w');
      });
    }
  });
}
