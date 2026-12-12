import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/api_failure.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/secure_storage.dart';
import 'package:inaivo/widgets/kit.dart';

/// Regression for "sign-in works, the dashboard shows 'Loading', then the app drops back to the sign-in page".
/// A screen request (/dashboard) is refused with 401 even after a successful refresh while the rest of the session works (/auth/me, /approvals).
/// That is one screen failing: it must show an error with "Try again" and KEEP the session. Only a session the server really ended signs the person out.
const _user = {'id': 'a1', 'fullName': 'Admin', 'email': null, 'phone': '9000000001', 'role': 'ADMIN', 'mustChangePassword': false, 'permissions': ['dashboard:read']};

class _Server implements HttpClientAdapter {
  bool refreshRejected = false; int refreshCalls = 0, dashboardCalls = 0; bool dashboardOk = false;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(Object d, [int s = 200]) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.path.endsWith('/auth/refresh')) {
      refreshCalls++;
      return refreshRejected ? json({'code': 'UNAUTHORIZED', 'message': 'no'}, 401) : json({'accessToken': 'a$refreshCalls', 'refreshToken': 'r$refreshCalls'});
    }
    if (o.path.endsWith('/auth/me')) return refreshRejected ? json({'code': 'UNAUTHORIZED', 'message': 'x'}, 401) : json(_user);
    if (o.path.endsWith('/dashboard')) {
      dashboardCalls++;
      return dashboardOk ? json({'ok': true}) : json({'code': 'UNAUTHORIZED', 'message': 'Authentication required'}, 401);
    }
    return json(<dynamic>[]);
  }
  @override void close({bool force = false}) {}
}

class _Store extends SecureTokenStore {
  String? access, refresh;
  @override Future<void> write({required String access, required String refresh}) async { this.access = access; this.refresh = refresh; }
  @override Future<String?> readAccessToken() async => access;
  @override Future<String?> readRefreshToken() async => refresh;
  @override Future<void> clear() async { access = null; refresh = null; }
}

Future<(ProviderContainer, _Server, _Store)> _signedIn() async {
  SessionNotifier.openingHold = Duration.zero;
  final server = _Server(), store = _Store()..access = 'acc'..refresh = 'ref';
  final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
  c.read(dioProvider)..httpClientAdapter = server..options.baseUrl = 'http://fake/api/v1';
  addTearDown(c.dispose);
  await c.read(sessionProvider.notifier).restore();
  expect(c.read(sessionProvider).status, SessionStatus.signedIn);
  return (c, server, store);
}

Widget _panel(ProviderContainer c, Object error, VoidCallback retry) => UncontrolledProviderScope(
    container: c, child: MaterialApp(home: Scaffold(body: ErrorPanel(error, onRetry: retry))));

void main() {
  testWidgets('a screen 401 after a good refresh keeps the session, shows an error with Try again, and Try again then loads', (tester) async {
    final (c, server, store) = (await tester.runAsync(_signedIn))!;
    Object? err;
    await tester.runAsync(() async { try { await c.read(apiProvider).map('/dashboard'); } catch (e) { err = e; } });
    expect(ApiFailure.from(err!).kind, FailureKind.unauthorized);
    expect(server.refreshCalls, 1, reason: 'one shared refresh for the rejected call, no loop');
    expect(store.refresh, isNotNull, reason: 'the refreshed session is saved');

    var retried = 0;
    await tester.pumpWidget(_panel(c, err!, () => retried++));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(c.read(sessionProvider).status, SessionStatus.signedIn, reason: 'one refused screen must not sign the person out');
    expect(find.text('Try again'), findsOneWidget);
    expect(find.textContaining('not correct'), findsNothing, reason: 'not the sign-in form message');

    server.dashboardOk = true;                                   // the screen recovers on retry
    expect(await tester.runAsync(() => c.read(apiProvider).map('/dashboard')), {'ok': true});
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
  });

  testWidgets('a session the server really ended (refresh refused, tokens cleared) still signs out', (tester) async {
    final (c, server, store) = (await tester.runAsync(_signedIn))!;
    server.refreshRejected = true;
    Object? err;
    await tester.runAsync(() async { try { await c.read(apiProvider).map('/dashboard'); } catch (e) { err = e; } });
    expect(store.refresh, isNull, reason: 'a refused refresh clears the saved session');
    await tester.pumpWidget(_panel(c, err!, () {}));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
  });

  testWidgets('a network failure never signs out', (tester) async {
    final (c, _, _) = (await tester.runAsync(_signedIn))!;
    await tester.pumpWidget(_panel(c, const ApiFailure.network(), () {}));
    await tester.pump();
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    expect(find.text('Try again'), findsOneWidget);
  });
}
