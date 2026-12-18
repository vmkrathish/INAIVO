import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'create_bill_common_test.dart' show BillServer, chooseCustomer, open;
import 'order_workspace_test.dart' show adminWithCreate, cartBoxes, mango, pick;
import 'place_order_for_customer_test.dart' show officeWithCreate, product;
import 'role_parity_test.dart' show customerUser;

/// Order drafts on Flutter: Save as draft sends the cart to /order-drafts (never /orders), reopen restores customer and quantities, an edit is saved before the draft is
/// submitted through /order-drafts/{id}/submit, and a discarded draft leaves the list. Nothing here invoices, takes a payment, reserves or deducts stock.
class DraftServer extends BillServer {
  final drafts = <Map<String, dynamic>>[];
  ResponseBody _j(Object d, int c) => ResponseBody.fromString(jsonEncode(d), c, headers: {Headers.contentTypeHeader: ['application/json']});
  Map<String, dynamic> _summary(Map<String, dynamic> d) => {...d}..remove('lines')..['pieces'] = (d['lines'] as List).fold<int>(0, (n, l) => n + ((l as Map)['quantity'] as int) * (l['unitPieces'] as int));
  Map<String, dynamic> _lines(Map body) {
    final cat = {'p1': product(), 'p2': mango()};
    return {'lineCount': (body['items'] as List).length, 'customerId': body['customerId'], 'shopName': body['customerId'] == null ? null : 'Hill Shop', 'customerCode': body['customerId'] == null ? null : 'CUS-0002', 'notes': body['notes'],
      'lines': [for (final i in body['items'] as List) () {
        final p = cat[(i as Map)['productId']]!; final u = (p['units'] as List).firstWhere((x) => x['id'] == i['packagingOptionId']);
        return {...i, 'unitPieces': u['pieceQuantity'], 'unitCode': u['unitCode'], 'productName': p['name']};
      }()]};
  }
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.path.startsWith('/order-drafts')) {
      calls.add(o);
      final m = RegExp(r'^/order-drafts/([^/]+)(/submit)?$').firstMatch(o.path);
      if (m == null) { if (o.method == 'GET') { return _j([for (final d in drafts.where((d) => d['status'] == 'DRAFT')) _summary(d)], 200); }
        final d = {'id': 'd${drafts.length + 1}', 'status': 'DRAFT', 'rev': 1, 'orderId': null, 'updatedAt': '2026-12-18T05:00:00Z', ..._lines(o.data as Map)}; drafts.add(d); return _j(d, 201); }
      final d = drafts.firstWhere((x) => x['id'] == m.group(1));
      if (m.group(2) != null) { d['status'] = 'SUBMITTED'; return _j({'id': 'o9', 'orderNumber': 'ORD-2612-00099', 'status': 'SUBMITTED', 'orderType': 'CUSTOMER_ORDER', 'items': const [], 'grandTotal': '1020.00'}, 201); }
      if (o.method == 'GET') return _j(d, 200);
      if (o.method == 'PUT') { final b = o.data as Map; d..addAll(_lines(b))..['rev'] = (d['rev'] as int) + 1; return _j(d, 200); }
      if (o.method == 'DELETE') { d['status'] = 'DISCARDED'; return ResponseBody.fromString('', 204); }
    }
    return super.fetch(o, body, cancel);
  }
  Iterable<RequestOptions> of(String method, [String? path]) => calls.where((c) => c.method == method && (path == null ? c.path.startsWith('/order-drafts') : c.path == path));
}

DraftServer srv() => DraftServer()..routes['/orders/catalogue'] = [product(), mango()];

