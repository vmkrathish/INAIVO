import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/admin/agency_screen.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/features/catalogue/product_master_screen.dart';
import 'package:inaivo/features/catalogue/products_screen.dart';
import 'package:inaivo/widgets/image_viewer.dart';

String id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';
Map<String, dynamic> prod(int n, String name, String? cat, String? brand, {bool img = true}) => {
  'id': id(n), 'name': name, 'productCode': 'P$n', 'status': 'APPROVED', 'piecesPerCase': 12, 'pieceMrp': '10.00', 'caseMrp': '120.00', 'retailerCasePrice': '100.00',
  'category': cat, 'categoryId': cat == null ? null : id(100 + cat.codeUnitAt(0)), 'brand': brand, 'brandId': brand == null ? null : id(200 + brand.codeUnitAt(0)), 'imageFileId': img ? id(900 + n) : null,
};

class Fake implements HttpClientAdapter {
  final calls = <String>[]; bool noLogo = false;
  final list = [prod(1, 'Almond Biscuit', 'Biscuits', 'Britannia'), prod(2, 'Cream Biscuit', 'Biscuits', 'Parle'), prod(3, 'Dark Soap', 'Soap', 'Parle'), prod(4, 'Eco Soap', 'Soap', 'Lifebuoy', img: false)];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add(o.path); Object data = {};
    if (o.path.endsWith('/products')) data = list;
    if (o.path.endsWith('/files/download-urls')) data = {'items': [for (final i in '${o.queryParameters['ids']}'.split(',')) {'fileId': i, 'url': 'http://f.fake/$i.png', 'expiresInSeconds': 3600}], 'missing': []};
    if (o.path.endsWith('/agency/profile')) data = {'displayName': 'SRS Agency', 'logoFileId': noLogo ? null : id(777), 'legalName': '', 'timezone': 'Asia/Kolkata', 'currencyCode': 'INR', 'countryCode': 'IN', 'invoicePrefix': 'INV', 'updatedAt': '2026-11-16T00:00:00Z'};
    if (o.path.endsWith('/capabilities')) data = {'agencyAddressDetail': true};
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override void close({bool force = false}) {}
}

AuthUser user(String role, List<String> perms) => AuthUser(id: '1', fullName: 'T', role: role, phone: '9', permissions: perms);

