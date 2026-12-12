import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/secure_storage.dart';

/// Regression for "login is accepted, then the person is signed out within seconds".
/// The backend rotates the refresh token on every use and ends the WHOLE session when a used token is presented again (services/auth.py).
/// This fake server behaves the same way: an access token is only good while its session is alive, a refresh token only once.
const _user = {'id': 'a1', 'fullName': 'Admin', 'email': null, 'phone': '9000000001', 'role': 'ADMIN', 'mustChangePassword': false, 'permissions': ['dashboard:read']};

class RotatingServer implements HttpClientAdapter {
  var sessionAlive = true; var n = 0;
  final used = <String>{}; var validRefresh = 'r0'; var validAccess = 'a-expired-is-not-valid';
  int refreshCalls = 0, rejectedRefreshes = 0; bool failRefreshWithNetwork = false;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(Object d, [int s = 200]) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.path.endsWith('/auth/refresh')) {
      refreshCalls++;
      await Future<void>.delayed(const Duration(milliseconds: 30));          // a slow network: the window in which a second refresh could start
      if (failRefreshWithNetwork) throw DioException(requestOptions: o, type: DioExceptionType.connectionError);
      final sent = (o.data as Map)['refreshToken'] as String;
      if (used.contains(sent)) { sessionAlive = false; rejectedRefreshes++; return json({'code': 'UNAUTHORIZED', 'message': 'reuse'}, 401); }   // theft rule: the whole session ends
      if (sent != validRefresh || !sessionAlive) { rejectedRefreshes++; return json({'code': 'UNAUTHORIZED', 'message': 'no'}, 401); }
      used.add(sent); n++; validRefresh = 'r$n'; validAccess = 'a$n';
      return json({'accessToken': validAccess, 'refreshToken': validRefresh});
    }
    final tok = (o.headers['Authorization'] as String?)?.replaceFirst('Bearer ', '');
    if (o.path.endsWith('/auth/me')) return sessionAlive && tok == validAccess ? json(_user) : json({'code': 'UNAUTHORIZED', 'message': 'x'}, 401);
    return sessionAlive && tok == validAccess ? json(<dynamic>[]) : json({'code': 'UNAUTHORIZED', 'message': 'x'}, 401);
  }
  @override void close({bool force = false}) {}
}

class MemoryStore extends SecureTokenStore {
  String? access, refresh;
  @override Future<void> write({required String access, required String refresh}) async { this.access = access; this.refresh = refresh; }
  @override Future<String?> readAccessToken() async => access;
  @override Future<String?> readRefreshToken() async => refresh;
  @override Future<void> clear() async { access = null; refresh = null; }
}

ProviderContainer _client(RotatingServer s, MemoryStore store) {
  final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
  c.read(dioProvider)..httpClientAdapter = s..options.baseUrl = 'http://fake/api/v1';
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('two clients restoring the same expired session at once refresh ONCE: nobody is signed out', () async {
    final server = RotatingServer(), store = MemoryStore()..access = 'old-expired'..refresh = 'r0';
    final a = _client(server, store), b = _client(server, store);           // e.g. two session notifiers in one page
    final results = await Future.wait([a.read(authRepoProvider).restore(), b.read(authRepoProvider).restore()]);
    expect(results.every((u) => u != null), isTrue, reason: 'the session must survive');
    expect(server.sessionAlive, isTrue, reason: 'a used refresh token must never be presented again');
    expect(server.refreshCalls, 1);
    expect(store.refresh, isNotNull);
  });

  test('a restore and a request that got a 401 at the same moment share one refresh', () async {
    final server = RotatingServer(), store = MemoryStore()..access = 'old-expired'..refresh = 'r0';
    final c = _client(server, store);
    final api = c.read(dioProvider);
    final user = c.read(authRepoProvider).restore();
    final other = api.get<dynamic>('/dashboard');
    expect((await user) != null, isTrue);
    expect((await other).statusCode, 200);
    expect(server.sessionAlive, isTrue);
    expect(server.refreshCalls, 1);
  });

  test('another tab already refreshed: the new saved token is used and the rotated refresh token is not sent again', () async {
    // Tab B's request was refused for the old access token; meanwhile tab A refreshed and saved a1 / r1 in the storage both tabs share.
    final server = RotatingServer()..used.add('r0')..validRefresh = 'r1'..validAccess = 'a1';
    final store = MemoryStore()..access = 'a1'..refresh = 'r1';
    final c = _client(server, store);
    final fresh = await refreshSession(c.read(dioProvider), store, rejected: 'old-expired');
    expect(fresh, 'a1');
    expect(server.refreshCalls, 0, reason: 'a second refresh would rotate (or reuse) the token tab A just saved');
    expect(server.sessionAlive, isTrue);
  });

  test('when the saved access token is the very one that was refused, a refresh IS made (nobody refreshed yet)', () async {
    final server = RotatingServer(), store = MemoryStore()..access = 'old-expired'..refresh = 'r0';
    final c = _client(server, store);
    expect(await refreshSession(c.read(dioProvider), store, rejected: 'old-expired'), 'a1');
    expect(server.refreshCalls, 1);
    expect(store.refresh, 'r1');
  });

  test('a network failure while refreshing keeps the saved session (the person is not signed out)', () async {
    final server = RotatingServer()..failRefreshWithNetwork = true, store = MemoryStore()..access = 'old-expired'..refresh = 'r0';
    final c = _client(server, store);
    await expectLater(c.read(authRepoProvider).restore(), throwsA(isA<Exception>()));
    expect(store.refresh, 'r0');
    expect(store.access, isNotNull);
  });

  test('a session the server really ended signs out safely and clears the saved tokens', () async {
    final server = RotatingServer()..sessionAlive = false, store = MemoryStore()..access = 'old-expired'..refresh = 'r0';
    final c = _client(server, store);
    expect(await c.read(authRepoProvider).restore(), isNull);
    expect(store.access, isNull);
    expect(store.refresh, isNull);
  });
}
