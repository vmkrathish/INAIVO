import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';

/// The picture links come from the backend (private files, signed links). When the backend cannot make them
/// (no storage key on a development machine, storage down) every picture falls back quietly and nothing throws.
class Answering implements HttpClientAdapter {
  Answering(this.status, this.body); int status; Object body; int calls = 0;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? b, Future<void>? c) async {
    calls++;
    return ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override void close({bool force = false}) {}
}

ProviderContainer _make(Answering a) => ProviderContainer(overrides: [dioProvider.overrideWithValue(Dio(BaseOptions(baseUrl: 'http://api.fake/api/v1'))..httpClientAdapter = a)]);

void main() {
  const id = '00000000-0000-4000-8000-000000000001';

  test('storage not configured (503): no link, no exception', () async {
    final a = Answering(503, {'code': 'STORAGE_NOT_CONFIGURED', 'message': 'File storage is not set up'});
    final k = _make(a);
    expect(await k.read(pictureLinksProvider).get(id), isNull);
    expect(a.calls, 1);
  });

  test('storage unreachable (502) and an unknown file id both give null, not an error', () async {
    expect(await _make(Answering(502, {'code': 'STORAGE_UNREACHABLE', 'message': 'x'})).read(pictureLinksProvider).get(id), isNull);
    expect(await _make(Answering(200, {'items': []})).read(pictureLinksProvider).get(id), isNull);
  });

  test('a good answer gives the signed link as the backend returned it (absolute, never rebuilt locally)', () async {
    final k = _make(Answering(200, {'items': [{'fileId': id, 'url': 'https://storage.example/object/sign/product-images/x.png?token=t', 'expiresInSeconds': 600}]}));
    expect(await k.read(pictureLinksProvider).get(id), startsWith('https://storage.example/object/sign/'));
  });

  testWidgets('a product whose link cannot be made shows its initials; one with no picture shows the neutral icon', (t) async {
    final k = _make(Answering(503, {'code': 'STORAGE_NOT_CONFIGURED', 'message': 'x'}));
    await t.pumpWidget(UncontrolledProviderScope(container: k, child: const MaterialApp(home: Scaffold(body: Column(children: [
      StoredImage(fileId: id, name: 'Parle G'),
      StoredImage(fileId: null, name: 'No Picture', neutralPlaceholder: true),
    ])))));
    await t.pump(const Duration(milliseconds: 60)); await t.pump();
    expect(find.text('PG'), findsOneWidget);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('a failed lookup is not remembered, a good one is: once the backend is fixed the picture appears without reloading the app', () async {
    final a = Answering(503, {'code': 'STORAGE_NOT_CONFIGURED', 'message': 'x'});
    final k = _make(a);
    expect(await k.read(fileUrlProvider(id).future), isNull);
    await pumpEventQueue();                                       // nobody is showing it any more: the failed answer is dropped
    a.status = 200; a.body = {'items': [{'fileId': id, 'url': 'https://storage.example/object/sign/product-images/a.png?token=t', 'expiresInSeconds': 600}]};
    expect(await k.read(fileUrlProvider(id).future), startsWith('https://storage.example/'));
    await pumpEventQueue();
    expect(await k.read(fileUrlProvider(id).future), startsWith('https://storage.example/'));
    expect(a.calls, 2);                                           // the good link is kept: no third request
  });

  test('each picture gets the link made for its own file, whatever order the backend lists them in', () async {
    const idA = '00000000-0000-4000-8000-00000000000a', idB = '00000000-0000-4000-8000-00000000000b';
    final k = _make(Answering(200, {'items': [
      {'fileId': idB, 'url': 'https://storage.example/b.png', 'expiresInSeconds': 600},
      {'fileId': idA, 'url': 'https://storage.example/a.png', 'expiresInSeconds': 600},
    ]}));
    final links = k.read(pictureLinksProvider);
    final got = await Future.wait([links.get(idA), links.get(idB)]);
    expect(got, ['https://storage.example/a.png', 'https://storage.example/b.png']);
  });

  test('an id the backend lists as missing gets no link (the fallback shows) and does not disturb the others', () async {
    const idA = '00000000-0000-4000-8000-00000000000a', gone = '00000000-0000-4000-8000-0000000000ff';
    final k = _make(Answering(200, {'items': [{'fileId': idA, 'url': 'https://storage.example/a.png', 'expiresInSeconds': 600}], 'missing': [gone]}));
    final links = k.read(pictureLinksProvider);
    expect(await Future.wait([links.get(idA), links.get(gone)]), ['https://storage.example/a.png', null]);
  });
}
