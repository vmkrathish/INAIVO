import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/users/user_detail_screen.dart';

import 'role_parity_test.dart' show Server, adminUser, officeUser, host, size;

/// A shop's standing discount on the user page (web parity: DiscountPolicyCard). The test server stands in for the API; the screen reads and saves only through it.
Map<String, dynamic> _shop() => {
  'id': 'u7', 'fullName': 'Chandra', 'phone': '9000000007', 'email': null, 'role': 'CUSTOMER', 'status': 'ACTIVE', 'lastLoginAt': null, 'createdAt': '2026-01-01T00:00:00Z',
  'mustChangePassword': false, 'shopName': 'Chandra Stores', 'routeName': null, 'avatarFileId': null, 'passwordChangedAt': null, 'salesman': null,
  'customer': {'shopName': 'Chandra Stores', 'ownerName': 'Chandra', 'gstin': null, 'address': '1 Main Rd', 'city': 'Salem', 'postalCode': '636001', 'routeName': 'R1', 'creditLimit': '0', 'latitude': null, 'longitude': null},
};
const _salesman = AuthUser(id: '3', fullName: 'Sam', role: 'SALESMAN', phone: '3', permissions: ['user:read:customer']);

void main() {
  testWidgets('admin sees the saved policy, Save stays off until something changes, and saving PUTs exactly the typed type and value', (t) async {
    size(t, 768, 2400);
    final server = Server({'/users/u7': _shop(), '/customers/u7/discount-policy': {'type': 'PERCENT', 'value': '5.00'}, 'PUT /customers/u7/discount-policy': {'type': 'PERCENT', 'value': '12.50'}, '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]}});
    await t.pumpWidget(host(const UserDetailScreen(id: 'u7'), adminUser, server));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('discount-policy')), findsOneWidget);
    expect(find.text('Percentage off (%)'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('discount-save'))).onPressed, isNull, reason: 'nothing changed yet');
    await t.enterText(find.byKey(const ValueKey('discount-value-PERCENT')), '12.5');
    await t.pump();
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('discount-save'))).onPressed, isNotNull);
    await t.tap(find.byKey(const ValueKey('discount-save')));
    await t.pumpAndSettle();
    final put = server.calls.where((c) => c.method == 'PUT').toList();
    expect(put, hasLength(1));
    expect(put.single.path, '/customers/u7/discount-policy');
    expect(put.single.data, {'type': 'PERCENT', 'value': '12.5'});
    expect(find.text("The shop's discount policy was saved."), findsOneWidget);
  });

  testWidgets('an invalid value is explained and cannot be saved; "No standing discount" saves value 0', (t) async {
    size(t, 768, 2400);
    final server = Server({'/users/u7': _shop(), '/customers/u7/discount-policy': {'type': 'NONE', 'value': null}, '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]}});
    await t.pumpWidget(host(const UserDetailScreen(id: 'u7'), officeUser, server));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('discount-type')));
    await t.pumpAndSettle();
    await t.tap(find.text('Percentage (%)').last);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('discount-value-PERCENT')), '150');
    await t.pump();
    expect(find.text('A percentage cannot be more than 100.'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('discount-save'))).onPressed, isNull);
    await t.tap(find.byKey(const ValueKey('discount-type')));
    await t.pumpAndSettle();
    await t.tap(find.text('No standing discount').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('discount-save')));
    await t.pumpAndSettle();
    expect(server.calls.where((c) => c.method == 'PUT').single.data, {'type': 'NONE', 'value': '0'});
  });

  testWidgets('a salesman never sees the card and the policy is never requested for them', (t) async {
    size(t, 768, 2400);
    final server = Server({'/users/u7': _shop(), '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]}});
    await t.pumpWidget(host(const UserDetailScreen(id: 'u7'), _salesman, server));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('discount-policy')), findsNothing);
    expect(server.calls.where((c) => c.path.contains('discount-policy')), isEmpty);
  });

  testWidgets('a policy that cannot be loaded shows an error with Try again, never an empty form', (t) async {
    size(t, 768, 2400);
    final server = Server({'/users/u7': _shop(), '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]}});   // no policy route: 404
    await t.pumpWidget(host(const UserDetailScreen(id: 'u7'), adminUser, server));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('discount-save')), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });
}
