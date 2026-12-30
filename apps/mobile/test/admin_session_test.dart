import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/secure_storage.dart';
import 'package:inaivo/routing/router.dart';

/// Regression for "Admin signs in, then is thrown back to the sign-in page before the dashboard loads".
/// The real AuthRepository, token store contract, Dio interceptor, session notifier and router run against a fake server;
/// only the network and the platform keychain are replaced.
const _adminJson = {
  'id': 'a1', 'fullName': 'Admin', 'email': null, 'phone': '9000000001', 'role': 'ADMIN', 'mustChangePassword': false,
  'permissions': ['inventory:read', 'inventory:write', 'inventory:approve', 'product:write', 'product:approve', 'user:create:staff', 'user:read:customer', 'dashboard:read'],
};

const _dashboard = {
  'products': {'total': 10, 'approved': 8, 'pending': 1, 'inactive': 1, 'rejected': 0},
  'people': {'customers': 3, 'officeStaff': 1, 'salesmen': 1},
  'stock': {'godownPieces': 2400, 'godownCases': 100, 'godownLoosePieces': 0, 'lowStockCount': 0, 'lowStockThresholdCases': 5, 'lowStock': <dynamic>[], 'byCategory': <dynamic>[]},
  'approvals': {'total': 0, 'products': 0, 'prices': 0, 'changeRequests': 0},
  'sales': {'collectedTotal': 0, 'hasData': false, 'invoicedTotal': 0, 'orders': 0, 'payments': 0},
  'bestSellers': <dynamic>[],
  'recentActivity': <dynamic>[],
};

class MemoryStore extends SecureTokenStore {
  String? access, refresh;
  @override Future<void> write({required String access, required String refresh}) async { this.access = access; this.refresh = refresh; }
  @override Future<String?> readAccessToken() async => access;
  @override Future<String?> readRefreshToken() async => refresh;
  @override Future<String?> readUser() async => null;
  @override Future<void> writeUser(String json) async {}
  @override Future<void> clear() async { access = null; refresh = null; }
}

class FakeServer implements HttpClientAdapter {
  int dashboardStatus = 200; int refreshStatus = 200;
  final calls = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add(o);
    ResponseBody json(Object d, [int s = 200]) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    final p = o.path;
    if (p.endsWith('/auth/login')) return json({'accessToken': 'access-1', 'refreshToken': 'refresh-1', 'user': _adminJson});
    if (p.endsWith('/auth/refresh')) return refreshStatus == 200 ? json({'accessToken': 'access-2', 'refreshToken': 'refresh-2'}) : json({'code': 'UNAUTHORIZED', 'message': 'no'}, refreshStatus);
    if (p.endsWith('/auth/me')) return o.headers['Authorization'] == null ? json({'code': 'UNAUTHORIZED', 'message': 'Authentication required'}, 401) : json(_adminJson);
    if (dashboardStatus != 200) return json({'code': dashboardStatus == 401 ? 'UNAUTHORIZED' : 'ERR', 'message': 'x'}, dashboardStatus);
    if (p.endsWith('/dashboard')) return json(_dashboard);
    if (p.endsWith('/approvals/count') || p.contains('/approvals')) return json({'total': 0, 'products': 0, 'prices': 0, 'changeRequests': 0});
    if (p.contains('/notifications')) return json(<dynamic>[]);
    return json(<dynamic>[]);
  }
  @override void close({bool force = false}) {}
  Iterable<RequestOptions> get dashboardCalls => calls.where((c) => !c.path.contains('/auth/'));
}

ProviderContainer _container(FakeServer server, MemoryStore store) {
  final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = server;
  // The same interceptor the app uses (token attach + one refresh on 401) comes from dioProvider; reuse it over the fake adapter.
  final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
  final real = c.read(dioProvider);
  real.httpClientAdapter = server;
  real.options.baseUrl = dio.options.baseUrl;
  addTearDown(c.dispose);
  return c;
}

