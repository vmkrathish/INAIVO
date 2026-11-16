import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/live_providers.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/widgets/kit.dart';

/// A screen of pictures costs one request; a picture seen once is not asked for again; pulling down re-reads what is on screen.
class Counting implements HttpClientAdapter {
  final calls = <String>[]; int products = 0;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add(o.path);
    Object data = {};
    if (o.path.endsWith('/files/download-urls')) { data = {'items': [for (final id in '${o.queryParameters['ids']}'.split(',')) {'fileId': id, 'url': 'http://f.fake/$id.png', 'expiresInSeconds': 3600}], 'missing': []}; }
    if (o.path.endsWith('/products')) { products++; data = [{'id': 'p$products'}]; }
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override void close({bool force = false}) {}
}

void main() {
  final ids = [for (var i = 0; i < 12; i++) '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}'];
  ProviderContainer make(Counting c) {
    final dio = Dio(BaseOptions(baseUrl: 'http://api.fake/api/v1'))..httpClientAdapter = c;
    return ProviderContainer(observers: [liveProviders], overrides: [dioProvider.overrideWithValue(dio)]);
  }

  test('twelve pictures asked for together cost one request, and asking again costs none', () async {
    final c = Counting(), k = make(c);
    final links = k.read(pictureLinksProvider);
    final urls = await Future.wait([for (final id in ids) links.get(id)]);
    expect(urls.every((u) => u != null && u.startsWith('http://f.fake/')), isTrue);
    expect(c.calls.where((p) => p.contains('/files/')).length, 1);
    await Future.wait([for (final id in ids) links.get(id)]);
    expect(c.calls.where((p) => p.contains('/files/')).length, 1);          // remembered
    links.forget([ids.first]); await links.get(ids.first);
    expect(c.calls.where((p) => p.contains('/files/')).length, 2);          // only after it is forgotten
  });

  testWidgets('pulling down on a page re-reads the data on screen and keeps showing the old data meanwhile', (t) async {
    final c = Counting(), k = make(c);
    final obs = liveProviders;
    await t.pumpWidget(UncontrolledProviderScope(container: k, child: MaterialApp(home: Scaffold(body: Consumer(builder: (_, ref, __) {
      final p = ref.watch(productsProvider(('ALL', '', '')));
      return PageScaffold(title: 'Products', child: Text(p.valueOrNull?.first['id'] as String? ?? 'loading'));
    })))));
    await t.pumpAndSettle();
    expect(find.text('p1'), findsOneWidget);
    expect(obs.count, greaterThan(0));
    await t.fling(find.byType(SingleChildScrollView), const Offset(0, 400), 1000);
    await t.pumpAndSettle();
    expect(c.products, 2);                       // read again once
    expect(find.text('p2'), findsOneWidget);     // and the new data is what is shown
  });
}