void main() {
  testWidgets('a draft that cannot be submitted says why, stays listed, keeps its quantities and cannot be sent', (t) async {
    final s = srv();
    s.drafts.add({'id': 'd1', 'status': 'DRAFT', 'rev': 1, 'orderId': null, 'updatedAt': '2026-12-18T05:00:00Z', 'customerId': 'c2', 'shopName': 'Hill Shop', 'customerCode': 'CUS-0002', 'notes': null, 'lineCount': 1,
      'blocker': {'code': 'CUSTOMER_INACTIVE', 'message': 'This customer is no longer active, so the draft cannot be submitted. It is kept as it is.'},
      'lines': [{'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 2, 'unitPieces': 12, 'unitCode': 'CASE'}]});
    await open(t, officeWithCreate, server: s);
    expect(find.byKey(const Key('draft-row-blocker-d1')), findsOneWidget);
    await t.tap(find.byKey(const Key('open-draft-d1'))); await t.pumpAndSettle();
    expect(find.byKey(const Key('draft-blocker')), findsOneWidget);
    expect(t.widget<TextField>(cartBoxes().at(0)).controller!.text, '2');                 // the data is intact
    await t.tap(find.text('Submit Order'), warnIfMissed: false); await t.pumpAndSettle();
    expect(s.of('POST', '/order-drafts/d1/submit'), isEmpty); expect(s.orderPosts, isEmpty);
  });

  testWidgets('Save as draft sends the cart to /order-drafts with no prices, creates no order, and lists the draft; saving again updates the same draft', (t) async {
    final s = srv(); await open(t, officeWithCreate, server: s);
    await pick(t, 'p1');
    await t.enterText(cartBoxes().at(0), '2'); await t.enterText(cartBoxes().at(1), '3'); await t.pumpAndSettle();
    await chooseCustomer(t, 'hill', 'Hill Shop');
    await t.tap(find.byKey(const Key('save-draft'))); await t.pumpAndSettle();
    final post = s.of('POST').single;
    expect(post.data['customerId'], 'c2');
    expect(post.data['items'], [{'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 2}, {'productId': 'p1', 'packagingOptionId': 'u-piece', 'quantity': 3}]);
    expect(jsonEncode(post.data), isNot(contains('rice')));
    expect(post.headers['Idempotency-Key'], isNotNull);
    expect(s.orderPosts, isEmpty);
    expect(find.byKey(const Key('draft-banner')), findsOneWidget);
    expect(find.byKey(const Key('draft-list')), findsOneWidget);
    await t.tap(find.byKey(const Key('save-draft'))); await t.pumpAndSettle();           // now "Save draft": an update, not a second draft
    expect(s.drafts, hasLength(1));
    final put = s.of('PUT').single; expect(put.data['rev'], 1); expect(s.of('POST').length, 1);
    expect(s.calls.any((c) => RegExp('invoice|payment|vehicle|reserv|/sales').hasMatch(c.path)), isFalse);
  });

  testWidgets('a draft without any quantity is refused on screen and nothing is sent', (t) async {
    final s = srv(); await open(t, customerUser, server: s, start: '/shop');
    await pick(t, 'p1');
    await t.tap(find.byKey(const Key('save-draft'))); await t.pumpAndSettle();
    expect(find.text('Enter a quantity for at least one product before saving a draft.'), findsOneWidget);
    expect(s.of('POST'), isEmpty);
  });

  testWidgets('a saved draft reopens with its customer and quantities, is edited, and is submitted through the draft endpoint, never POST /orders', (t) async {
    final s = srv();
    s.drafts.add({'id': 'd1', 'status': 'DRAFT', 'rev': 1, 'orderId': null, 'updatedAt': '2026-12-18T05:00:00Z', 'customerId': 'c2', 'shopName': 'Hill Shop', 'customerCode': 'CUS-0002', 'notes': null, 'lineCount': 2,
      'lines': [{'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 2, 'unitPieces': 12, 'unitCode': 'CASE'}, {'productId': 'p1', 'packagingOptionId': 'u-piece', 'quantity': 3, 'unitPieces': 1, 'unitCode': 'PIECE'}]});
    await open(t, officeWithCreate, server: s);
    expect(find.byKey(const Key('draft-row-d1')), findsOneWidget);
    await t.tap(find.byKey(const Key('open-draft-d1'))); await t.pumpAndSettle();
    expect(find.byKey(const Key('draft-banner')), findsOneWidget);
    expect(cartBoxes().evaluate().length, 2);
    expect(t.widget<TextField>(cartBoxes().at(0)).controller!.text, '2');
    expect(t.widget<TextField>(cartBoxes().at(1)).controller!.text, '3');
    expect(find.text('Hill Shop'), findsWidgets);
    await t.enterText(cartBoxes().at(0), '4'); await t.pumpAndSettle();
    await t.tap(find.text('Submit Order')); await t.pumpAndSettle();
    final put = s.of('PUT').single, sub = s.of('POST', '/order-drafts/d1/submit').single;
    expect((put.data['items'] as List).first['quantity'], 4);
    expect(sub.data['rev'], 2);                                                           // the edit is saved first, then that revision is submitted
    expect(s.orderPosts, isEmpty);
    expect(s.drafts.single['status'], 'SUBMITTED');
    expect(find.text('Status: SUBMITTED'), findsOneWidget);
  });

  testWidgets('a draft is discarded from the list and the list empties', (t) async {
    final s = srv();
    s.drafts.add({'id': 'd1', 'status': 'DRAFT', 'rev': 1, 'orderId': null, 'updatedAt': '2026-12-18T05:00:00Z', 'customerId': null, 'shopName': null, 'customerCode': null, 'notes': null, 'lineCount': 1,
      'lines': [{'productId': 'p1', 'packagingOptionId': 'u-case', 'quantity': 1, 'unitPieces': 12, 'unitCode': 'CASE'}]});
    await open(t, customerUser, server: s, start: '/shop');
    expect(find.byKey(const Key('draft-row-d1')), findsOneWidget);
    await t.tap(find.byKey(const Key('discard-draft-d1'))); await t.pumpAndSettle();
    expect(s.of('DELETE'), hasLength(1));
    expect(find.byKey(const Key('draft-row-d1')), findsNothing);
  });

  testWidgets('the product card says what the figure is: "Available to order", and only Admin/Office data adds the godown breakdown', (t) async {
    final withBreakdown = product()..['godownPhysicalPieces'] = 1200..['godownReservedPieces'] = 200;
    await open(t, adminWithCreate, server: DraftServer()..routes['/orders/catalogue'] = [withBreakdown, mango()]);
    expect(find.textContaining('Available to order:'), findsWidgets);
    expect(find.byKey(const Key('card-godown-p1')), findsOneWidget);
    expect(find.byKey(const Key('card-godown-p2')), findsNothing);
    expect(find.textContaining('Reserved: 200 pieces'), findsOneWidget);
  });
}
