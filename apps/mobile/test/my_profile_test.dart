import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/admin/my_profile_screen.dart';

const me = AuthUser(id: '1', fullName: 'M Kumar', email: 'kumar@example.com', role: 'ADMIN', phone: '9865882977', permissions: ['agency:write']);

class _FakeAuth implements AuthApi {
  @override Future<AuthUser?> restore() async => me;
  @override Future<AuthUser> signIn(String identifier, String password) async => me;
  @override Future<AuthUser> signInWithGoogle(String idToken) async => me;
  @override Future<void> signOut() async {}
}

/// Keeps the signed-in person's record so a save followed by a reopen proves persistence; refuses a phone change without the right password.
class _Server implements HttpClientAdapter {
  Map<String, dynamic> stored = {'id': '1', 'fullName': 'M Kumar', 'email': 'kumar@example.com', 'phone': '9865882977', 'role': 'ADMIN', 'permissions': ['agency:write'], 'mustChangePassword': false};
  Map<String, dynamic>? lastPatch;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody json(Object d, [int s = 200]) => ResponseBody.fromString(jsonEncode(d), s, headers: {Headers.contentTypeHeader: ['application/json']});
    if (o.path.endsWith('/auth/me')) {
      if (o.method == 'PATCH') {
        final b = (o.data as Map).cast<String, dynamic>(); lastPatch = b;
        if (b['phone'] != stored['phone'] && b['currentPassword'] != 'right-password') {
          return json({'code': b.containsKey('currentPassword') ? 'WRONG_PASSWORD' : 'PASSWORD_REQUIRED', 'message': 'The current password is not correct'}, 400);
        }
        stored = {...stored, 'fullName': b['fullName'], 'phone': b['phone'], 'email': b['email']};
        return json(stored);
      }
      return json(stored);
    }
    return json({'detail': 'Not Found'}, 404);
  }
  @override void close({bool force = false}) {}
}

void main() {
  late ProviderContainer container;
  Future<void> open(WidgetTester t, _Server s) async {
    t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = s;
    container = ProviderContainer(overrides: [authRepoProvider.overrideWithValue(_FakeAuth()), dioProvider.overrideWithValue(dio)]);
    addTearDown(container.dispose);
    container.read(sessionProvider);
    await t.pumpWidget(UncontrolledProviderScope(container: container, child: const MaterialApp(home: Scaffold(body: MyProfileScreen()))));
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
  }

  Finder field(String key) => find.byKey(ValueKey(key));
  String text(WidgetTester t, String key) => t.widget<TextFormField>(field(key)).controller!.text;
  Future<void> save(WidgetTester t) async { await t.ensureVisible(field('mp-save')); await t.tap(field('mp-save')); await t.pumpAndSettle(); }

  testWidgets('shows the saved values, saves a new name and the header user refreshes', (t) async {
    final s = _Server();
    await open(t, s);
    expect(text(t, 'mp-name'), 'M Kumar'); expect(text(t, 'mp-phone'), '9865882977'); expect(text(t, 'mp-email'), 'kumar@example.com');
    expect(field('mp-password'), findsNothing);                               // not needed for a name change
    await t.enterText(field('mp-name'), 'Kumar M');
    await save(t);
    expect(s.lastPatch!['fullName'], 'Kumar M');
    expect(s.lastPatch!.containsKey('role'), isFalse);
    expect(container.read(authUserProvider)!.fullName, 'Kumar M');            // header and account menu read this
    expect(s.stored['fullName'], 'Kumar M');
  });

  testWidgets('changing the phone asks for the current password and validates it first', (t) async {
    final s = _Server();
    await open(t, s);
    await t.enterText(field('mp-phone'), '12345');
    await t.pumpAndSettle();
    expect(field('mp-password'), findsOneWidget);
    await save(t);
    expect(find.textContaining('10-digit'), findsOneWidget);
    expect(s.lastPatch, isNull);                                              // nothing sent while invalid
    await t.enterText(field('mp-phone'), '9000000001');
    await t.enterText(field('mp-password'), 'wrong-one');
    await save(t);
    expect(find.text('The current password is not correct'), findsOneWidget);
    expect(s.stored['phone'], '9865882977');
    await t.enterText(field('mp-password'), 'right-password');
    await save(t);
    expect(s.stored['phone'], '9000000001');
    expect(container.read(authUserProvider)!.phone, '9000000001');
  });

  testWidgets('a name cannot be left empty', (t) async {
    final s = _Server();
    await open(t, s);
    await t.enterText(field('mp-name'), '   ');
    await save(t);
    expect(find.text('Enter your full name'), findsOneWidget);
    expect(s.lastPatch, isNull);
  });

  for (final w in [320.0, 390.0, 768.0, 1280.0]) {
    testWidgets('no overflow and fields stay inside the screen at ${w.toInt()} px wide', (t) async {
      final s = _Server();
      await open(t, s);
      t.view.physicalSize = Size(w, 900);
      await t.pumpAndSettle();
      await t.enterText(field('mp-phone'), '9000000001');          // shows the password field too
      await t.pumpAndSettle();
      for (final k in ['mp-name', 'mp-phone', 'mp-email', 'mp-password', 'mp-save']) {
        await t.ensureVisible(field(k));
        final r = t.getRect(field(k));
        expect(r.left, greaterThanOrEqualTo(0), reason: k); expect(r.right, lessThanOrEqualTo(w), reason: k);
      }
      expect(t.takeException(), isNull);
    });
  }
}
