import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/design/theme.dart';
import 'package:inaivo/features/inventory/line_sale.dart';
import 'package:inaivo/features/routes/routes_screen.dart';
import 'package:inaivo/widgets/shop_check.dart';

import 'role_parity_test.dart' show Server, host, officeUser, size;

/// MOCKED API, fictional shops.
const _checker = AuthUser(id: '2', fullName: 'Asha', role: 'OFFICE_STAFF', phone: '2', permissions: ['closing:review', 'payment:verify', 'route:manage', 'customer:read']);

Map<String, dynamic> _bill(String method) => {'id': 'b1', 'saleNumber': 'LS-1', 'createdAt': '2026-12-29T10:00:00Z', 'shopName': 'Corner Store', 'items': <dynamic>[],
  'subtotal': 40, 'discount': 0, 'roundOff': 0, 'total': 40, 'paid': 40, 'credit': 0, 'method': method, 'paymentStatus': 'PENDING', 'paymentId': 'pay1', 'cancelled': false};

void main() {
  testWidgets('a UPI bill waits for Acknowledge; a cash bill does not', (t) async {
    size(t, 420, 1400);
    final s = Server({'/line-sales/b1': _bill('UPI')});
    await t.pumpWidget(host(const LineBillScreen('b1'), _checker, s)); await t.pumpAndSettle();
    expect(find.text('UPI · check needed'), findsOneWidget);
    await t.tap(find.byKey(const Key('upi-ack'))); await t.pumpAndSettle();
    expect(s.posts('/payments/pay1/verify'), isEmpty, reason: 'it asks first');
    await t.tap(find.widgetWithText(FilledButton, 'Acknowledge').last); await t.pumpAndSettle();
    expect(s.posts('/payments/pay1/verify'), hasLength(1));

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(host(const LineBillScreen('b1'), _checker, Server({'/line-sales/b1': _bill('CASH')}))); await t.pumpAndSettle();
    expect(find.text('Cash · received'), findsOneWidget); expect(find.byKey(const Key('upi-check')), findsNothing);
  });

  testWidgets('tapping a route draws its sheet with the real app theme', (t) async {
    size(t, 420, 900);
    final s = Server({'/routes/r1': {'id': 'r1', 'routeName': 'North', 'routeCode': 'N', 'active': true, 'stops': <dynamic>[]}, '/customers': {'items': <dynamic>[], 'total': 0}});
    await t.pumpWidget(host(Scaffold(body: RouteSheet(id: 'r1', manage: true, salesman: false, onEdit: () {})), _checker, s, theme: inaivoTheme())); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Add stop'), findsOneWidget); expect(find.text('Save stops'), findsOneWidget);
  });

  testWidgets('a used shop name is refused at once, from the list already read', (t) async {
    size(t, 420, 900); String? taken;
    final s = Server({'/customers': {'items': [{'shopName': 'Indian Bakes', 'phone': '9876511111'}], 'total': 1}});
    Widget box(String name) => host(Scaffold(body: ShopCheckHint(shopName: name, onTaken: (v) => taken = v)), officeUser, s);
    await t.pumpWidget(box('')); await t.pumpAndSettle();
    await t.pumpWidget(box('indian  BAKES')); await t.pumpAndSettle();
    expect(find.text('This shop name already exists.'), findsOneWidget); expect(taken, 'indian bakes');
  });
}
