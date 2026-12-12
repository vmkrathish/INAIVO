import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/api_failure.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/secure_storage.dart';

/// The whole session lifecycle against a fake API that behaves like the real one (backend/app/services/auth.py and api/deps.py):
/// login -> tokens saved -> /auth/me -> dashboard-class requests -> refresh (single-use rotation, reuse ends the whole session) -> retry with the NEW token.
/// Each role has its own permissions; a missing permission is 403 (never 401); 401 means "no valid token".
const _perms = <String, List<String>>{
  'ADMIN': ['dashboard:read', 'product:write', 'user:reset-password'],
  'OFFICE_STAFF': ['dashboard:read', 'product:write'],
  'SALESMAN': ['dashboard:read', 'product:write'],
  'CUSTOMER': ['dashboard:read'],
};

class Api401Server implements HttpClientAdapter {
  Api401Server(this.role);
  final String role;
  bool alive = true; int n = 0; String access = 'a0', refreshTok = 'r0';
  final used = <String>{}; final log = <String>[];   // "METHOD path token" per request, tokens as the short test names
  int refreshCalls = 0, reuseRejections = 0; Object? failWith; int? failStatus;
  Map<String, dynamic> get user => {'id': 'u1', 'fullName': 'T', 'email': null, 'phone': '9000000001', 'role': role, 'mustChangePassword': false, 'permissions': _perms[role]};

  void expireAccess() => access = 'a-rotated-away';   // the 15-minute token ran out: whatever the client holds no longer matches
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(Object d, [int s = 200]) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    final tok = (o.headers['Authorization'] as String?)?.replaceFirst('Bearer ', '');
    log.add('${o.method} ${o.path} ${tok ?? '-'}');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (failWith != null) throw failWith!;
    if (failStatus != null) return json({'code': 'X', 'message': 'boom'}, failStatus!);
    if (o.path.endsWith('/auth/login')) { alive = true; n++; access = 'a$n'; refreshTok = 'r$n'; return json({'accessToken': access, 'refreshToken': refreshTok, 'user': user}); }
    if (o.path.endsWith('/auth/refresh')) {
      refreshCalls++;
      final sent = (o.data as Map)['refreshToken'] as String;
      if (used.contains(sent)) { alive = false; reuseRejections++; return json({'code': 'UNAUTHORIZED', 'message': 'reuse'}, 401); }
      if (sent != refreshTok || !alive) return json({'code': 'UNAUTHORIZED', 'message': 'no'}, 401);
      used.add(sent); n++; access = 'a$n'; refreshTok = 'r$n';
      return json({'accessToken': access, 'refreshToken': refreshTok});
    }
    if (!alive || tok != access) return json({'code': 'UNAUTHORIZED', 'message': 'Authentication required'}, 401);
    if (o.path.endsWith('/auth/me')) return json(user);
    final need = o.path.endsWith('/approvals') ? 'product:write' : 'dashboard:read';
    return _perms[role]!.contains(need) ? json({'path': o.path}) : json({'code': 'FORBIDDEN', 'message': 'no'}, 403);
  }
  @override void close({bool force = false}) {}
}

class Store extends SecureTokenStore {
  String? access, refresh;
  @override Future<void> write({required String access, required String refresh}) async { this.access = access; this.refresh = refresh; }
  @override Future<String?> readAccessToken() async => access;
  @override Future<String?> readRefreshToken() async => refresh;
  @override Future<void> clear() async { access = null; refresh = null; }
}

ProviderContainer tab(Api401Server s, Store store) {
  SessionNotifier.openingHold = Duration.zero;
  final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
  c.read(dioProvider)..httpClientAdapter = s..options.baseUrl = 'http://fake/api/v1';
  addTearDown(c.dispose);
  return c;
}

