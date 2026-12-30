import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/discount_input.dart';
import 'package:inaivo/features/users/discount_policy_card.dart';
import 'package:inaivo/features/users/user_detail_screen.dart';

import 'role_parity_test.dart' show Server, adminUser, officeUser, host, size;

/// A shop's standing discount card (shown on the customer page). The test server stands in for the API; the screen reads and saves only through it.
Map<String, dynamic> _shop() => {
  'id': 'u7', 'fullName': 'Chandra', 'phone': '9000000007', 'email': null, 'role': 'CUSTOMER', 'status': 'ACTIVE', 'lastLoginAt': null, 'createdAt': '2026-01-01T00:00:00Z',
  'mustChangePassword': false, 'shopName': 'Chandra Stores', 'routeName': null, 'avatarFileId': null, 'passwordChangedAt': null, 'salesman': null,
  'customer': {'shopName': 'Chandra Stores', 'ownerName': 'Chandra', 'gstin': null, 'address': '1 Main Rd', 'city': 'Salem', 'postalCode': '636001', 'routeName': 'R1', 'creditLimit': '0', 'latitude': null, 'longitude': null},
};

Widget _card() => const Scaffold(body: SingleChildScrollView(child: DiscountPolicyCard(userId: 'u7')));
const _value = Key('approve-discount-value');

void main() {
  test('the entry never goes above its limit', () {
    String typed(double max, String v) => DiscountLimit(max).formatEditUpdate(const TextEditingValue(text: '10'), TextEditingValue(text: v)).text;
    expect(typed(100, '100'), '100');
    expect(typed(100, '99.99'), '99.99');
    expect(typed(100, '101'), '10');
    expect(typed(100, '15000'), '10');
    expect(typed(100, '-5'), '10');
    expect(typed(100, '1.234'), '10');
  });

  testWidgets('only No discount and Percent are offered; saving PUTs exactly what was typed', (t) async {
    size(t, 768, 1600);
    final server = Server({'/customers/u7/discount-policy': {'type': 'PERCENT', 'value': '5.00'}, 'PUT /customers/u7/discount-policy': {'type': 'PERCENT', 'value': '12.50'}});
    await t.pumpWidget(host(_card(), adminUser, server));
    await t.pumpAndSettle();
    expect(find.text('No discount'), findsOneWidget);
    expect(find.text('Percent (%)'), findsOneWidget);
    expect(find.textContaining('Fixed amount'), findsNothing);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('discount-save'))).onPressed, isNull, reason: 'nothing changed yet');
    await t.enterText(find.byKey(_value), '12.5');
    await t.pump();
    await t.enterText(find.byKey(_value), '150');
    await t.pump();
    expect(t.widget<TextField>(find.byKey(_value)).controller!.text, '12.5', reason: 'above 100 is not accepted');
    await t.tap(find.byKey(const ValueKey('discount-save')));
    await t.pumpAndSettle();
    expect(server.calls.where((c) => c.method == 'PUT').single.data, {'type': 'PERCENT', 'value': '12.5'});
  });

  testWidgets('No discount saves value 0', (t) async {
    size(t, 360, 1600);
    final server = Server({'/customers/u7/discount-policy': {'type': 'PERCENT', 'value': '5.00'}, 'PUT /customers/u7/discount-policy': {'type': 'NONE', 'value': null}});
    await t.pumpWidget(host(_card(), officeUser, server));
    await t.pumpAndSettle();
    await t.tap(find.text('No discount'));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('discount-save')));
    await t.pumpAndSettle();
    expect(server.calls.where((c) => c.method == 'PUT').single.data, {'type': 'NONE', 'value': '0'});
  });

  testWidgets('the user page no longer shows the discount card', (t) async {
    size(t, 768, 2400);
    final server = Server({'/users/u7': _shop(), '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]}});
    await t.pumpWidget(host(const UserDetailScreen(id: 'u7'), adminUser, server));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('discount-policy')), findsNothing);
    expect(server.calls.where((c) => c.path.contains('discount-policy')), isEmpty);
  });

  testWidgets('a policy that cannot be loaded shows an error with Try again, never an empty form', (t) async {
    size(t, 768, 1600);
    await t.pumpWidget(host(_card(), adminUser, Server({})));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('discount-save')), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });
}
