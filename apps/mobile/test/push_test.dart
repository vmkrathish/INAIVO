import 'dart:async';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/push.dart';
import 'package:inaivo/data/secure_storage.dart';
import 'package:inaivo/features/shell/push_gate.dart';
import 'role_parity_test.dart' show Server, adminUser;

class FakePush implements PushDevice {
  int asked = 0;
  String? token;
  @override Future<String?> register() async { asked++; return token = 'phone-1'; }
  @override Future<String?> currentToken() async => token;
  @override Stream<String> get tokenChanges => const Stream.empty();
  @override Stream<PushNote> get foreground => const Stream.empty();
  @override Stream<Map<String, dynamic>> get opened => const Stream.empty();
}

class SignedIn implements AuthApi {
  @override Future<AuthUser?> restore() async => adminUser;
  @override Future<AuthUser> signIn(String identifier, String password) async => adminUser;
  @override Future<void> signOut() async {}
  @override Future<bool> sessionIsOver() async => false;
}

class NoStore extends SecureTokenStore {
  int cleared = 0;
  @override Future<void> clear() async { cleared++; }
}

Dio fake(Server server) => Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = server;

void main() {
  const id = '1f0a6c2e-1111-2222-3333-444455556666';
  test('a tapped notification opens the record it is about', () {
    expect(pushPath({'referenceType': 'order', 'referenceId': id}), '/orders/$id');
    expect(pushPath({'referenceType': 'ORDER', 'referenceId': id}), '/orders/$id');
    expect(pushPath({'referenceType': 'DELIVERY', 'referenceId': id}), '/deliveries/$id');
    expect(pushPath({'referenceType': 'route_dispatch', 'referenceId': id}), '/dispatches/$id');
    expect(pushPath({'referenceType': 'payment', 'referenceId': id}), '/payments/$id');
  });
  test('anything unknown or malformed goes to the dashboard', () {
    expect(pushPath({}), '/');
    expect(pushPath({'referenceType': 'other', 'referenceId': id}), '/');
    expect(pushPath({'referenceType': 'order', 'referenceId': '../users'}), '/');
  });
  testWidgets('a signed-in phone is registered once', (t) async {
    final server = Server({}), push = FakePush();
    await t.pumpWidget(ProviderScope(
      overrides: [pushProvider.overrideWithValue(push), authRepoProvider.overrideWithValue(SignedIn()), dioProvider.overrideWithValue(fake(server))],
      child: const MaterialApp(home: PushGate(child: SizedBox())),
    ));
    await t.pumpAndSettle(const Duration(seconds: 1));
    expect(push.asked, 1);
    expect(server.posts('/auth/devices').single.data, {'token': 'phone-1', 'platform': 'android'});
  });
  test('signing out removes this phone first, then the saved session', () async {
    final server = Server({}), push = FakePush()..token = 'phone-1', store = NoStore();
    final c = ProviderContainer(overrides: [pushProvider.overrideWithValue(push), dioProvider.overrideWithValue(fake(server)), secureStorageProvider.overrideWithValue(store)]);
    addTearDown(c.dispose);
    await c.read(authRepoProvider).signOut();
    expect(server.calls.single.method, 'DELETE');
    expect(server.calls.single.path, '/auth/devices');
    expect(store.cleared, 1);
  });
}
