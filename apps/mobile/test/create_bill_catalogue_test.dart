import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/features/invoices/product_carousel.dart' show wholeOrderCatalogue;

import 'create_bill_common_test.dart' show BillServer, open;
import 'order_workspace_test.dart' show adminWithCreate;
import 'place_order_for_customer_test.dart' show product;

/// Staff bill only priced products (the same rule as New order), and no product is cut off by the server's page size.
class PagedServer extends BillServer {
  final List<Map<String, dynamic>> all;
  PagedServer(this.all);
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method == 'GET' && o.path == '/orders/catalogue') {
      calls.add(o);
      final off = int.parse('${o.queryParameters['offset'] ?? 0}'), lim = int.parse('${o.queryParameters['limit'] ?? 200}');
      return ResponseBody.fromString(jsonEncode(all.skip(off).take(lim).toList()), 200, headers: {Headers.contentTypeHeader: ['application/json']});
    }
    return super.fetch(o, body, cancel);
  }
}

/// A server that does not know `offset`: it answers the same first page every time.
class StuckServer extends PagedServer {
  StuckServer(super.all);
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add(o);
    return ResponseBody.fromString(jsonEncode(all), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
}

Map<String, dynamic> item(int i, {bool priced = true}) => {...product(), 'productId': 'x$i', 'productCode': 'X-$i', 'name': 'Item $i', 'priced': priced};

void main() {
  test('every page is read, and reading stops for a server that ignores offset', () async {
    Api api(PagedServer s) => Api(Dio(BaseOptions(baseUrl: 'http://test'))..httpClientAdapter = s);
    final server = PagedServer([for (var i = 0; i < 503; i++) item(i)]);
    final got = await wholeOrderCatalogue(api(server));
    expect(got.length, 503);
    expect(got.last['name'], 'Item 502');
    expect(server.calls.map((c) => c.queryParameters['offset']).toList(), [null, 500]);
    final stuck = StuckServer([for (var i = 0; i < 500; i++) item(i)]);
    expect((await wholeOrderCatalogue(api(stuck))).length, 500);
    expect(stuck.calls.length, 2);
  });

  testWidgets('a product without an approved price is shown but cannot be ticked', (t) async {
    await open(t, adminWithCreate, server: PagedServer([item(1, priced: false), item(2)]));
    expect(find.text('No price yet'), findsOneWidget);
    await t.tap(find.byKey(const Key('select-x1')), warnIfMissed: false); await t.pumpAndSettle();
    expect(find.byKey(const Key('remove-x1')), findsNothing);
  });
}
