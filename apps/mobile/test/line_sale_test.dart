import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/line_sale.dart';
import 'package:inaivo/features/inventory/ops_screens.dart';

import 'role_parity_test.dart' show Server, host, size;

const _sam = AuthUser(id: '3', fullName: 'Sam', role: 'SALESMAN', phone: '3', permissions: ['stock:mine', 'sale:line', 'sale:view']);
final _setup = <String, dynamic>{
  'products': [{'productId': 'p1', 'name': 'Tea 250g', 'piecesPerCase': 10, 'available': 25, 'casePrice': 400}],
  'shops': [{'id': 's1', 'shopName': 'Corner Store', 'ownerName': 'Ravi', 'city': 'Salem', 'phone': '9000000001', 'outstanding': 150}],
};
final _quote = <String, dynamic>{'lines': [{'productId': 'p1', 'name': 'Tea 250g', 'pieces': 12, 'piecesPerCase': 10, 'casePrice': 400, 'amount': 480}], 'subtotal': 480, 'discountType': 'PERCENT', 'discountValue': 10, 'discount': 48, 'total': 432};

void main() {
  testWidgets('My stock offers a new line bill and shows available stock in cases and pieces', (t) async {
    size(t, 390, 1600);
    await t.pumpWidget(host(const MyStockScreen(), _sam, Server({
      '/inventory/my-stock': {'vehicle': {'id': 'v1', 'vehicleName': 'Tempo', 'registrationNumber': 'TN 1'}, 'vehicles': [{'id': 'v1'}], 'flow': <dynamic>[],
        'items': [{'productName': 'Tea 250g', 'totalPieces': 25, 'availablePieces': 25, 'reservedPieces': 0, 'piecesPerCase': 10}]},
      '/dispatches': {'items': <dynamic>[]},
    })));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('new-line-bill')), findsOneWidget);
    expect(find.text('Available to sell'), findsOneWidget);
    expect(find.text('Bills to deliver'), findsOneWidget);
    expect(find.text('2 cases + 5 pieces'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('a bill: cash customer is offered first, quantity is limited to the stock, the review shows the discount', (t) async {
    size(t, 390, 1600);
    final server = Server({'/line-sales/setup': _setup, 'POST /line-sales/quote': _quote});
    await t.pumpWidget(host(const LineSaleScreen(vehicleId: 'v1'), _sam, server));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pick-shop')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cash-customer')), findsOneWidget);
    expect(find.text('Corner Store'), findsOneWidget);
    await t.tap(find.text('Corner Store'));
    await t.pumpAndSettle();
    await t.enterText(find.descendant(of: find.byKey(const Key('cases-p1')), matching: find.byType(TextField)), '9');
    await t.pumpAndSettle();
    expect(find.text('Selected: 2 cases + 5 pieces'), findsOneWidget, reason: 'never more than the vehicle holds');
    await t.tap(find.byKey(const Key('review-bill')));
    await t.pumpAndSettle();
    expect(find.text('Shop discount 10%'), findsOneWidget);
    expect(find.text('₹432.00'), findsWidgets);
    expect(find.byKey(const Key('pay-CREDIT')), findsOneWidget);
    expect(find.byKey(const Key('confirm-bill')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a cash customer can leave a mobile number and cannot take credit', (t) async {
    size(t, 390, 1600);
    await t.pumpWidget(host(const LineSaleScreen(vehicleId: 'v1'), _sam, Server({'/line-sales/setup': _setup, 'POST /line-sales/quote': _quote})));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pick-shop')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cash-customer')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('buyer-mobile')), findsOneWidget);
    await t.tap(find.byKey(const Key('plus-cases-p1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('review-bill')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('pay-CREDIT')), findsNothing);
    expect(find.text('Full amount ₹432.00 to be received now.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('daily closing stays clean on a server that has no line sales yet', (t) async {
    size(t, 390, 900);
    await t.pumpWidget(host(const Scaffold(body: LineSalesDay()), _sam, _OldServer()));
    await t.pumpAndSettle();
    expect(find.byType(SizedBox), findsWidgets);
    expect(find.byKey(const Key('line-sales-day')), findsNothing);
    expect(find.textContaining('not available'), findsNothing);
    expect(t.takeException(), isNull);
  });
}

/// The framework's own "no such route" answer, as the live server gives before line sales are deployed.
class _OldServer extends Server {
  _OldServer() : super(const {});
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async =>
      ResponseBody.fromString('{"code":"HTTP_ERROR","message":"Not Found"}', 404, headers: {Headers.contentTypeHeader: ['application/json']});
}
