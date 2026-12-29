import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/features/shell/notifications.dart';

class Server implements HttpClientAdapter {
  final deleted = <String>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method == 'DELETE') deleted.add(o.path);
    return ResponseBody.fromString('', 204);
  }
  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> data(int unread) => {'unread': unread, 'items': [
  {'id': 'n1', 'title': 'Order placed', 'body': 'Alpha Stores', 'kind': 'ORDER', 'readAt': unread > 0 ? null : '2026-12-28T10:00:00Z', 'createdAt': '2026-12-28T10:00:00Z'},
]};

Future<void> pump(WidgetTester t, int unread) async {
  await t.pumpWidget(ProviderScope(overrides: [notificationsProvider.overrideWith((ref) async => data(unread))],
    child: const MaterialApp(home: Scaffold(body: Center(child: NotificationBell())))));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('the bell shows how many are new and lists them with Mark read', (t) async {
    await pump(t, 3);
    expect(find.text('3'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('header-bell')));
    await t.pumpAndSettle();
    expect(find.text('Notifications (3 new)'), findsOneWidget);
    expect(find.text('Order placed'), findsOneWidget);
    expect(find.text('Mark read'), findsOneWidget);
    expect(find.text('Mark all read'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('nothing new: no number and no Mark read', (t) async {
    await pump(t, 0);
    expect(find.text('0'), findsNothing);
    await t.tap(find.byKey(const ValueKey('header-bell')));
    await t.pumpAndSettle();
    expect(find.text('Mark read'), findsNothing);
    expect(find.text('Order placed'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the delete button removes that notification on the server', (t) async {
    final server = Server(), api = Api(Dio(BaseOptions(baseUrl: 'http://test'))..httpClientAdapter = server);
    var gone = false;
    await t.pumpWidget(ProviderScope(overrides: [apiProvider.overrideWithValue(api),
      notificationsProvider.overrideWith((ref) async => gone ? {'unread': 0, 'items': []} : data(1))],
      child: const MaterialApp(home: Scaffold(body: Center(child: NotificationBell())))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('header-bell')));
    await t.pumpAndSettle();
    gone = true;
    await t.tap(find.byKey(const ValueKey('delete-notification-n1')));
    await t.pumpAndSettle();
    expect(server.deleted, ['/notifications/n1']);
    expect(find.text('Order placed'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
