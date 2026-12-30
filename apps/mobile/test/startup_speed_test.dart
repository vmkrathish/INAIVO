import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/secure_storage.dart';
import 'package:inaivo/features/dashboard/customer_dashboard.dart';
import 'package:inaivo/features/dashboard/dashboard_screen.dart';
import 'package:inaivo/features/dashboard/role_dashboards.dart';

import 'role_parity_test.dart' show Server, host, size;

/// An access token that expires [fromNow] from now. Unsigned: the app only reads the expiry; the server is what checks tokens.
String token(Duration fromNow) => 'h.${base64Url.encode(utf8.encode(jsonEncode({'exp': DateTime.now().add(fromNow).millisecondsSinceEpoch ~/ 1000}))).replaceAll('=', '')}.s';

class Store extends SecureTokenStore {
  String? access, refresh;
  Store(this.access, this.refresh);
  @override Future<String?> readAccessToken() async => access;
  @override Future<String?> readRefreshToken() async => refresh;
  @override Future<void> write({required String access, required String refresh}) async { this.access = access; this.refresh = refresh; }
  @override Future<void> clear() async { access = null; refresh = null; }
}

const account = {'id': 'u1', 'fullName': 'Admin One', 'role': 'ADMIN', 'phone': '9000000001', 'permissions': <String>[]};

Future<(AuthUser?, Server, Store)> restore(String access, Map<String, Object> routes) async {
  final server = Server(routes), store = Store(access, 'r' * 30);
  final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
  addTearDown(c.dispose);
  c.read(dioProvider).httpClientAdapter = server;
  return (await c.read(authRepoProvider).restore(), server, store);
}

List<String> paths(Server s) => [for (final c in s.calls) '${c.method} ${c.path}'];

