import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/password_policy.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/features/catalogue/product_form_screen.dart';
import 'package:inaivo/widgets/app_zoom.dart';
import 'package:inaivo/widgets/shop_map.dart';

const _admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '9100000001', permissions: ['product:write', 'product:approve']);
const _office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '9100000002', permissions: ['product:write']);

Widget _form(AuthUser user, {Map<String, List<Map<String, dynamic>>> masters = const {}}) {
  final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => const Scaffold(body: ProductFormScreen()))]);
  return ProviderScope(
    overrides: [authUserProvider.overrideWithValue(user), mastersProvider.overrideWith((ref, kind) async => masters[kind] ?? <Map<String, dynamic>>[])],
    child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)),
  );
}

void main() {
  group('default password', () {
    test('the standard temporary password is srs2026 and passes the password policy', () {
      expect(defaultTemporaryPassword, 'srs2026');
      expect(validateNewPassword(defaultTemporaryPassword), isNull);
    });
  });

  group('map', () {
    test('opens on Sankagiri, Salem District, at a town-level zoom', () {
      expect(shopMapDefaultCenter.latitude, 11.444814);
      expect(shopMapDefaultCenter.longitude, 78.004414);
      expect(shopMapDefaultZoom, inInclusiveRange(12, 14));
    });

    testWidgets('the picker starts centred on Sankagiri when no location is set, and is not restricted to it', (t) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: ShopLocationPicker(latitude: '', longitude: '', onChanged: (_, __) {})))));
      final map = t.widget<FlutterMap>(find.byType(FlutterMap));
      expect(map.options.initialCenter.latitude, 11.444814);
      expect(map.options.initialCenter.longitude, 78.004414);
      expect(map.options.initialZoom, shopMapDefaultZoom);
      expect(map.options.cameraConstraint, isA<UnconstrainedCamera>());   // movement is never limited to Sankagiri
    });

    testWidgets('dragging the pin moves it and reports the new latitude and longitude; clearing empties both', (t) async {
      t.view.physicalSize = const Size(800, 1400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      var lat = '11.444814', lng = '78.004414'; final seen = <List<String>>[];
      late StateSetter set;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: StatefulBuilder(builder: (c, s) { set = s;
        return ShopLocationPicker(latitude: lat, longitude: lng, onChanged: (a, b) { seen.add([a, b]); set(() { lat = a; lng = b; }); }); })))));
      await t.pump();
      await t.drag(find.byKey(const ValueKey('shop-pin')), const Offset(60, 0));
      await t.pump();
      expect(seen, isNotEmpty);
      expect(double.parse(seen.last[1]), greaterThan(78.004414));                 // moved east
      expect(double.parse(seen.last[0]), closeTo(11.444814, 0.002));             // not north or south
      await t.ensureVisible(find.text('Clear location')); await t.tap(find.text('Clear location')); await t.pump();
      expect(seen.last, ['', '']);
    });

    testWidgets('a pinch that starts on the map pauses the app-wide zoom; releasing resumes it', (t) async {
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: MapPinchGuard(child: SizedBox(width: 300, height: 300)))));
      expect(appZoomSuspended.value, 0);
      final a = await t.startGesture(const Offset(100, 100));
      expect(appZoomSuspended.value, 1);                                          // suspended on the first finger, before the second lands
      final b = await t.startGesture(const Offset(200, 100));
      await a.up();
      expect(appZoomSuspended.value, 1);                                          // still one finger down
      await b.up();
      expect(appZoomSuspended.value, 0);
    });

    testWidgets('pinching the map leaves the page text size alone, while pinching elsewhere still zooms it', (t) async {
      t.view.physicalSize = const Size(600, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(builder: (c, child) => AppZoom(child: child!), home: const Scaffold(body: Column(children: [
        SizedBox(height: 300, child: MapPinchGuard(child: ColoredBox(color: Colors.green, child: SizedBox.expand(key: ValueKey('map-area'))))),
        Text('Row 0'), Text('Row 1'),
      ]))));
      await t.pumpAndSettle();
      double pitch() => t.getTopLeft(find.text('Row 1')).dy - t.getTopLeft(find.text('Row 0')).dy;
      Future<void> pinch(Offset c, double from, double to) async {
        final a = await t.startGesture(c - Offset(from, 0)); final b = await t.startGesture(c + Offset(from, 0));
        for (var i = 1; i <= 6; i++) { final d = from + (to - from) * i / 6; await a.moveTo(c - Offset(d, 0)); await b.moveTo(c + Offset(d, 0)); await t.pump(); }
        await a.up(); await b.up(); await t.pumpAndSettle();
      }
      final p0 = pitch();
      await pinch(const Offset(300, 150), 40, 160);                               // on the map
      expect(pitch(), closeTo(p0, 0.5));
      await pinch(const Offset(300, 700), 40, 160);                               // outside the map
      expect(pitch(), greaterThan(p0 * 1.3));
    });
  });

  group('pricing form', () {
    testWidgets('administrator: case MRP is calculated and cannot be typed into', (t) async {
      t.view.physicalSize = const Size(900, 2400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_form(_admin)); await t.pumpAndSettle();
      final mrp = find.widgetWithText(TextFormField, 'Individual piece MRP');
      await t.enterText(mrp, '12.50');
      await t.enterText(find.widgetWithText(TextFormField, 'Pieces per case'), '10');
      await t.pump();
      expect(find.byKey(const ValueKey('case-mrp')), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('case-mrp'))).data, '125.00');
      await t.enterText(find.widgetWithText(TextFormField, 'Individual piece MRP'), '13'); await t.pump();
      expect(t.widget<Text>(find.byKey(const ValueKey('case-mrp'))).data, '130.00');   // recalculated at once
      expect(find.widgetWithText(TextFormField, 'Total case MRP'), findsNothing);       // not an input
      expect(find.textContaining('Distributor'), findsNothing);
    });

    testWidgets('a retailer price above the case MRP is rejected on the form', (t) async {
      t.view.physicalSize = const Size(900, 2400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_form(_admin)); await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextFormField, 'Individual piece MRP'), '10');
      await t.enterText(find.widgetWithText(TextFormField, 'Pieces per case'), '10');
      await t.enterText(find.widgetWithText(TextFormField, 'Retailer selling price per case'), '100.01');
      await t.pump();
      expect(find.text('The retailer price cannot be higher than the case MRP.'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextFormField, 'Retailer selling price per case'), '100.00'); await t.pump();
      expect(find.text('The retailer price cannot be higher than the case MRP.'), findsNothing);
    });

    testWidgets('the retail selling price is a labelled block with a calculated piece price, and there is no purchase cost block', (t) async {
      t.view.physicalSize = const Size(900, 3000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_form(_admin)); await t.pumpAndSettle();
      final retail = find.byKey(const ValueKey('price-retail'));
      expect(find.descendant(of: retail, matching: find.text('Retail Selling Price')), findsOneWidget);
      expect(find.descendant(of: retail, matching: find.text('CHARGED TO THE RETAILER')), findsOneWidget);
      expect(find.descendant(of: retail, matching: find.widgetWithText(TextFormField, 'Retailer selling price per case')), findsOneWidget);
      expect(find.byKey(const ValueKey('price-cost')), findsNothing);
      expect(find.textContaining('Distributor'), findsNothing);
      expect(find.textContaining('Agency Purchase Cost'), findsNothing);
      await t.enterText(find.widgetWithText(TextFormField, 'Individual piece MRP'), '30');
      await t.enterText(find.widgetWithText(TextFormField, 'Pieces per case'), '9');
      await t.enterText(find.widgetWithText(TextFormField, 'Retailer selling price per case'), '220'); await t.pump();
      expect(t.widget<Text>(find.byKey(const ValueKey('piece-selling'))).data, '24.44');
    });

    testWidgets('office staff get no purchase cost anything', (t) async {
      t.view.physicalSize = const Size(900, 2400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_form(_office)); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('price-cost')), findsNothing);
      expect(find.textContaining('Distributor'), findsNothing);
      expect(find.textContaining('Agency Purchase Cost'), findsNothing);
    });
  });

  group('HSN code', () {
    test('validator: optional, digits only, 4, 6 or 8 long', () {
      for (final ok in ['', '  ', '2202', '220299', '22029990', ' 2202 ']) { expect(validateHsn(ok), isNull, reason: ok); }
      for (final bad in ['22', '220', '22029', '2202999', '220299901', '22A2', '22.02', 'HSN2202']) { expect(validateHsn(bad), isNotNull, reason: bad); }
      expect(validateHsn('22A'), 'HSN code must be 4, 6 or 8 digits (numbers only)');
    });

    testWidgets('the form has a labelled optional HSN field that shows a clear error for a bad value', (t) async {
      t.view.physicalSize = const Size(900, 3000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_form(_admin)); await t.pumpAndSettle();
      expect(find.text('HSN code'), findsWidgets);
      final field = find.byKey(const ValueKey('hsn-field'));
      expect(field, findsOneWidget);
      await t.enterText(field, '22'); await t.pump();
      expect(find.text('HSN code must be 4, 6 or 8 digits (numbers only)'), findsOneWidget);
      await t.enterText(field, '22021090'); await t.pump();
      expect(find.text('HSN code must be 4, 6 or 8 digits (numbers only)'), findsNothing);
      await t.enterText(field, ''); await t.pump();
      expect(find.text('HSN code must be 4, 6 or 8 digits (numbers only)'), findsNothing);   // optional
    });
  });

  group('the brand decides the category and the manufacturer; both are read-only', () {
    final masters = {
      'brands': [
        {'id': 'b1', 'name': 'Bovonto', 'active': true, 'manufacturerId': 'm1', 'manufacturer': 'Kali Aerated Water Works Private Limited', 'categoryId': 'c1', 'category': 'Soft Drinks'},
        {'id': 'b2', 'name': 'Tilo', 'active': true, 'manufacturerId': 'm2', 'manufacturer': 'Tilo Co', 'categoryId': 'c2', 'category': 'Soda and Club Soda'},
        {'id': 'b3', 'name': 'NoCat', 'active': true, 'manufacturerId': 'm3', 'manufacturer': 'Hand Picked Ltd', 'categoryId': null, 'category': null},
        {'id': 'b5', 'name': 'OldCat', 'active': true, 'manufacturerId': 'm5', 'manufacturer': 'Old Co', 'categoryId': 'c4', 'category': 'Gone'},
        {'id': 'b4', 'name': 'NoMaker', 'active': true, 'manufacturerId': null, 'manufacturer': null, 'categoryId': 'c1', 'category': 'Soft Drinks'},
      ],
      'categories': [
        {'id': 'c1', 'name': 'Soft Drinks', 'active': true},
        {'id': 'c2', 'name': 'Soda and Club Soda', 'active': true},
        {'id': 'c3', 'name': 'Energy Drinks', 'active': true},
        {'id': 'c4', 'name': 'Gone', 'active': false},
      ],
    };
    Map<String, dynamic> product({String category = 'c3'}) => {'id': 'p1', 'productCode': 'BIS-CS', 'name': 'Club Soda', 'description': null, 'barcode': null, 'status': 'APPROVED', 'brandId': 'b1', 'categoryId': category, 'category': category == 'c3' ? 'Energy Drinks' : 'Soft Drinks', 'manufacturerId': 'm1', 'manufacturer': 'Kali Aerated Water Works Private Limited',
      'hsnCode': null, 'pieceMrp': '10.00', 'retailerCasePrice': '100.00', 'packaging': {'piecesPerCase': 24, 'halfCasePieces': null, 'quarterCasePieces': null}, 'pendingPrice': null};
    Widget formFor({Map<String, dynamic>? existing, _RecordingApi? api, int categoryFailures = 0}) {
      var failures = categoryFailures;
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, __) => Scaffold(body: ProductFormScreen(id: existing == null ? null : 'p1'))),
        GoRoute(path: '/products', builder: (_, __) => const Scaffold(body: Text('list'))),
        GoRoute(path: '/products/:id', builder: (_, __) => const Scaffold(body: Text('detail'))),
      ]);
      return ProviderScope(
        overrides: [
          authUserProvider.overrideWithValue(_admin),
          mastersProvider.overrideWith((ref, kind) async {
            if (kind == 'categories' && failures > 0) { failures--; throw Exception('down'); }
            return masters[kind] ?? <Map<String, dynamic>>[];
          }),
          if (existing != null) productProvider.overrideWith((ref, id) async => existing),
          if (api != null) apiProvider.overrideWithValue(api),
        ],
        child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)),
      );
    }
    Future<void> choose(WidgetTester t, String key, String option) async {
      await t.ensureVisible(find.byKey(ValueKey(key)));
      await t.tap(find.byKey(ValueKey(key)), warnIfMissed: false);
      await t.pumpAndSettle();
      await t.tap(find.text(option).last); await t.pumpAndSettle();
    }
    Text shown(WidgetTester t, String key) => t.widget<Text>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)).first);
    void big(WidgetTester t) { t.view.physicalSize = const Size(900, 3200); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); }
    Future<void> save(WidgetTester t, String label) async {
      final b = find.widgetWithText(FilledButton, label);
      await t.ensureVisible(b); await t.tap(b); await t.pumpAndSettle();
    }

    testWidgets('a new product: Category and Manufacturer are empty, read-only and say they come from the brand; choosing a brand fills in both', (t) async {
      big(t);
      await t.pumpWidget(formFor()); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('category-field')), findsNothing);               // there is no category list to choose from
      expect(shown(t, 'category-readonly').data, 'Set automatically from the brand');
      expect(shown(t, 'manufacturer-readonly').data, 'Set automatically from the brand');
      expect(find.byKey(const ValueKey('choose-brand-first')), findsOneWidget);
      expect(find.text('Determined by the selected Brand. Read-only.'), findsNWidgets(2));
      await choose(t, 'brand-field', 'Bovonto');
      expect(shown(t, 'category-readonly').data, 'Soft Drinks');
      expect(shown(t, 'manufacturer-readonly').data, 'Kali Aerated Water Works Private Limited');
      expect(find.byKey(const ValueKey('choose-brand-first')), findsNothing);
      await choose(t, 'brand-field', 'Tilo');                                           // another brand: both follow it
      expect(shown(t, 'category-readonly').data, 'Soda and Club Soda');
      expect(shown(t, 'manufacturer-readonly').data, 'Tilo Co');
    });

    testWidgets('the category cannot be changed by tapping it', (t) async {
      big(t);
      await t.pumpWidget(formFor()); await t.pumpAndSettle();
      await choose(t, 'brand-field', 'Bovonto');
      await t.ensureVisible(find.byKey(const ValueKey('category-readonly')));
      await t.tap(find.byKey(const ValueKey('category-readonly')), warnIfMissed: false); await t.pumpAndSettle();
      expect(find.text('Energy Drinks'), findsNothing);                                 // no menu opened
      expect(shown(t, 'category-readonly').data, 'Soft Drinks');
    });

    testWidgets('a new product is saved with the brand category, exactly what is displayed', (t) async {
      big(t);
      final api = _RecordingApi();
      await t.pumpWidget(formFor(api: api)); await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextFormField, 'Product code (SKU)'), 'BIS-CS');
      await t.enterText(find.widgetWithText(TextFormField, 'Product name'), 'Club Soda');
      await choose(t, 'brand-field', 'Tilo');
      await t.enterText(find.widgetWithText(TextFormField, 'Pieces per case'), '24');
      await t.enterText(find.widgetWithText(TextFormField, 'Individual piece MRP'), '10');
      expect(shown(t, 'category-readonly').data, 'Soda and Club Soda');
      await save(t, 'Add product');
      final post = api.calls.firstWhere((c) => c.method == 'POST' && c.path == '/products');
      expect((post.body as Map)['categoryId'], 'c2'); expect((post.body as Map)['brandId'], 'b2');
    });

    testWidgets('opening an existing product shows its own category and brand, and an unrelated edit sends no category', (t) async {
      big(t);
      final api = _RecordingApi();
      await t.pumpWidget(formFor(existing: product(), api: api)); await t.pumpAndSettle();
      expect(shown(t, 'category-readonly').data, 'Energy Drinks');                      // not the brand's Soft Drinks
      expect(find.byKey(const ValueKey('category-differs-note')), findsOneWidget);
      expect(api.calls.where((c) => c.method != 'GET'), isEmpty);                       // opening it wrote nothing
      await t.enterText(find.widgetWithText(TextFormField, 'Product name'), 'Renamed');
      await save(t, 'Save changes');
      expect(api.calls.where((c) => c.method == 'PATCH').single.body, {'name': 'Renamed'});
    });

    testWidgets('changing the brand of an existing product refreshes manufacturer and category and saves both together', (t) async {
      big(t);
      final api = _RecordingApi();
      await t.pumpWidget(formFor(existing: product(), api: api)); await t.pumpAndSettle();
      await choose(t, 'brand-field', 'Tilo');
      expect(shown(t, 'category-readonly').data, 'Soda and Club Soda');
      expect(shown(t, 'manufacturer-readonly').data, 'Tilo Co');
      expect(find.byKey(const ValueKey('brand-change-note')), findsOneWidget);
      await save(t, 'Save changes');
      expect(api.calls.where((c) => c.method == 'PATCH').single.body, {'brandId': 'b2', 'categoryId': 'c2'});
    });

    testWidgets('choosing the original brand again restores the saved category and sends nothing', (t) async {
      big(t);
      final api = _RecordingApi();
      await t.pumpWidget(formFor(existing: product(), api: api)); await t.pumpAndSettle();
      await choose(t, 'brand-field', 'Tilo');
      await choose(t, 'brand-field', 'Bovonto');
      expect(shown(t, 'category-readonly').data, 'Energy Drinks');
      expect(find.byKey(const ValueKey('brand-change-note')), findsNothing);
      await t.enterText(find.widgetWithText(TextFormField, 'Product name'), 'Renamed');
      await save(t, 'Save changes');
      expect(api.calls.where((c) => c.method == 'PATCH').single.body, {'name': 'Renamed'});
    });

    testWidgets('a brand with no manufacturer, no default category or an inactive one blocks saving, with a clear message', (t) async {
      big(t);
      await t.pumpWidget(formFor(existing: product())); await t.pumpAndSettle();
      bool saveDisabled() => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save changes')).onPressed == null;
      await choose(t, 'brand-field', 'NoMaker');
      expect(find.byKey(const ValueKey('brand-mapping-warning')), findsOneWidget);
      expect(find.textContaining('no Manufacturer configured'), findsOneWidget);
      expect(find.textContaining('Catalogue > Brands'), findsOneWidget);
      expect(saveDisabled(), isTrue);
      await choose(t, 'brand-field', 'NoCat');
      expect(find.byKey(const ValueKey('brand-mapping-warning')), findsNothing);
      expect(find.textContaining('no default Category configured'), findsOneWidget);
      expect(saveDisabled(), isTrue);
      await choose(t, 'brand-field', 'OldCat');
      expect(find.textContaining('inactive category'), findsOneWidget);
      expect(saveDisabled(), isTrue);
      await choose(t, 'brand-field', 'Tilo');
      expect(find.byKey(const ValueKey('category-problem')), findsNothing);
      expect(saveDisabled(), isFalse);
    });

    testWidgets('the same screen reused for another product shows that product, not the one before', (t) async {
      big(t);
      Widget screen(String id) => ProviderScope(
        overrides: [
          authUserProvider.overrideWithValue(_admin),
          mastersProvider.overrideWith((ref, kind) async => masters[kind] ?? <Map<String, dynamic>>[]),
          productProvider.overrideWith((ref, pid) async => pid == 'p1' ? product() : {...product(category: 'c1'), 'id': 'p2', 'productCode': 'OTH-1', 'name': 'Other product'}),
        ],
        child: MaterialApp(home: Scaffold(body: ProductFormScreen(id: id))),
      );
      await t.pumpWidget(screen('p1')); await t.pumpAndSettle();
      expect(t.widget<TextFormField>(find.widgetWithText(TextFormField, 'Product name')).controller!.text, 'Club Soda');
      expect(shown(t, 'category-readonly').data, 'Energy Drinks');
      await t.pumpWidget(screen('p2')); await t.pumpAndSettle();
      expect(t.widget<TextFormField>(find.widgetWithText(TextFormField, 'Product name')).controller!.text, 'Other product');
      expect(shown(t, 'category-readonly').data, 'Soft Drinks');
    });

    testWidgets('says so, and offers a retry, when the categories cannot be loaded', (t) async {
      big(t);
      await t.pumpWidget(formFor(categoryFailures: 1)); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('categories-error')), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('categories-retry')));
      await t.tap(find.byKey(const ValueKey('categories-retry'))); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('categories-error')), findsNothing);
    });
  });
}

/// Records what the form sends instead of calling a server.
class _RecordingApi extends Api {
  _RecordingApi() : super(Dio());
  final calls = <({String method, String path, Object? body})>[];
  @override Future<dynamic> post(String path, [Object? body]) async { calls.add((method: 'POST', path: path, body: body)); return {'id': 'new1'}; }
  @override Future<dynamic> put(String path, [Object? body]) async { calls.add((method: 'PUT', path: path, body: body)); return {'updateOutcome': {'applied': [], 'pending': []}}; }
  @override Future<dynamic> patch(String path, [Object? body]) async { calls.add((method: 'PATCH', path: path, body: body)); return {'updateOutcome': {'applied': [], 'pending': []}}; }
}
