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
import 'package:inaivo/features/reports/sales_data.dart';
import 'package:inaivo/features/reports/sales_report_screen.dart';
import 'package:inaivo/features/reports/stock_report_screen.dart';
import 'package:inaivo/features/shell/app_shell.dart' show agencyProvider;

final today = DateTime.now();
String day(int back) => isoDate(DateTime(today.year, today.month, today.day - back));

const names = ['KOVAI HALWA 24 PCS', 'MYSORE PAK 250G', 'BADUSHA JAR 40 PCS', 'MILK PEDA 30 PCS', 'JILEBI BOX 500G', 'LADDU JAR 50 PCS'];
final sales = {'rows': [for (var d = 0; d < 12; d++) for (var p = 0; p < names.length; p++) if ((d + p) % 3 == 0)
  {'day': day(d), 'productId': 'p$p', 'productName': names[p], 'brand': p.isEven ? 'Amma' : 'Sri Sweets', 'casePieces': 24, 'pieces': 24 * (6 - p) + d, 'freePieces': p == 0 ? 2 : 0, 'value': '${(6 - p) * 410 + d * 35}.00'}],
  'bills': [for (var d = 0; d < 12; d++) {'day': day(d), 'count': 2}]};
final stock = [for (var p = 0; p < names.length; p++) {'productId': 'p$p', 'productName': names[p], 'godownPieces': 480 - p * 70, 'vehiclePieces': 96 - p * 12, 'inwardPieces': p == 1 ? 48 : 0, 'damagedPieces': p == 2 ? 3 : 0, 'shortagePieces': 0}];
final products = [for (var p = 0; p < names.length; p++) {'id': 'p$p', 'name': names[p], 'piecesPerCase': 24, 'brand': p.isEven ? 'Amma' : 'Sri Sweets'}];
final vehicles = [{'vehicleName': 'TN 15 AB 1234', 'salesmanName': 'Kumar', 'heldPieces': 130, 'loadedPieces': 240, 'unloadedPieces': 0, 'soldPieces': 96, 'returnedPieces': 14, 'damagedPieces': 0, 'heldCases': 5, 'heldLoose': 10, 'loadedCases': 10, 'loadedLoose': 0, 'unloadedCases': 0, 'unloadedLoose': 0, 'soldCases': 4, 'soldLoose': 0, 'returnedCases': 0, 'returnedLoose': 14, 'damagedCases': 0, 'damagedLoose': 0}];

class Server implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final path = o.uri.path;
    final Object data = path.endsWith('/reports/sales') ? sales : path.endsWith('/reports/products') ? stock : path.endsWith('/reports/salesmen') ? vehicles : path.endsWith('/products') ? products : {};
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

Future<void> fonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/Users/rathish/flutter';
  for (final (family, file) in [('Roboto', 'assets/fonts/DejaVuSans.ttf'), ('MaterialIcons', '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')]) {
    final loader = FontLoader(family)..addFont(Future.value(ByteData.view(File(file).readAsBytesSync().buffer)));
    await loader.load();
  }
}

Future<void> pump(WidgetTester t, Widget screen, Size size) async {
  t.view.physicalSize = size; t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final dio = Dio(BaseOptions(baseUrl: 'http://x/api/v1'))..httpClientAdapter = Server();
  await t.pumpWidget(ProviderScope(overrides: [apiProvider.overrideWithValue(Api(dio)), agencyProvider.overrideWith((ref) async => {'displayName': 'SRS Agencies'})],
    child: RepaintBoundary(key: const Key('shot'), child: MaterialApp(debugShowCheckedModeBanner: false, theme: ThemeData(fontFamily: 'Roboto', colorSchemeSeed: const Color(0xFF17542A)), home: Scaffold(body: screen)))));
  await t.pumpAndSettle();
}

Future<void> shot(WidgetTester t, String name) async {
  await t.runAsync(() async {
    final image = await (t.renderObject(find.byKey(const Key('shot'))) as RenderRepaintBoundary).toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('../../build/local_sheet_preview/$name.png')..createSync(recursive: true)..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(fonts);

  testWidgets('sales report: totals, line graph, products and filters on a phone', (t) async {
    await pump(t, const SalesReportScreen(), const Size(390, 1700));
    expect(find.text('Sales value'), findsOneWidget);
    expect(find.textContaining('1. ${names[0]}'), findsOneWidget);
    await shot(t, 'sales_screen');
    await t.tap(find.text('Weekly'));
    await t.pumpAndSettle();
    await t.tap(find.text('By product'));
    await t.pumpAndSettle();
    await shot(t, 'sales_by_product');
    await t.tap(find.widgetWithText(ChoiceChip, 'Sri Sweets'));
    await t.pumpAndSettle();
    expect(find.textContaining(names[0]), findsNothing);
    await t.tap(find.text('Monthly'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('stock report: brand filter, top 3 and the vehicle view', (t) async {
    await pump(t, const ReportsScreen(), const Size(390, 1500));
    expect(find.text('In godown'), findsOneWidget);
    await shot(t, 'stock_screen');
    await t.tap(find.text('Top 3'));
    await t.pumpAndSettle();
    expect(find.text(names[5]), findsNothing);
    await t.tap(find.widgetWithText(ChoiceChip, 'Amma'));
    await t.pumpAndSettle();
    expect(find.text(names[1]), findsNothing);
    await t.tap(find.text('By salesman / vehicle'));
    await t.pumpAndSettle();
    expect(find.text('Held now'), findsOneWidget);
    await shot(t, 'stock_vehicles');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('both reports make a black and white PDF', (t) async {
    await t.runAsync(() async {
      final data = salesFromReport(sales);
      final a = await buildSalesReport(data.rows, buckets(Period.day, today), agency: 'SRS Agencies', period: 'Last 14 days', bills: 24);
      final b = await buildStockReport(stockLines(stock, products), agency: 'SRS Agencies', period: 'Stock today');
      final c = await buildVehicleReport(vehicles, agency: 'SRS Agencies', period: 'Stock today');
      for (final (name, bytes) in [('sales_report', a), ('stock_report', b), ('vehicle_report', c)]) {
        expect(String.fromCharCodes(bytes.take(4)), '%PDF');
        File('../../build/local_sheet_preview/$name.pdf')..createSync(recursive: true)..writeAsBytesSync(bytes);
      }
    });
  });

  test('bills are turned into the same rows the server would send', () {
    final d = salesFromBills([{'issuedAt': '2026-12-26T20:00:00Z', 'grandTotal': '1511.00', 'lines': [
      {'productId': 'a', 'productName': 'A', 'quantityPieces': 48, 'piecesPerCase': 24, 'lineTotal': '1590.00', 'discountShare': '79.50', 'lineType': 'ORDERED'},
      {'productId': 'a', 'productName': 'A', 'quantityPieces': 2, 'piecesPerCase': 24, 'lineTotal': '0', 'discountShare': '0', 'lineType': 'COMPLEMENTARY'}]}], {'a': 'Amma'});
    expect(d.bills, {DateTime(2026, 12, 27): 1});   // 1:30 am in India
    final r = d.rows.single;
    expect((r.pieces, r.free, r.value, r.brand), (48, 2, 151100, 'Amma'));
    expect(buckets(Period.week, DateTime(2026, 12, 29)).last.start, DateTime(2026, 12, 28));
    expect(buckets(Period.month, DateTime(2026, 12, 29)).first.start, DateTime(2026, 7));
  });
}
