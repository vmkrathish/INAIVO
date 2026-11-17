import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/geo_service.dart';
import 'package:inaivo/features/users/user_form_screen.dart';
import 'package:latlong2/latlong.dart';

const admin = AuthUser(id: '1', fullName: 'Scratch Admin', role: 'ADMIN', phone: '9100000001',
  permissions: ['user:read', 'user:create:staff', 'user:create:customer', 'user:update', 'user:update:customer']);

class _Server implements HttpClientAdapter {
  final Map<String, dynamic> user; final writes = <RequestOptions>[]; final geoCalls = <String>[];
  _Server(this.user);
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(Object data, [int status = 200]) => ResponseBody.fromString(jsonEncode(data), status, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.path.contains('/geo')) { geoCalls.add(o.path); return json({'detail': 'Not Found'}, 404); }
    if (o.method != 'GET') { writes.add(o); return json({'id': 'u1'}); }
    if (o.path.endsWith('/capabilities')) return json({'routeScope': true, 'shopLocation': true});
    if (o.path.contains('/lookups/')) return json(<dynamic>[]);
    if (o.path.contains('/users/')) return json(user);
    return json({'detail': 'Not Found'}, 404);
  }
  @override void close({bool force = false}) {}
}

class _Locator implements DeviceLocator {
  LatLng at = const LatLng(9.9252, 78.1198);
  @override Future<LatLng> current() async => at;
}

Map<String, dynamic> _customer({String address = '1 Main Road', String? lat, String? lng}) => {
  'id': 'u1', 'role': 'CUSTOMER', 'fullName': 'Shop Owner', 'phone': '9400000003', 'email': null, 'salesman': null,
  'customer': {'shopName': 'Corner Store', 'ownerName': 'Shop Owner', 'address': address, 'city': 'Chennai', 'postalCode': '600001', 'gstin': null, 'creditLimit': '0', 'routeId': null, 'latitude': lat, 'longitude': lng},
};

const _full = '12, Salem Main Road, Near the Temple, Kallakurichi';
final _addressField = find.widgetWithText(TextFormField, 'Address *');
String _address(WidgetTester t) => t.widget<TextFormField>(_addressField).controller!.text;
String _lat(WidgetTester t) => t.widget<TextField>(find.widgetWithText(TextField, 'Latitude')).controller!.text;
String _lng(WidgetTester t) => t.widget<TextField>(find.widgetWithText(TextField, 'Longitude')).controller!.text;
Future<void> _type(WidgetTester t, Finder f, String v) async { await t.ensureVisible(f); await t.enterText(f, v); await t.pump(); }
Future<void> _gps(WidgetTester t, _Locator loc, LatLng at) async {
  loc.at = at; final b = find.byKey(const ValueKey('use-current-location'));
  await t.ensureVisible(b); await t.tap(b); await t.pump(); await t.pump(const Duration(milliseconds: 100)); await t.pump(const Duration(seconds: 2));
}

Future<(_Server, _Locator)> _open(WidgetTester t, {required bool create, Map<String, dynamic>? user}) async {
  t.view.physicalSize = const Size(1280, 3200); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  final server = _Server(user ?? _customer()), loc = _Locator();
  final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = server;
  await t.pumpWidget(ProviderScope(overrides: [authUserProvider.overrideWithValue(admin), dioProvider.overrideWithValue(dio)],
    child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SizedBox(height: 3100, child: UserFormScreen(id: create ? null : 'u1', initialRole: create ? 'CUSTOMER' : null, locator: loc)))))));
  await t.pumpAndSettle();
  if (create) {
    await _type(t, find.widgetWithText(TextFormField, 'Full name *'), 'Shop Person'); await _type(t, find.widgetWithText(TextFormField, 'Phone number *'), '9876543210');
    await _type(t, find.widgetWithText(TextFormField, 'Shop name *'), 'Corner Store'); await _type(t, find.widgetWithText(TextFormField, 'Owner name *'), 'Owner');
    await _type(t, find.widgetWithText(TextFormField, 'City *'), 'Chennai'); await _type(t, find.widgetWithText(TextFormField, 'PIN code *'), '600001');
  }
  return (server, loc);
}

Future<Map<String, dynamic>> _save(WidgetTester t, _Server s, {required bool create}) async {
  final b = find.text(create ? 'Create customer' : 'Save changes');
  await t.ensureVisible(b); await t.tap(b); await t.pumpAndSettle();
  expect(s.writes, hasLength(1));
  return (s.writes.single.data as Map).cast<String, dynamic>();
}