void main() {
  Future<Fake> open(WidgetTester t, AuthUser u, Widget home, {Fake? f}) async {
    f ??= Fake(); t.view.physicalSize = const Size(900, 1800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = f;
    await t.pumpWidget(ProviderScope(overrides: [authUserProvider.overrideWithValue(u), dioProvider.overrideWithValue(dio)], child: MaterialApp(home: Scaffold(body: home))));
    await t.pumpAndSettle();
    return f;
  }
  Finder pic(String name) => find.byWidgetPredicate((w) => w is StoredImage && w.name == name);
  List<String> names(WidgetTester t) => [for (final w in t.widgetList<Text>(find.byType(Text))) if (const ['Almond Biscuit', 'Cream Biscuit', 'Dark Soap', 'Eco Soap'].contains(w.data)) w.data!];
  Future<void> choose(WidgetTester t, String dropdownKeyPrefix, String option) async {
    await t.tap(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith(dropdownKeyPrefix)).first); await t.pumpAndSettle();
    await t.tap(find.text(option).last); await t.pumpAndSettle();
  }

  testWidgets('the status tabs (All / Approved / Pending / Inactive / Rejected) sit on one compact row, as on React', (t) async {
    await open(t, user('ADMIN', ['product:write']), const ProductsScreen());
    expect(t.getTopLeft(find.text('All').first).dy, t.getTopLeft(find.text('Rejected').first).dy);
    expect(t.getTopLeft(find.text('Rejected').first).dx - t.getTopLeft(find.text('All').first).dx, lessThan(520));
    await t.pump(const Duration(milliseconds: 100));
  });
  for (final (role, perms) in [('ADMIN', ['product:write']), ('CUSTOMER', <String>[])]) {
    testWidgets('$role: category, brand and both together filter the list with no new request, and Clear filters resets it', (t) async {
      final f = await open(t, user(role, perms), const ProductsScreen());
      expect(names(t), ['Almond Biscuit', 'Cream Biscuit', 'Dark Soap', 'Eco Soap']);
      final before = f.calls.where((c) => c.endsWith('/products')).length;
      await choose(t, 'cat-', 'Soap'); expect(names(t), ['Dark Soap', 'Eco Soap']);
      await choose(t, 'brand-', 'Parle'); expect(names(t), ['Dark Soap']);
      expect(find.text('Category: Soap'), findsOneWidget); expect(find.text('Brand: Parle'), findsOneWidget);
      await t.tap(find.text('Clear filters')); await t.pumpAndSettle();
      expect(names(t).length, 4);
      await choose(t, 'brand-', 'Parle'); expect(names(t), ['Cream Biscuit', 'Dark Soap']);
      await choose(t, 'brand-', 'All brands'); expect(names(t).length, 4);
      expect(f.calls.where((c) => c.endsWith('/products')).length, before);
    });
  }

  testWidgets('tapping a product picture opens the viewer; double-tap zooms; the X, tapping outside and Back close it; no picture, nothing to open', (t) async {
    await open(t, user('ADMIN', ['product:write']), const ProductsScreen());
    await t.tap(pic('Almond Biscuit')); await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    final zoom = find.byKey(const ValueKey('viewer-zoom'));
    double scale() => t.widget<InteractiveViewer>(zoom).transformationController!.value.getMaxScaleOnAxis();
    expect(scale(), 1);
    await t.tap(zoom); await t.pump(const Duration(milliseconds: 50)); await t.tap(zoom); await t.pumpAndSettle();
    expect(scale(), closeTo(2.5, .01));
    await t.tap(zoom); await t.pump(const Duration(milliseconds: 50)); await t.tap(zoom); await t.pumpAndSettle();
    expect(scale(), closeTo(1, .01));
    await t.tap(find.byKey(const ValueKey('viewer-close'))); await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
    await t.tap(pic('Cream Biscuit')); await t.pumpAndSettle();
    await t.tapAt(const Offset(10, 700)); await t.pumpAndSettle();                      // outside the picture
    expect(find.byType(ImageViewerPage), findsNothing);
    await t.tap(pic('Cream Biscuit')); await t.pumpAndSettle();
    await t.binding.handlePopRoute(); await t.pumpAndSettle();                          // Android Back
    expect(find.byType(ImageViewerPage), findsNothing);
    expect(find.descendant(of: pic('Eco Soap'), matching: find.byType(GestureDetector)), findsNothing);   // no picture: nothing to open
  });

  testWidgets('the agency logo opens in the viewer with the latest saved logo; with no logo there is nothing to open', (t) async {
    await open(t, user('ADMIN', ['agency:read', 'agency:write']), const AgencyScreen());
    await t.ensureVisible(pic('SRS Agency')); await t.pumpAndSettle(); await t.tap(pic('SRS Agency')); await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    expect(t.widget<Image>(find.descendant(of: find.byType(ImageViewerPage), matching: find.byType(Image))).image, isA<NetworkImage>().having((n) => n.url, 'url', contains(id(777))));
    await t.tap(find.byKey(const ValueKey('viewer-close'))); await t.pumpAndSettle();
    final f = Fake()..noLogo = true;
    await open(t, user('ADMIN', ['agency:read', 'agency:write']), const AgencyScreen(), f: f);
    await t.ensureVisible(pic('SRS Agency')); await t.pumpAndSettle(); await t.tap(pic('SRS Agency')); await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);                                  // no logo: no empty viewer
  });

  testWidgets('SALESMAN product list: filters work, pictures show and open full screen', (t) async {
    await open(t, user('SALESMAN', const []), const ProductMasterScreen());
    expect(names(t), ['Almond Biscuit', 'Cream Biscuit', 'Dark Soap', 'Eco Soap']);
    await t.tap(find.byKey(const ValueKey('brands-Parle'))); await t.pumpAndSettle(); expect(names(t), ['Cream Biscuit', 'Dark Soap']);
    await t.tap(find.byKey(const ValueKey('categories-Soap'))); await t.pumpAndSettle(); expect(names(t), ['Dark Soap']);
    await t.tap(find.text('Clear filters')); await t.pumpAndSettle();
    expect(names(t).length, 4);
    await t.tap(pic('Almond Biscuit')); await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('viewer-close'))); await t.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
    expect(find.descendant(of: pic('Eco Soap'), matching: find.byType(GestureDetector)), findsNothing);
  });

  testWidgets('SALESMAN product list shows the approved retailer price per case, and never an MRP or a purchase cost', (t) async {
    await open(t, user('SALESMAN', const []), const ProductMasterScreen());
    expect(find.text('₹100.00'), findsNWidgets(4));
    await t.tap(find.text('Dark Soap')); await t.pumpAndSettle();
    expect(find.text('Price per case'), findsOneWidget); expect(find.text('Pieces per case'), findsOneWidget);
    expect(find.textContaining('MRP'), findsNothing);
    expect(find.textContaining('urchase'), findsNothing);
    expect(find.textContaining('istributor'), findsNothing);
  });

  for (final (role, perms) in [('OFFICE_STAFF', ['agency:read', 'product:write']), ('SALESMAN', ['agency:read']), ('CUSTOMER', ['agency:read'])]) {
    testWidgets('$role: the agency page is read-only and its logo still opens full screen', (t) async {
      await open(t, user(role, perms), const AgencyScreen());
      expect(find.text('Choose image'), findsNothing);                       // no upload control for this role
      await t.ensureVisible(pic('SRS Agency')); await t.pumpAndSettle(); await t.tap(pic('SRS Agency')); await t.pumpAndSettle();
      expect(find.byType(ImageViewerPage), findsOneWidget);
    });
  }
}