void main() {
  for (final role in _perms.keys) {
    test('$role: sign in, the dashboard-class requests load, an expired token is refreshed once and the retry carries the NEW token', () async {
      final s = Api401Server(role), store = Store(), c = tab(s, store);
      final user = await c.read(authRepoProvider).signIn('9000000001', 'pw');
      expect(user.role, role);
      expect(store.access, 'a1');
      for (final p in ['/dashboard', '/agency/profile', '/notifications']) { expect((await c.read(apiProvider).map(p))['path'], p); }
      expect(s.refreshCalls, 0, reason: 'no refresh without a 401');

      s.expireAccess();                                                    // the access token ran out
      expect((await c.read(apiProvider).map('/dashboard'))['path'], '/dashboard');
      expect(s.refreshCalls, 1);
      final dash = s.log.where((l) => l.startsWith('GET /dashboard')).toList();
      expect(dash.last.endsWith(' a2'), isTrue, reason: 'the retry must carry the freshly issued token: ${dash.last}');
      expect(store.access, 'a2');
      if (role == 'CUSTOMER') {                                            // a missing permission is a 403 and never signs anyone out or refreshes
        final before = s.refreshCalls;
        await expectLater(c.read(apiProvider).map('/approvals'), throwsA(isA<ApiFailure>().having((f) => f.kind, 'kind', FailureKind.other)));
        expect(s.refreshCalls, before);
      } else {
        expect((await c.read(apiProvider).map('/approvals'))['path'], '/approvals');
      }
    });
  }

  test('five requests all receive 401 at once: ONE refresh, every request retried with the new token and succeeds', () async {
    final s = Api401Server('ADMIN'), store = Store(), c = tab(s, store);
    await c.read(authRepoProvider).signIn('9000000001', 'pw');
    s.expireAccess();
    final api = c.read(apiProvider);
    final r = await Future.wait([api.map('/dashboard'), api.map('/agency/profile'), api.map('/notifications'), api.map('/approvals'), api.map('/requests/counts')]);
    expect(r.length, 5);
    expect(s.refreshCalls, 1, reason: 'one shared refresh, not one per request');
    expect(s.reuseRejections, 0);
    expect(s.log.where((l) => l.startsWith('POST /auth/refresh')).length, 1);
  });

  test('two tabs hit the expired token at the same moment: the second finds the new token already saved and does not refresh again', () async {
    final s = Api401Server('ADMIN'), store = Store();
    final a = tab(s, store), b = tab(s, store);
    await a.read(authRepoProvider).signIn('9000000001', 'pw');
    s.expireAccess();
    await Future.wait([a.read(apiProvider).map('/dashboard'), b.read(apiProvider).map('/dashboard'), b.read(apiProvider).map('/notifications')]);
    expect(s.reuseRejections, 0, reason: 'a used refresh token must never be presented again (the server would end the session)');
    expect(s.alive, isTrue);
    expect(s.refreshCalls, 1);
  });

  test('refresh rotation: every refresh uses the newest refresh token, a long session of expiries never trips reuse detection', () async {
    final s = Api401Server('SALESMAN'), store = Store(), c = tab(s, store);
    await c.read(authRepoProvider).signIn('9000000001', 'pw');
    for (var i = 0; i < 5; i++) { s.expireAccess(); await c.read(apiProvider).map('/dashboard'); }
    expect(s.refreshCalls, 5);
    expect(s.reuseRejections, 0);
    expect(s.alive, isTrue);
  });

  test('reload with a valid session: restore signs in without a refresh; with an expired access token it refreshes once and signs in', () async {
    final s = Api401Server('OFFICE_STAFF'), store = Store();
    await tab(s, store).read(authRepoProvider).signIn('9000000001', 'pw');
    var reloaded = tab(s, store);                                           // a new page load: new container, same saved tokens
    await reloaded.read(sessionProvider.notifier).restore();
    expect(reloaded.read(sessionProvider).status, SessionStatus.signedIn);
    expect(s.refreshCalls, 0);
    s.expireAccess();
    reloaded = tab(s, store);
    await reloaded.read(sessionProvider.notifier).restore();
    expect(reloaded.read(sessionProvider).status, SessionStatus.signedIn);
    expect(s.refreshCalls, 1);
    expect((await reloaded.read(apiProvider).map('/dashboard'))['path'], '/dashboard');
  });

  test('a revoked session: restore signs out and clears the saved tokens; the dashboard does not loop on refresh', () async {
    final s = Api401Server('ADMIN'), store = Store(), c = tab(s, store);
    await c.read(authRepoProvider).signIn('9000000001', 'pw');
    s.alive = false;                                                        // revoked on the server (logout elsewhere, reuse detected, user suspended)
    await expectLater(c.read(apiProvider).map('/dashboard'), throwsA(isA<ApiFailure>()));
    expect(s.refreshCalls, 1, reason: 'one refresh attempt, then give up');
    expect(store.refresh, isNull, reason: 'the refused refresh token is cleared');
    await c.read(sessionProvider.notifier).unauthorizedSeen();
    // not signed in through the notifier in this test, so only the storage verdict is asserted
    expect(await c.read(authRepoProvider).sessionIsOver(), isTrue);
    final fresh = tab(s, store);
    await fresh.read(sessionProvider.notifier).restore();
    expect(fresh.read(sessionProvider).status, SessionStatus.signedOut);
  });

  test('network failure and server errors: the saved session is kept and no refresh is attempted', () async {
    final s = Api401Server('ADMIN'), store = Store(), c = tab(s, store);
    await c.read(authRepoProvider).signIn('9000000001', 'pw');
    s.failWith = DioException(requestOptions: RequestOptions(path: '/dashboard'), type: DioExceptionType.connectionError);
    await expectLater(c.read(apiProvider).map('/dashboard'), throwsA(isA<ApiFailure>().having((f) => f.kind, 'kind', FailureKind.network)));
    s.failWith = null; s.failStatus = 503;
    await expectLater(c.read(apiProvider).map('/dashboard'), throwsA(isA<ApiFailure>().having((f) => f.kind, 'kind', FailureKind.server)));
    s.failStatus = 500;
    await expectLater(c.read(apiProvider).map('/notifications'), throwsA(isA<ApiFailure>().having((f) => f.kind, 'kind', FailureKind.server)));
    expect(s.refreshCalls, 0, reason: 'no 401 was received, so no refresh');
    expect(store.refresh, 'r1');
    expect(await c.read(authRepoProvider).sessionIsOver(), isFalse);
    s.failStatus = null;
    expect((await c.read(apiProvider).map('/dashboard'))['path'], '/dashboard');   // and it recovers when the server does
  });

  test('every request carries its own correlation id and never a token in it', () async {
    final seen = <String>[];
    final s = Api401Server('ADMIN'), store = Store(), c = tab(s, store);
    c.read(dioProvider).interceptors.add(InterceptorsWrapper(onRequest: (o, h) { seen.add('${o.headers['X-Request-ID']}'); h.next(o); }));
    await c.read(authRepoProvider).signIn('9000000001', 'pw');
    s.expireAccess();
    await c.read(apiProvider).map('/dashboard');
    expect(seen.length, greaterThanOrEqualTo(3));
    expect(seen.toSet().length, seen.length, reason: 'the retry has an id of its own');
    for (final id in seen) { expect(RegExp(r'^[A-Za-z0-9-]{8,64}$').hasMatch(id), isTrue, reason: id); expect(id.contains('a1') && id.contains('r1'), isFalse); }
  });
}