void main() {
  for (final create in [true, false]) {
    final mode = create ? 'Create customer' : 'Edit customer';
    group(mode, () {
      testWidgets('1. a typed address survives choosing different map locations', (t) async {
        final (s, loc) = await _open(t, create: create); await _type(t, _addressField, _full);
        await _gps(t, loc, const LatLng(11.7401, 78.9594)); await _gps(t, loc, const LatLng(13.0827, 80.2707));
        expect(_address(t), _full); expect(_lat(t), '13.082700'); expect(s.geoCalls, isEmpty);
      });

      testWidgets('2. choosing a pin without an address leaves the address empty', (t) async {
        final (s, loc) = await _open(t, create: create); await _type(t, _addressField, '');
        await _gps(t, loc, const LatLng(11.7401, 78.9594));
        expect(_address(t), ''); expect(_lat(t), '11.740100'); expect(s.geoCalls, isEmpty);
      });

      testWidgets('3. the current location updates the coordinates but not the address', (t) async {
        final (_, loc) = await _open(t, create: create); await _type(t, _addressField, _full);
        await _gps(t, loc, const LatLng(9.9252, 78.1198));
        expect(_lat(t), '9.925200'); expect(_lng(t), '78.119800'); expect(_address(t), _full);
      });

      testWidgets('4. moving the pin several times never changes the address', (t) async {
        final (s, loc) = await _open(t, create: create); await _type(t, _addressField, _full);
        for (final p in const [LatLng(11.1, 78.1), LatLng(12.2, 79.2), LatLng(13.3, 80.3), LatLng(10.4, 77.4)]) { await _gps(t, loc, p); expect(_address(t), _full); }
        await _type(t, find.widgetWithText(TextField, 'Latitude'), '12.5'); await _type(t, find.widgetWithText(TextField, 'Longitude'), '79.5');
        await t.pump(const Duration(seconds: 2));
        expect(_address(t), _full); expect(s.geoCalls, isEmpty);
      });

      testWidgets('6. an address with no coordinates is saved without coordinates', (t) async {
        final (s, _) = await _open(t, create: create); await _type(t, _addressField, _full);
        if (!create) { await t.ensureVisible(find.text('Clear location')); } // an existing customer here has no pin
        final body = await _save(t, s, create: create);
        expect(body['address'], _full); expect(body.containsKey('latitude'), isFalse); expect(body.containsKey('longitude'), isFalse);
      });

      testWidgets('8. both values entered independently are both saved as entered', (t) async {
        final (s, loc) = await _open(t, create: create); await _type(t, _addressField, _full); await _gps(t, loc, const LatLng(13.0827, 80.2707));
        final body = await _save(t, s, create: create);
        expect(body['address'], _full); expect(body['latitude'], closeTo(13.0827, 1e-6)); expect(body['longitude'], closeTo(80.2707, 1e-6));
      });

      testWidgets('7. coordinates with no address: the address stays empty and required; typing it completes the save', (t) async {
        final (s, loc) = await _open(t, create: create); await _type(t, _addressField, ''); await _gps(t, loc, const LatLng(13.0827, 80.2707));
        final b = find.text(create ? 'Create customer' : 'Save changes'); await t.ensureVisible(b); await t.tap(b); await t.pumpAndSettle();
        expect(find.text('Enter address'), findsOneWidget); expect(s.writes, isEmpty); expect(_address(t), ''); expect(_lat(t), '13.082700');
        await _type(t, _addressField, _full);
        final body = await _save(t, s, create: create);
        expect(body['address'], _full); expect(body['latitude'], closeTo(13.0827, 1e-6));
      });
    });
  }

  group('Edit customer: stored values load independently', () {
    testWidgets('5. address and coordinates both load, and each changes without touching the other', (t) async {
      final (s, loc) = await _open(t, create: false, user: _customer(address: '7 Old Street, Salem', lat: '12.500000', lng: '79.250000'));
      expect(_address(t), '7 Old Street, Salem'); expect(_lat(t), '12.500000'); expect(_lng(t), '79.250000');
      await _gps(t, loc, const LatLng(11.7401, 78.9594));
      expect(_address(t), '7 Old Street, Salem');                    // moving the pin leaves the address alone
      await _type(t, _addressField, '9 New Street, Salem');
      expect(_lat(t), '11.740100');                                   // editing the address leaves the pin alone
      final body = await _save(t, s, create: false);
      expect(body['address'], '9 New Street, Salem'); expect(body['latitude'], closeTo(11.7401, 1e-6)); expect(body['longitude'], closeTo(78.9594, 1e-6));
      expect(s.geoCalls, isEmpty);
    });

    testWidgets('5b. editing only the address keeps the stored coordinates unchanged', (t) async {
      final (s, _) = await _open(t, create: false, user: _customer(address: '7 Old Street, Salem', lat: '12.500000', lng: '79.250000'));
      await _type(t, _addressField, '9 New Street, Salem');
      final body = await _save(t, s, create: false);
      expect(body['address'], '9 New Street, Salem'); expect(body['latitude'], closeTo(12.5, 1e-6)); expect(body['longitude'], closeTo(79.25, 1e-6));
      expect(body.containsKey('clearLocation'), isFalse);
    });
  });
}
