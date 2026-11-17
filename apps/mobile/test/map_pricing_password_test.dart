import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/password_policy.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/features/catalogue/product_form_screen.dart';
import 'package:inaivo/widgets/app_zoom.dart';
import 'package:inaivo/widgets/shop_map.dart';

const _admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '9100000001', permissions: ['product:write', 'product:approve']);
const _office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '9100000002', permissions: ['product:write']);

Widget _form(AuthUser user) {
  final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => const Scaffold(body: ProductFormScreen()))]);
  return ProviderScope(
    overrides: [authUserProvider.overrideWithValue(user), mastersProvider.overrideWith((ref, kind) async => <Map<String, dynamic>>[])],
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
    testWidgets('administrator: case MRP is calculated, cannot be typed into, and the purchase cost field is offered', (t) async {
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
      expect(find.textContaining('Distributor purchase cost'), findsOneWidget);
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

    testWidgets('the retail selling price and the agency purchase cost are separate, labelled blocks; the piece selling price is calculated', (t) async {
      t.view.physicalSize = const Size(900, 3000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_form(_admin)); await t.pumpAndSettle();
      final retail = find.byKey(const ValueKey('price-retail')), cost = find.byKey(const ValueKey('price-cost'));
      expect(find.descendant(of: retail, matching: find.text('A. Retail Selling Price')), findsOneWidget);
      expect(find.descendant(of: retail, matching: find.text('CHARGED TO THE RETAILER')), findsOneWidget);
      expect(find.descendant(of: cost, matching: find.text('B. Agency Purchase Cost')), findsOneWidget);
      expect(find.descendant(of: cost, matching: find.textContaining('ADMINISTRATOR ONLY')), findsOneWidget);
      expect(find.descendant(of: retail, matching: find.widgetWithText(TextFormField, 'Retailer selling price per case')), findsOneWidget);
      expect(find.descendant(of: retail, matching: find.textContaining('Distributor')), findsNothing);   // never in the same block
      await t.enterText(find.widgetWithText(TextFormField, 'Individual piece MRP'), '30');
      await t.enterText(find.widgetWithText(TextFormField, 'Pieces per case'), '9');
      await t.enterText(find.widgetWithText(TextFormField, 'Retailer selling price per case'), '220'); await t.pump();
      expect(t.widget<Text>(find.byKey(const ValueKey('piece-selling'))).data, '24.44');
      await t.enterText(find.widgetWithText(TextFormField, 'Distributor purchase cost per case (optional)'), '220'); await t.pump();
      expect(find.textContaining('are the same amount'), findsOneWidget);
    });

    testWidgets('office staff get neither the cost block nor its text', (t) async {
      t.view.physicalSize = const Size(900, 2400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_form(_office)); await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('price-cost')), findsNothing);
      expect(find.textContaining('Agency Purchase Cost'), findsNothing);
    });

    testWidgets('office staff never see the distributor purchase cost field', (t) async {
      t.view.physicalSize = const Size(900, 2400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_form(_office)); await t.pumpAndSettle();
      expect(find.textContaining('Distributor'), findsNothing);
    });
  });
}
