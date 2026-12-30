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

const admin = AuthUser(id: '1', fullName: 'M Kumar', role: 'ADMIN', phone: '9865882977', permissions: ['agency:read', 'agency:write', 'file:upload:agency']);
const idA = '11111111-1111-4111-8111-111111111111', idB = '22222222-2222-4222-8222-222222222222';

/// A stand-in server that keeps its own saved logo, so what the screen shows can be compared with what is really saved.
class Server implements HttpClientAdapter {
  String? logo = idA; bool storageDown = false, readOnly = false; final calls = <String>[]; bool profileDown = false;
  Map<String, dynamic> profile() => {'legalName': 'SRS Agency', 'displayName': 'SRS Agency', 'ownerName': 'M Kumar', 'gstin': '33BBUPK9981Q1ZC', 'addressLine1': 'Vayakkadhu', 'addressLine2': null, 'locality': null, 'district': 'Salem',
    'city': 'Salem', 'state': 'Tamil Nadu', 'postalCode': '637301', 'countryCode': 'IN', 'phone': '9865882977', 'email': 'a@b.in', 'invoicePrefix': 'INV', 'invoiceFooter': null, 'timezone': 'Asia/Kolkata', 'currencyCode': 'INR', 'logoFileId': logo};
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(Object d, [int s = 200]) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    calls.add('${o.method} ${o.path}');
    if (o.path.endsWith('/capabilities')) return json({'agencyAddressDetail': true});
    if (o.path.endsWith('/agency/profile')) return profileDown ? json({'code': 'X', 'message': 'down'}, 500) : json(profile());
    if (o.path.endsWith('/agency/logo')) { logo = idB; return json(profile()); }
    if (o.path.endsWith('/files/upload-url')) {
      if (readOnly) return json({'code': 'LOCAL_STORAGE_READ_ONLY', 'message': 'This local development server only reads the real storage and never writes to it, so pictures cannot be uploaded or changed here. Use the live INAIVO app for that.'}, 503);
      return storageDown ? json({'code': 'STORAGE_NOT_CONFIGURED', 'message': 'File storage is not set up on the INAIVO server yet.'}, 503)
          : json({'fileId': idB, 'bucket': 'agency-assets', 'path': 'logo/b.png', 'uploadUrl': 'http://storage.fake/put', 'token': 't', 'method': 'PUT', 'headers': {'Content-Type': 'image/png'}}, 201);
    }
    if (o.path.endsWith('/confirm')) return json({'id': idB, 'uploadStatus': 'UPLOADED'});
    if (o.path.endsWith('/files/download-urls')) {
      final ids = '${o.queryParameters['ids']}'.split(',');
      return json({'items': [for (final id in ids) {'fileId': id, 'url': 'http://files.fake/$id.png', 'expiresInSeconds': 3600}], 'missing': []});
    }
    if (o.uri.host == 'storage.fake') return json({});
    return json({'detail': 'Not Found'}, 404);
  }
  @override void close({bool force = false}) {}
}

final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');   // a real 1x1 picture

Future<void> tapText(WidgetTester t, String text) async { await t.ensureVisible(find.text(text)); await t.pumpAndSettle(); await t.tap(find.text(text)); await t.pumpAndSettle(); }

void main() {
  Future<Server> open(WidgetTester t, {Server? s}) async {
    s ??= Server();
    t.view.physicalSize = const Size(390, 1400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = s;
    await t.pumpWidget(ProviderScope(
      overrides: [authUserProvider.overrideWithValue(admin), dioProvider.overrideWithValue(dio), storageDioProvider.overrideWithValue(Dio()..httpClientAdapter = s),
        imagePickerProvider.overrideWithValue(() async => PickedFile('new.png', 'image/png', png))],
      child: const MaterialApp(home: Scaffold(body: AgencyScreen())),
    ));
    await t.pumpAndSettle();
    return s;
  }

  Finder stored(String id) => find.byWidgetPredicate((w) => w is StoredImage && w.fileId == id);

  testWidgets('a new logo replaces the old one on screen at once, with no restart', (t) async {
    final s = await open(t);
    expect(stored(idA), findsOneWidget);
    await tapText(t, 'Choose image');
    await tapText(t, 'Upload and use this logo');
    expect(s.logo, idB);
    expect(stored(idB), findsOneWidget);
    expect(stored(idA), findsNothing);                        // the old picture is never shown after a success
    expect(find.text('Agency logo updated.'), findsOneWidget);
    expect(s.calls.where((c) => c == 'GET /agency/profile').length, greaterThanOrEqualTo(2));   // it was fetched again from the server
  });

  testWidgets('a failed upload keeps the saved logo and says why', (t) async {
    final s = await open(t); s.storageDown = true;
    await tapText(t, 'Choose image');
    await tapText(t, 'Upload and use this logo');
    expect(s.logo, idA); expect(stored(idA), findsOneWidget);
    expect(find.textContaining('The logo was not changed. File storage is not set up'), findsOneWidget);
  });

  testWidgets('the read-only local server refuses the upload and the screen says exactly that, not "the server had a problem"', (t) async {
    final s = await open(t); s.readOnly = true;
    await tapText(t, 'Choose image');
    await tapText(t, 'Upload and use this logo');
    expect(s.logo, idA); expect(stored(idA), findsOneWidget);                              // nothing was saved and the old logo is still shown
    expect(find.textContaining('The logo was not changed. This local development server only reads the real storage'), findsOneWidget);
    expect(find.textContaining('had a problem'), findsNothing);
    expect(find.text('Agency logo updated.'), findsNothing);                               // no false success
    expect(s.calls.contains('PUT /agency/logo'), isFalse);                                 // the profile was never pointed at a file that was not stored
  });

  Future<void> pull(WidgetTester t) async { await t.fling(find.byType(SingleChildScrollView).first, const Offset(0, 500), 1200); await t.pumpAndSettle(); }

  testWidgets('pulling down fetches the latest saved profile and logo from the server', (t) async {
    final s = await open(t);
    expect(stored(idA), findsOneWidget);
    s.logo = idB;                                              // changed on another device
    await pull(t);
    expect(stored(idB), findsOneWidget); expect(stored(idA), findsNothing);
    expect(find.byIcon(Icons.refresh), findsNothing);
  });

  testWidgets('a failed pull says so and keeps what is on screen', (t) async {
    final s = await open(t); s.profileDown = true;
    await pull(t);
    expect(find.textContaining('Could not refresh'), findsOneWidget);
    expect(stored(idA), findsOneWidget);
  });
}
