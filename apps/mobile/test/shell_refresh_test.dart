import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/data/live_providers.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/features/shell/app_shell.dart';
import 'package:inaivo/widgets/kit.dart';

const admin = AuthUser(id: '1', fullName: 'Scratch Admin', role: 'ADMIN', phone: '9100000001', permissions: ['agency:write', 'product:write', 'user:read']);
const fileId = '00000000-0000-4000-8000-000000000042';

class Fake implements HttpClientAdapter {
  final calls = <String>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add(o.path); Object data = {};
    if (o.path.endsWith('/agency/profile')) data = {'displayName': 'SRS Agency', 'logoFileId': null};
    if (o.path.endsWith('/products')) data = [];
    if (o.path.endsWith('/files/download-urls')) data = {'items': [{'fileId': fileId, 'url': 'http://f.fake/x.png', 'expiresInSeconds': 3600}], 'missing': []};
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override void close({bool force = false}) {}
}

void main() {
  testWidgets('tapping the agency name opens the Agency Profile page and refreshes nothing', (t) async {
    final f = Fake(); t.view.physicalSize = const Size(900, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = f;
    final router = GoRouter(routes: [ShellRoute(builder: (c, s, child) => AppShell(location: s.uri.path, child: child), routes: [
      GoRoute(path: '/', builder: (_, __) => const Text('HOME PAGE')),
      GoRoute(path: '/agency', builder: (_, __) => const Text('AGENCY PROFILE PAGE')),
    ])]);
    await t.pumpWidget(ProviderScope(observers: [liveProviders], overrides: [authUserProvider.overrideWithValue(admin), dioProvider.overrideWithValue(dio), approvalsProvider.overrideWith((ref) async => {'total': 0})],
      child: MaterialApp.router(routerConfig: router)));
    await t.pumpAndSettle();
    final before = f.calls.length;
    expect(find.byIcon(Icons.refresh), findsNothing);          // no refresh action in the header
    await t.tap(find.text('SRS Agency')); await t.pumpAndSettle();
    expect(find.text('AGENCY PROFILE PAGE'), findsOneWidget);
    expect(find.text('Refreshed.'), findsNothing);
    expect(f.calls.length, before);                            // navigation only, no extra request
  });

  testWidgets('pulling down on a page reloads its data and shows the new rows', (t) async {
    final f = Fake(); t.view.physicalSize = const Size(900, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = f;
    final router = GoRouter(routes: [ShellRoute(builder: (c, s, child) => AppShell(location: s.uri.path, child: child), routes: [
      GoRoute(path: '/', builder: (_, __) => PageScaffold(title: 'Things', child: Consumer(builder: (_, ref, __) => Text('ROWS ${ref.watch(productsProvider(('ALL', '', ''))).valueOrNull?.length ?? '...'}')))),
    ])]);
    await t.pumpWidget(ProviderScope(observers: [liveProviders], overrides: [authUserProvider.overrideWithValue(admin), dioProvider.overrideWithValue(dio), approvalsProvider.overrideWith((ref) async => {'total': 0})],
      child: MaterialApp.router(routerConfig: router)));
    await t.pumpAndSettle();
    final products = f.calls.where((c) => c.endsWith('/products')).length;
    await t.fling(find.byType(Scrollable).first, const Offset(0, 400), 1000); await t.pumpAndSettle();
    expect(f.calls.where((c) => c.endsWith('/products')).length, products + 1);   // the screen's own data was fetched again
  });

  testWidgets('a picture link that stops working is replaced once, not in a loop', (t) async {
    final f = Fake(); t.view.physicalSize = const Size(400, 400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = f;
    await t.pumpWidget(ProviderScope(overrides: [dioProvider.overrideWithValue(dio)], child: const MaterialApp(home: Scaffold(body: StoredImage(fileId: fileId, name: 'Almond')))));
    await t.pumpAndSettle();
    for (var i = 0; i < 4; i++) { await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80))); await t.pump(const Duration(milliseconds: 50)); await t.pumpAndSettle(); }
    expect(f.calls.where((c) => c.endsWith('/files/download-urls')).length, 2);   // the first link, then one renewal
  });
}
