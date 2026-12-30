import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/secure_storage.dart';

class Store extends SecureTokenStore {
  String? access = 'a', refresh = 'r', user;
  @override Future<String?> readAccessToken() async => access;
  @override Future<String?> readRefreshToken() async => refresh;
  @override Future<String?> readUser() async => user;
  @override Future<void> writeUser(String json) async => user = json;
  @override Future<void> write({required String access, required String refresh}) async { this.access = access; this.refresh = refresh; }
  @override Future<void> clear() async { access = null; refresh = null; user = null; }
}

class Net implements HttpClientAdapter {
  final int? status;   // null: no network at all
  Net(this.status);
  @override Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (status == null) throw DioException.connectionError(requestOptions: o, reason: 'down');
    return ResponseBody.fromString('{"code":"UNAUTHORIZED","message":"no"}', status!, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override void close({bool force = false}) {}
}

const me = AuthUser(id: 'u1', fullName: 'Admin One', role: 'ADMIN', phone: '9000000001', permissions: ['order:create']);

Future<(ProviderContainer, Store)> open(int? status) async {
  final store = Store()..user = jsonEncode(me.toJson());
  final c = ProviderContainer(overrides: [secureStorageProvider.overrideWithValue(store)]);
  addTearDown(c.dispose);
  c.read(dioProvider).httpClientAdapter = Net(status);
  c.read(sessionProvider);
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  return (c, store);
}

void main() {
  test('no network: a signed-in person goes straight in and stays in', () async {
    final (c, store) = await open(null);
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    expect(c.read(sessionProvider).user?.fullName, 'Admin One');
    expect(c.read(sessionProvider).user?.can('order:create'), isTrue);
    expect(store.refresh, 'r');
  });

  test('a server error does not sign anyone out either', () async {
    final (c, store) = await open(503);
    expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    expect(store.refresh, 'r');
  });

  test('the server refusing the session signs out and forgets the account', () async {
    final (c, store) = await open(401);
    expect(c.read(sessionProvider).status, SessionStatus.signedOut);
    expect(store.refresh, isNull);
    expect(store.user, isNull);
  });
}