Future<void> _pump(WidgetTester t, ProviderContainer c) async {
  t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  await t.pumpWidget(UncontrolledProviderScope(container: c, child: Consumer(builder: (_, ref, __) => MaterialApp.router(routerConfig: ref.watch(routerProvider)))));
  await t.pump(const Duration(seconds: 1)); await t.pumpAndSettle();
}

String _path(ProviderContainer c) => c.read(routerProvider).routeInformationProvider.value.uri.path;

Future<void> _signIn(WidgetTester t) async {
  await t.enterText(find.byType(TextField).at(0), '9000000001');
  await t.enterText(find.byType(TextField).at(1), 'Some-Password-1');
  await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
  await t.pump(); await t.pump(const Duration(seconds: 1)); await t.pumpAndSettle();
}

void main() {
  testWidgets('Admin signs in, the role and permissions load, and the dashboard stays open (no bounce to sign-in)', (t) async {
    final server = FakeServer(), store = MemoryStore(), c = _container(server, store);
    await _pump(t, c);
    expect(_path(c), '/sign-in');

    await _signIn(t);

    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    final u = c.read(authUserProvider)!;
    expect(u.role, 'ADMIN');
    expect(u.can('inventory:approve'), isTrue);       // Admin-only permissions came through from the server
    expect(u.can('user:create:staff'), isTrue);
    expect(store.access, 'access-1');                  // both tokens were stored
    expect(store.refresh, 'refresh-1');
    expect(_path(c), '/');                             // on the dashboard, not back at /sign-in
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsNothing);
    // Every dashboard request carried the access token: a request that loses it is answered 401 and ends the session.
    expect(server.dashboardCalls, isNotEmpty);
    for (final call in server.dashboardCalls) { expect(call.headers['Authorization'], 'Bearer access-1', reason: call.path); }
  });

  testWidgets('a saved session is restored on the next start: /auth/me loads the Admin, no sign-in screen', (t) async {
    final server = FakeServer(), store = MemoryStore()..access = 'access-1'..refresh = 'refresh-1', c = _container(server, store);
    await _pump(t, c);
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    expect(c.read(authUserProvider)!.role, 'ADMIN');
    expect(c.read(authUserProvider)!.can('inventory:approve'), isTrue);
    expect(_path(c), '/');
    expect(server.calls.where((x) => x.path.endsWith('/auth/me')), isNotEmpty);
  });

  testWidgets('the server rejecting the session and its refresh token sends the person to sign-in (the one valid reason)', (t) async {
    final server = FakeServer(), store = MemoryStore(), c = _container(server, store);
    await _pump(t, c);
    await _signIn(t);
    expect(_path(c), '/');
    server.dashboardStatus = 401; server.refreshStatus = 401;
    c.read(sessionProvider.notifier).expired();
    await t.pumpAndSettle();
    expect(_path(c), '/sign-in');
  });

  testWidgets('a server error (5xx) while the dashboard loads does not sign the Admin out', (t) async {
    final server = FakeServer()..dashboardStatus = 503, store = MemoryStore(), c = _container(server, store);
    await _pump(t, c);
    await _signIn(t);
    await t.pump(const Duration(seconds: 1)); await t.pumpAndSettle();
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    expect(_path(c), '/');
  });

  testWidgets('addresses the web redirects (/sales, /orders/new go to Create Bill; /settings/profile) and unknown addresses land where the web sends them', (t) async {
    final server = FakeServer(), store = MemoryStore(), c = _container(server, store);
    await _pump(t, c); await _signIn(t);
    for (final (from, to) in [('/sales', '/create-bill'), ('/orders/new', '/create-bill'), ('/settings/profile', '/my-profile'), ('/no-such-page', '/')]) {
      c.read(routerProvider).go(from); await t.pumpAndSettle();
      expect(_path(c), to, reason: from);
      expect(t.takeException(), isNull, reason: from);
    }
  });
}
