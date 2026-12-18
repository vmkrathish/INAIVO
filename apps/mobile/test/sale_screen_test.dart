import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/api_client.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/orders/sale_screen.dart';

import 'place_order_for_customer_test.dart' show SearchServer;
import 'role_parity_test.dart' show size;

const sellerWithDirectSale = AuthUser(id: '3', fullName: 'Salesman', role: 'SALESMAN', phone: '3', permissions: ['order:read', 'order:create', 'catalogue:read', 'route:read', 'sale:direct']);

void main() {
  testWidgets('Direct sale lists the vehicle products with an Add button per unit (no layout assertion), and each tap adds to the sale', (t) async {
    final server = SearchServer();
    server.routes['/sales/customers'] = [{'id': 'c1', 'shopName': 'Hill Shop', 'city': 'Hill'}];
    server.routes['POST /sales'] = {'id': 's1', 'orderNumber': 'SAL-1', 'status': 'DELIVERED', 'orderType': 'FIELD_SALE'};
    size(t, 900, 1800);
    await t.pumpWidget(ProviderScope(overrides: [authUserProvider.overrideWithValue(sellerWithDirectSale), dioProvider.overrideWithValue(Dio(BaseOptions(baseUrl: 'http://fake/api/v1'))..httpClientAdapter = server)], child: const MaterialApp(home: Scaffold(body: SaleScreen()))));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: 'a ListTile trailing button without a bounded width threw a layout assertion and blanked the product card');
    expect(find.widgetWithText(OutlinedButton, 'Add'), findsNWidgets(2));        // Case and Piece
    expect(find.text('Record sale'), findsOneWidget);
    await t.tap(find.widgetWithText(OutlinedButton, 'Add').first); await t.pump();
    await t.tap(find.widgetWithText(OutlinedButton, 'Add').first); await t.pump();
    expect(find.textContaining('2 ×'), findsOneWidget);
  });
}
