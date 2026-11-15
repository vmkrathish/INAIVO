import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/routing/router.dart';

const _fresh = AuthUser(id: '9', fullName: 'New Salesman', role: 'SALESMAN', phone: '9000000009', mustChangePassword: true, permissions: ['product:read']);

/// A newly created user: the administrator set a temporary password and the person has NEVER signed in on the web.
class _NewUserAuth implements AuthApi {
  int signIns = 0;
  @override Future<AuthUser?> restore() async => null;
  @override Future<AuthUser> signIn(String identifier, String password) async { signIns++; return _fresh; }
  @override Future<AuthUser> signInWithGoogle(String idToken) async => _fresh;
  @override Future<void> signOut() async {}
}

class _Server implements HttpClientAdapter {
  bool changed = false; Map<String, dynamic>? changeBody;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(Object d, [int s = 200]) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.path.endsWith('/auth/change-password')) { changeBody = (o.data as Map).cast<String, dynamic>(); changed = true; return ResponseBody.fromString('', 204); }
    if (o.path.endsWith('/auth/me')) return json({'id': '9', 'fullName': 'New Salesman', 'email': null, 'phone': '9000000009', 'role': 'SALESMAN', 'permissions': ['product:read'], 'mustChangePassword': !changed});
    return json({'code': 'NOT_FOUND', 'message': 'Not found'}, 404);
  }
  @override void close({bool force = false}) {}
}

void main() {
  testWidgets('a newly created user signs in directly on Flutter, chooses their own password, and reaches the app (no web login needed)', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final auth = _NewUserAuth(), server = _Server();
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = server;
    final c = ProviderContainer(overrides: [authRepoProvider.overrideWithValue(auth), dioProvider.overrideWithValue(dio)]);
    addTearDown(c.dispose);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: Consumer(builder: (_, ref, __) => MaterialApp.router(routerConfig: ref.watch(routerProvider)))));
    await t.pump(const Duration(seconds: 3)); await t.pumpAndSettle();

    await t.enterText(find.byType(TextField).at(0), '9000000009');
    await t.enterText(find.byType(TextField).at(1), 'Temp-Pass-1');
    await t.tap(find.widgetWithText(FilledButton, 'Sign in')); await t.pumpAndSettle();

    expect(auth.signIns, 1);
    expect(find.textContaining('web app'), findsNothing);                         // the old "sign in on the web first" refusal is gone
    expect(find.text('Welcome, New Salesman'), findsOneWidget);                   // the forced choose-your-password step, inside Flutter
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);

    await t.enterText(find.byType(TextFormField).at(0), 'Temp-Pass-1');
    await t.enterText(find.byType(TextFormField).at(1), 'My-Own-Pass-7');
    await t.enterText(find.byType(TextFormField).at(2), 'My-Own-Pass-7');
    await t.tap(find.widgetWithText(FilledButton, 'Change password')); await t.pumpAndSettle();

    expect(server.changeBody, {'currentPassword': 'Temp-Pass-1', 'newPassword': 'My-Own-Pass-7'});
    expect(c.read(authUserProvider)!.mustChangePassword, isFalse);
    expect(find.text('Welcome, New Salesman'), findsNothing);                     // out of the forced step, into the app
  });

  testWidgets('a person on a temporary password cannot open any other screen until they choose their own', (t) async {
    t.view.physicalSize = const Size(1200, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final c = ProviderContainer(overrides: [authRepoProvider.overrideWithValue(_NewUserAuth()), dioProvider.overrideWithValue(Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = _Server())]);
    addTearDown(c.dispose);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: Consumer(builder: (_, ref, __) => MaterialApp.router(routerConfig: ref.watch(routerProvider)))));
    await t.pump(const Duration(seconds: 3)); await t.pumpAndSettle();
    await c.read(sessionProvider.notifier).signIn('9000000009', 'Temp-Pass-1'); await t.pumpAndSettle();
    c.read(routerProvider).go('/products'); await t.pumpAndSettle();
    expect(find.text('Welcome, New Salesman'), findsOneWidget);
  });
}
