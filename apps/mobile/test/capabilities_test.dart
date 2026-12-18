import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/users/user_form_screen.dart';

const admin = AuthUser(id: '1', fullName: 'Scratch Admin', role: 'ADMIN', phone: '9100000001',
  permissions: ['user:read', 'user:create:staff', 'user:create:customer', 'user:update']);

/// A stand-in server: answers by path and records every write so the tests can inspect exactly what a form sends.
class FakeServer implements HttpClientAdapter {
  final Map<String, dynamic> users;
  final Object? capabilities;          // null → 404, like a server that predates the endpoint
  final writes = <RequestOptions>[];
  FakeServer({required this.users, this.capabilities});

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(Object data, [int status = 200]) => ResponseBody.fromString(jsonEncode(data), status, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.method != 'GET') { writes.add(o); return json({'id': 'u1'}); }
    final p = o.path;
    if (p.endsWith('/capabilities')) return capabilities == null ? json({'detail': 'Not Found'}, 404) : json(capabilities!);
    if (p.contains('/lookups/routes')) return json([{'id': 'r1', 'name': 'North'}]);
    if (p.contains('/lookups/vehicles')) return json(<dynamic>[]);
    if (p.contains('/users/')) return json(users);
    return json({'detail': 'Not Found'}, 404);
  }
  @override void close({bool force = false}) {}
}

Map<String, dynamic> salesman({bool all = false}) => {
  'id': 'u1', 'role': 'SALESMAN', 'fullName': 'Route Man', 'phone': '9300000002', 'email': null,
  'salesman': {'routeMode': all ? 'ALL' : 'SPECIFIC', 'routeId': all ? null : 'r1', 'vehicleId': null}, 'customer': null,
};
Map<String, dynamic> customer({bool located = false}) => {
  'id': 'u1', 'role': 'CUSTOMER', 'fullName': 'Shop Owner', 'phone': '9400000003', 'email': null, 'salesman': null,
  'customer': {'shopName': 'Corner Store', 'ownerName': 'Shop Owner', 'address': '1 Main Road', 'city': 'Chennai', 'postalCode': '600001',
    'gstin': null, 'creditLimit': '0', 'routeId': 'r1', 'latitude': located ? '13.082700' : null, 'longitude': located ? '80.270700' : null},
};

Future<FakeServer> openEditForm(WidgetTester t, {required Map<String, dynamic> user, Object? capabilities}) async {
  t.view.physicalSize = const Size(1280, 2400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  final server = FakeServer(users: user, capabilities: capabilities);
  final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = server;
  await t.pumpWidget(ProviderScope(
    overrides: [authUserProvider.overrideWithValue(admin), dioProvider.overrideWithValue(dio)],
    child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SizedBox(height: 2300, child: UserFormScreen(id: 'u1'))))),
  ));
  await t.pumpAndSettle();
  return server;
}

Future<Map<String, dynamic>> saveAndRead(WidgetTester t, FakeServer s) async {
  await t.ensureVisible(find.text('Save changes'));
  await t.tap(find.text('Save changes'));
  await t.pumpAndSettle();
  expect(s.writes, hasLength(1));
  return (s.writes.single.data as Map).cast<String, dynamic>();
}

void main() {
  group('server without migration 0008 (no /capabilities endpoint)', () {
    testWidgets('salesman form hides All Routes and never sends routeMode', (t) async {
      final s = await openEditForm(t, user: salesman(all: true), capabilities: null);
      expect(find.textContaining('All Routes (every active route'), findsNothing);
      final body = await saveAndRead(t, s);
      expect(body.containsKey('routeMode'), isFalse);
    });

    testWidgets('customer form hides the shop map and never sends latitude, longitude or clearLocation', (t) async {
      final s = await openEditForm(t, user: customer(located: true), capabilities: null);
      expect(find.textContaining('Shop map locations are not available'), findsOneWidget);
      final body = await saveAndRead(t, s);
      for (final k in ['latitude', 'longitude', 'clearLocation', 'routeMode']) { expect(body.containsKey(k), isFalse, reason: k); }
    });
  });

  group('server reporting both features off', () {
    testWidgets('the same hidden behaviour applies', (t) async {
      final s = await openEditForm(t, user: customer(located: true), capabilities: {'routeScope': false, 'shopLocation': false});
      expect(find.textContaining('Shop map locations are not available'), findsOneWidget);
      final body = await saveAndRead(t, s);
      expect(body.keys.where((k) => ['latitude', 'longitude', 'clearLocation'].contains(k)), isEmpty);
    });
  });

  group('server with migration 0008', () {
    testWidgets('salesman form has no route field: every salesman works every active route, so no route fields are sent', (t) async {
      final s = await openEditForm(t, user: salesman(all: true), capabilities: {'routeScope': true, 'shopLocation': true});
      expect(find.textContaining('All Routes'), findsNothing);
      expect(find.textContaining('can view all active routes'), findsOneWidget);
      final body = await saveAndRead(t, s);
      expect(body.keys.where((k) => ['routeMode', 'routeId', 'clearRoute'].contains(k)), isEmpty);
    });

    testWidgets('customer form shows the map section and sends the saved coordinates', (t) async {
      final s = await openEditForm(t, user: customer(located: true), capabilities: {'routeScope': true, 'shopLocation': true});
      expect(find.textContaining('Shop map locations are not available'), findsNothing);
      expect(find.textContaining('Shop location (optional)'), findsOneWidget);
      final body = await saveAndRead(t, s);
      expect(body['latitude'], closeTo(13.0827, 1e-6));
      expect(body['longitude'], closeTo(80.2707, 1e-6));
    });
  });
}
