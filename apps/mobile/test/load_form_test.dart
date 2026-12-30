import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/load_form.dart';
import 'package:inaivo/features/inventory/load_screens.dart';
import 'package:inaivo/features/inventory/vehicle_day_data.dart';
import 'package:inaivo/features/inventory/vehicle_day_screen.dart';
import 'package:inaivo/features/inventory/vehicle_sheets.dart';

const office = AuthUser(id: '3', fullName: 'Office', role: 'OFFICE_STAFF', phone: '3', permissions: ['inventory:read', 'inventory:write', 'closing:review', 'payment:verify']);

/// The app's buttons are full width by default (design/theme.dart); a button beside text must say otherwise, or the screen breaks.
ThemeData appLikeTheme() => ThemeData(fontFamily: 'Roboto', colorSchemeSeed: const Color(0xFF17542A),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48))));

class Server implements HttpClientAdapter {
  Object? posted;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final path = o.uri.path;
    if (o.method == 'POST') { posted = o.data; return ResponseBody.fromString('{"detail":"stop here"}', 400, headers: {Headers.contentTypeHeader: ['application/json']}); }
    final Object data = path.endsWith('/inventory/vehicles')
        ? [{'id': 'v1', 'locationId': 'L1', 'vehicleName': 'Bisleri Auto', 'registrationNumber': 'TN52L1392', 'salesmanName': 'Gokul', 'active': true, 'productCount': 2}]
        : path.endsWith('/vehicles/v1/stock') ? {'items': [{'productId': 'a', 'productName': 'BISLERI 1L', 'productCode': 'B1', 'piecesPerCase': 12, 'totalPieces': 40}, {'productId': 'b', 'productName': 'SODA 750', 'productCode': 'S7', 'piecesPerCase': 24, 'totalPieces': 48}]}
        : path.endsWith('/inventory/loads') ? {'items': [{'id': 'w', 'direction': 'UNLOAD'}]}
        : path.endsWith('/products') ? [{'id': 'a', 'piecesPerCase': 12, 'retailerCasePrice': '120.00'}]
        : path.endsWith('/inventory/movements') ? {'total': 5, 'items': [
            {'productId': 'a', 'productName': 'BISLERI 1L', 'casePieces': 12, 'movementType': 'SALE_INVOICE_OUT', 'quantityDeltaPieces': -20, 'createdAt': '2026-12-21T06:00:00Z'},
            {'productId': 'b', 'productName': 'SODA 750', 'piecesPerCase': 24, 'movementType': 'VEHICLE_LOAD_IN', 'quantityDeltaPieces': 48, 'createdAt': '2026-12-21T07:00:00Z'},
            {'productId': 'a', 'productName': 'BISLERI 1L', 'casePieces': 12, 'movementType': 'VEHICLE_LOAD_IN', 'quantityDeltaPieces': 120, 'createdAt': '2026-12-20T03:00:00Z'},
            {'productId': 'a', 'productName': 'BISLERI 1L', 'casePieces': 12, 'movementType': 'SALE_INVOICE_OUT', 'quantityDeltaPieces': -36, 'createdAt': '2026-12-20T06:00:00Z'},
            {'productId': 'a', 'productName': 'BISLERI 1L', 'casePieces': 12, 'movementType': 'VEHICLE_UNLOAD_OUT', 'quantityDeltaPieces': -24, 'createdAt': '2026-12-20T12:00:00Z'}]}
        : path.endsWith('/payments/daily') ? {'collectors': [{'name': 'Gokul', 'totals': {'total': '300.00'}}, {'name': 'Other', 'totals': {'total': '99.00'}}]}
        : path.endsWith('/inventory/loads/d') ? {'id': 'd', 'loadNumber': 'VL-2612-00001', 'direction': 'LOAD', 'status': 'APPROVED', 'vehicleId': 'v1', 'vehicleName': 'Bisleri Auto', 'registrationNumber': 'TN52L1392', 'salesmanName': 'Gokul', 'godown': 'Main Godown', 'createdByName': 'Office', 'loadDate': '2026-12-28',
            'items': [{'productName': 'BisBeri 1L', 'totalPieces': 420, 'piecesPerCase': 12}, {'productName': 'BisBeri 2L', 'totalPieces': 81, 'piecesPerCase': 9}]}
        : path.endsWith('/inventory/loads/w') ? {'items': [{'productId': 'b', 'totalPieces': 24}]}
        : {'items': [
            {'productId': 'a', 'productName': 'BISLERI 1L', 'productCode': 'B1', 'brand': 'Bisleri', 'categoryId': 'c1', 'category': 'Water', 'piecesPerCase': 12, 'availablePieces': 120, 'pendingOutPieces': 0},
            {'productId': 'b', 'productName': 'SODA 750', 'productCode': 'S7', 'brand': 'Fizz', 'categoryId': 'c2', 'category': 'Soft drink', 'piecesPerCase': 24, 'availablePieces': 10, 'pendingOutPieces': 10}]};
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

Future<Server> pump(WidgetTester t, {Widget screen = const LoadFormScreen()}) async {
  t.view.physicalSize = const Size(390, 2000); t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final server = Server();
  final dio = Dio(BaseOptions(baseUrl: 'http://x/api/v1'))..httpClientAdapter = server;
  await t.pumpWidget(ProviderScope(overrides: [apiProvider.overrideWithValue(Api(dio)), authUserProvider.overrideWithValue(office)],
    child: RepaintBoundary(key: const Key('shot'), child: MaterialApp(debugShowCheckedModeBanner: false, theme: appLikeTheme(), home: Scaffold(body: screen)))));
  await t.pumpAndSettle();
  return server;
}

Future<void> shot(WidgetTester t, String name) => t.runAsync(() async {
      final image = await (t.renderObject(find.byKey(const Key('shot'))) as RenderRepaintBoundary).toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('../../build/local_sheet_preview/$name.png')..createSync(recursive: true)..writeAsBytesSync(bytes!.buffer.asUint8List());
    });

Future<void> close(WidgetTester t) async { await t.pumpWidget(const SizedBox()); await t.pump(const Duration(seconds: 2)); }

void main() {
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT'] ?? '/Users/rathish/flutter';
    for (final (family, file) in [('Roboto', 'assets/fonts/DejaVuSans.ttf'), ('MaterialIcons', '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')]) {
      await (FontLoader(family)..addFont(Future.value(ByteData.view(File(file).readAsBytesSync().buffer)))).load();
    }
  });

  testWidgets('loading: products are picked from cards and submitted', (t) async {
    final server = await pump(t);
    await t.tap(find.byKey(const ValueKey('vehicle-v1')));
    await t.tap(find.byKey(const ValueKey('select-a')));
    await t.pumpAndSettle();
    expect(find.text('1 product · 1 case'), findsOneWidget);
    expect(find.text('Retail price'), findsNothing);
    expect(find.text('Add product'), findsNothing);
    await shot(t, 'load_screen');
    await t.tap(find.text('Submit for approval'));
    await t.pumpAndSettle();
    expect((server.posted as Map)['direction'], 'LOAD');
    expect((server.posted as Map)['items'], [{'productId': 'a', 'cases': 1, 'loose': 0}]);
    await close(t);
  });

  testWidgets('unloading: what is left is filled in, less what is already waiting', (t) async {
    final server = await pump(t);
    await t.tap(find.byKey(const ValueKey('direction-UNLOAD')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('vehicle-v1')));
    await t.pumpAndSettle();
    expect(find.text('2 products · 4 cases + 4 pieces'), findsOneWidget);
    await shot(t, 'unload_screen');
    await t.tap(find.text('Submit for approval'));
    await t.pumpAndSettle();
    expect((server.posted as Map)['direction'], 'UNLOAD');
    expect((server.posted as Map)['items'], [{'productId': 'a', 'cases': 3, 'loose': 4}, {'productId': 'b', 'cases': 1, 'loose': 0}]);
    await close(t);
  });

  testWidgets('opened from a request, the vehicle is chosen and what is left is ready', (t) async {
    final server = await pump(t, screen: const LoadFormScreen(vehicleId: 'v1', direction: 'UNLOAD'));
    await t.pumpAndSettle();
    expect(find.text('2 products · 4 cases + 4 pieces'), findsOneWidget);
    await t.tap(find.text('Submit for approval'));
    await t.pumpAndSettle();
    expect((server.posted as Map)['vehicleId'], 'v1');
    await close(t);
  });

  testWidgets('a request shows its total in cases', (t) async {
    await pump(t, screen: const LoadDetailScreen(id: 'd'));
    expect(find.text('44 cases'), findsOneWidget);
    expect(find.byKey(const Key('unload-vehicle')), findsOneWidget);
    expect(find.byKey(const Key('load-vehicle')), findsOneWidget);
    expect(find.text('Approved'), findsOneWidget);
    await shot(t, 'load_detail');
    await close(t);
  });

  testWidgets('more than the stock cannot be entered', (t) async {
    await pump(t, screen: const LoadFormScreen(vehicleId: 'v1', direction: 'UNLOAD'));
    await t.pumpAndSettle();
    await shot(t, 'unload_cards');
    await t.enterText(find.byKey(const ValueKey('cases-a')), '99');
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byKey(const ValueKey('cases-a'))).controller!.text, '3');
    expect(find.textContaining('The number was set to that limit'), findsOneWidget);
    await t.tap(find.byTooltip('Less Cases of BISLERI 1L'));
    await t.pumpAndSettle();
    expect(find.textContaining('The number was set to that limit'), findsNothing);
    await close(t);
  });

  testWidgets('a day shows what went out and its value', (t) async {
    await pump(t, screen: VehicleDayScreen(vehicleId: 'v1', date: DateTime(2026, 12, 20)));
    await t.pumpAndSettle();
    // 10 cases taken, 2 returned: 8 cases went out at 120 a case; 3 delivered, 5 not recorded
    expect(find.text('₹960.00'), findsWidgets);
    expect(find.text('₹360.00'), findsOneWidget);
    expect(find.text('₹600.00'), findsOneWidget);
    expect(find.text('₹300.00'), findsOneWidget);
    expect(find.text('8 cases went out · retailer price'), findsOneWidget);
    await shot(t, 'vehicle_day');
    await close(t);
  });

  testWidgets('sheets are made as PDFs', (t) async {
    await t.runAsync(() async {
      final load = await buildLoadSheet({'loadNumber': 'VL-1', 'direction': 'LOAD', 'status': 'APPROVED', 'loadDate': '2026-12-20', 'items': [{'productId': 'a', 'productName': 'BISLERI 1L', 'totalPieces': 125, 'piecesPerCase': 12}]}, {'a': (12, 120.0)}, agency: 'SRS');
      final r = DayRow('a', 'BISLERI 1L', 12, 120)..current = 60..loaded = 120..returned = 24..delivered = 36;
      final day = await buildVehicleDaySheet(VehicleDay([r], 300, 0), {'vehicleName': 'Auto', 'salesmanName': 'Gokul'}, DateTime(2026, 12, 20), agency: 'SRS');
      File('../../build/local_sheet_preview/load-sheet.pdf')..createSync(recursive: true)..writeAsBytesSync(load);
      File('../../build/local_sheet_preview/day-vehicle.pdf')..createSync(recursive: true)..writeAsBytesSync(day);
    });
  });

  testWidgets('loading more shows what is on the vehicle, the extra and the total', (t) async {
    await pump(t, screen: const LoadFormScreen(vehicleId: 'v1', direction: 'LOAD'));
    await t.pumpAndSettle();
    expect(find.text('On vehicle: 3 cases + 4 pieces'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('extra-a')));
    await t.pumpAndSettle();
    expect(find.text('+ 1 case'), findsOneWidget);
    expect(find.text('4 cases + 4 pieces'), findsOneWidget);
    expect(find.byKey(const ValueKey('cases-a')), findsOneWidget); // typed inside the vehicle list
    expect(find.text('4. Extra quantity to load'), findsNothing);
    await shot(t, 'load_extra');
    await close(t);
  });

  testWidgets('a request in the list shows cases, not a piece total', (t) async {
    await pump(t, screen: const LoadRequestCard({'id': 'd', 'loadNumber': 'VL-1', 'direction': 'LOAD', 'status': 'APPROVED', 'totalPieces': 501, 'itemCount': 2, 'vehicleName': 'Auto'}));
    await t.pumpAndSettle();
    expect(find.text('44 cases'), findsOneWidget);
    expect(find.textContaining('501'), findsNothing);
    await close(t);
  });
}