void main() {
  test('two checks at once share ONE refresh', () async {
    final server = Server({'POST /auth/refresh': {'accessToken': 'new-access', 'refreshToken': 'n' * 30, 'user': account}}), store = Store(token(const Duration(hours: -1)), 'r' * 30);
    final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
    addTearDown(c.dispose);
    c.read(dioProvider).httpClientAdapter = server;
    final repo = c.read(authRepoProvider);
    final both = await Future.wait([repo.restore(), repo.restore()]);
    expect(both.map((u) => u?.id), ['u1', 'u1']);
    expect(paths(server), ['POST /auth/refresh']);
  });

  for (final role in ['ADMIN', 'OFFICE_STAFF', 'SALESMAN', 'CUSTOMER']) {
    test('$role: the refresh reply restores the right role, and a forced password change is kept', () async {
      final (u, _, _) = await restore(token(const Duration(hours: -1)), {'POST /auth/refresh': {'accessToken': 'a-$role', 'refreshToken': 'n' * 30, 'user': {...account, 'role': role, 'mustChangePassword': true}}});
      expect(u?.role, role);
      expect(u?.mustChangePassword, isTrue);
    });

    testWidgets('$role: its own dashboard opens before any figure has arrived', (t) async {
      size(t, 420, 2000);
      final me = AuthUser(id: 'u1', fullName: 'Person One', role: role, phone: '9000000001', permissions: const ['order:create', 'order:read', 'dashboard:read']);
      await t.pumpWidget(host(const DashboardScreen(), me, _Never()));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(OfficeDashboard), role == 'OFFICE_STAFF' ? findsOneWidget : findsNothing);
      expect(find.byType(SalesmanDashboard), role == 'SALESMAN' ? findsOneWidget : findsNothing);
      expect(find.byType(CustomerDashboardScreen), role == 'CUSTOMER' ? findsOneWidget : findsNothing);
      if (role != 'CUSTOMER') expect(find.text('Create Bill'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }

  for (final (name, adapter, live) in [
    ('no network, live token', _Down(Server({})) as HttpClientAdapter, true),
    ('no network, expired token', _Down(Server({})) as HttpClientAdapter, false),
    ('server error 503, expired token', _Status(503) as HttpClientAdapter, false),
    ('rate limited 429, expired token', _Status(429) as HttpClientAdapter, false),
  ]) {
    test('$name: offline with the session kept, never signed in', () async {
      final store = Store(token(live ? const Duration(minutes: 10) : const Duration(hours: -1)), 'r' * 30);
      final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
      addTearDown(c.dispose);
      c.read(dioProvider).httpClientAdapter = adapter;
      c.read(sessionProvider);
      for (var i = 0; i < 200 && c.read(sessionProvider).status == SessionStatus.checking; i++) { await Future<void>.delayed(const Duration(milliseconds: 20)); }
      expect(c.read(sessionProvider).status, SessionStatus.offline);
      expect(c.read(sessionProvider).user, isNull);
      expect(store.refresh, isNotNull);
    });
  }

  testWidgets('an answer that arrives after the 90 seconds changes nothing until Retry', (t) async {
    final repo = _Late(), n = SessionNotifier(repo);
    await t.pump(const Duration(seconds: 91));
    expect(n.debugState.status, SessionStatus.offline);
    repo.gate.complete(AuthUser.fromJson(account));
    await t.pump(const Duration(seconds: 1));
    expect(n.debugState.status, SessionStatus.offline);
    expect(n.debugState.user, isNull);
    n.dispose();
  });

  testWidgets('a check that never answers ends in Retry, not an endless splash', (t) async {
    final n = SessionNotifier(_Hangs());
    await t.pump(const Duration(seconds: 89));
    expect(n.debugState.status, SessionStatus.checking);
    await t.pump(const Duration(seconds: 2));
    expect(n.debugState.status, SessionStatus.offline);
    n.dispose();
  });

  test('expiry is read from the token; anything unreadable is left to the server', () {
    expect(accessTokenExpired(token(const Duration(minutes: -1))), isTrue);
    expect(accessTokenExpired(token(const Duration(seconds: 10))), isTrue);
    expect(accessTokenExpired(token(const Duration(minutes: 10))), isFalse);
    expect(accessTokenExpired('not-a-token'), isFalse);
  });

  test('an expired saved session is restored with ONE request', () async {
    final (u, server, store) = await restore(token(const Duration(hours: -1)), {'POST /auth/refresh': {'accessToken': 'new-access', 'refreshToken': 'n' * 30, 'user': account}});
    expect(u?.fullName, 'Admin One');
    expect(paths(server), ['POST /auth/refresh']);
    expect(store.access, 'new-access');
  });

  test('a live saved session is still checked with the server, with one request', () async {
    final (u, server, _) = await restore(token(const Duration(minutes: 10)), {'/auth/me': account});
    expect(u?.id, 'u1');
    expect(paths(server), ['GET /auth/me']);
  });

  test('an expired token never signs anyone in on its own: no server answer, no account, session kept', () async {
    final server = Server({}), store = Store(token(const Duration(hours: -1)), 'r' * 30);
    final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
    addTearDown(c.dispose);
    c.read(dioProvider).httpClientAdapter = _Down(server);
    await expectLater(c.read(authRepoProvider).restore(), throwsA(anything));
    expect(store.refresh, isNotNull);
  });

  test('a refused refresh ends the session', () async {
    final store = Store(token(const Duration(hours: -1)), 'r' * 30);
    final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
    addTearDown(c.dispose);
    c.read(dioProvider).httpClientAdapter = _Refuse();
    expect(await c.read(authRepoProvider).restore(), isNull);
    expect(store.refresh, isNull);
  });
}

class _Down implements HttpClientAdapter {
  final Server inner;
  _Down(this.inner);
  @override Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async => throw DioException.connectionError(requestOptions: o, reason: 'down');
  @override void close({bool force = false}) {}
}

class _Status implements HttpClientAdapter {
  final int status;
  _Status(this.status);
  @override Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async =>
      ResponseBody.fromString('{"code":"X","message":"x"}', status, headers: {Headers.contentTypeHeader: ['application/json']});
  @override void close({bool force = false}) {}
}

class _Late implements AuthApi {
  final gate = Completer<AuthUser?>();
  @override Future<AuthUser?> restore() => gate.future;
  @override Future<AuthUser> signIn(String identifier, String password) => Completer<AuthUser>().future;
  @override Future<void> signOut() async {}
  @override Future<bool> sessionIsOver() async => false;
}

class _Refuse implements HttpClientAdapter {
  @override Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async =>
      ResponseBody.fromString('{"code":"UNAUTHORIZED","message":"Invalid refresh token"}', 401, headers: {Headers.contentTypeHeader: ['application/json']});
  @override void close({bool force = false}) {}
}

/// A server that never answers.
class _Never extends Server {
  _Never() : super({});
  @override Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) => Completer<ResponseBody>().future;
}

class _Hangs implements AuthApi {
  @override Future<AuthUser?> restore() => Completer<AuthUser?>().future;
  @override Future<AuthUser> signIn(String identifier, String password) => Completer<AuthUser>().future;
  @override Future<void> signOut() async {}
  @override Future<bool> sessionIsOver() async => false;
}
