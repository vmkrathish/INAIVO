import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/customers/phone_dial.dart';
import 'package:inaivo/features/users/user_detail_screen.dart';

import 'role_parity_test.dart' show Server, host, size;

/// User details: header with actions, Account / Shop information, role-based actions and click-to-call. MOCKED API, fictional people.
const fullAdmin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['user:read', 'user:update', 'user:update:customer', 'user:reset-password']);
const officeCust = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['user:read', 'user:update:customer']);
const reader = AuthUser(id: '5', fullName: 'Reader', role: 'OFFICE_STAFF', phone: '5', permissions: ['user:read']);

Map<String, dynamic> user(String role, {String id = 'u9', String phone = '9876543210', String status = 'ACTIVE', Map<String, dynamic>? customer, Map<String, dynamic>? salesman, String? shop}) => {
  'id': id, 'fullName': 'Person One', 'phone': phone, 'email': null, 'role': role, 'status': status, 'lastLoginAt': null, 'createdAt': '2026-01-01T00:00:00Z', 'mustChangePassword': false,
  'shopName': shop, 'routeName': null, 'avatarFileId': null, 'passwordChangedAt': null, 'customer': customer, 'salesman': salesman,
};
Map<String, dynamic> cust() => {'shopName': 'Corner Shop', 'ownerName': 'Owner O', 'gstin': null, 'address': '1 Lane', 'city': 'Town', 'postalCode': '600001', 'phone': '9000000002', 'routeId': null, 'routeName': null, 'creditLimit': '25000.00', 'status': 'ACTIVE', 'latitude': null, 'longitude': null};
Server srv(Map<String, dynamic> u) => Server({'/users/${u['id']}': u, '/customers/${u['id']}/discount-policy': {'type': 'NONE', 'value': '0'}, '/capabilities': {}, '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]}});
Future<void> show(WidgetTester t, AuthUser me, Map<String, dynamic> u, {double w = 420}) async {
  size(t, w, 4200); await t.pumpWidget(host(UserDetailScreen(id: '${u['id']}'), me, srv(u))); await t.pumpAndSettle();
}
Finder actions() => find.byKey(const ValueKey('user-actions'));
Finder inActions(Finder f) => find.descendant(of: actions(), matching: f);

void main() {
  testWidgets('a customer shows a header, Account information and Shop information, with fallback text instead of blanks', (t) async {
    await show(t, fullAdmin, user('CUSTOMER', shop: 'Corner Shop', customer: cust()));
    expect(find.byKey(const ValueKey('user-hero')), findsOneWidget);
    expect(find.text('Account information'), findsOneWidget); expect(find.text('Shop information'), findsOneWidget);
    expect(find.text('Not provided'), findsNWidgets(2));            // no email, no GSTIN
    expect(find.text('Not assigned'), findsOneWidget); expect(find.text('1 Lane, Town 600001'), findsOneWidget); expect(find.text('Never'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a customer shows Customer ID (their own shop code); staff keep User ID', (t) async {
    final u = user('CUSTOMER', shop: 'Corner Shop', customer: cust());
    final server = srv(u);
    server.routes['/customers'] = {'items': [{'id': 'other-shop', 'shopName': 'Corner Shop'}, {'id': 'this-shop', 'shopName': 'Corner Shop'}]};
    server.routes['/customers/other-shop'] = {'userId': 'someone-else', 'customerCode': 'CUS-100000000001'};
    server.routes['/customers/this-shop'] = {'userId': 'u9', 'customerCode': 'CUS-100000000002'};
    size(t, 420, 4200); await t.pumpWidget(host(const UserDetailScreen(id: 'u9'), fullAdmin, server)); await t.pumpAndSettle();
    expect(find.text('Customer ID'), findsOneWidget); expect(find.text('CUS-100000000002'), findsOneWidget); expect(find.text('User ID'), findsNothing);
    await t.pumpWidget(const SizedBox()); await show(t, fullAdmin, user('OFFICE_STAFF'));
    expect(find.text('User ID'), findsOneWidget); expect(find.text('Customer ID'), findsNothing);
  });

  for (final role in ['ADMIN', 'OFFICE_STAFF', 'SALESMAN']) {
    testWidgets('$role: no shop information and nothing invented', (t) async {
      await show(t, fullAdmin, user(role, salesman: role == 'SALESMAN' ? {'routeMode': 'NONE', 'routeId': null, 'routeName': null, 'vehicleId': null, 'vehicleRegistration': null, 'vehicleName': null} : null));
      expect(find.text('Account information'), findsOneWidget); expect(find.text('Shop information'), findsNothing); expect(find.text('Shop location'), findsNothing); expect(find.text('Discount policy'), findsNothing);
      if (role == 'SALESMAN') { expect(find.text('Assignments'), findsOneWidget); expect(find.text('No route assigned'), findsOneWidget); expect(find.text('All Routes'), findsNothing); }
    });
  }

  Map<String, dynamic> salesAssign(Map<String, dynamic> over) => {'routeMode': 'NONE', 'activeRouteCount': null, 'routeId': null, 'routeName': null, 'vehicleId': null, 'vehicleRegistration': null, 'vehicleName': null, ...over};
  testWidgets('route access ALL shows All Routes and how many routes that covers today', (t) async {
    await show(t, fullAdmin, user('SALESMAN', salesman: salesAssign({'routeMode': 'ALL', 'activeRouteCount': 3})));
    expect(find.text('All Routes'), findsOneWidget); expect(find.textContaining('(3 now)'), findsOneWidget);
  });
  testWidgets('route access SPECIFIC shows that one route as the limit, never All Routes', (t) async {
    await show(t, fullAdmin, user('SALESMAN', salesman: salesAssign({'routeMode': 'SPECIFIC', 'routeId': 'r1', 'routeName': 'Route A'})));
    expect(find.text('Specific route'), findsOneWidget); expect(find.text('Route A only'), findsOneWidget); expect(find.text('All Routes'), findsNothing);
  });
  testWidgets('an empty Owner or GSTIN reads Not provided', (t) async {
    await show(t, fullAdmin, user('CUSTOMER', phone: '9000000001', shop: 'Corner Shop', customer: {...cust(), 'ownerName': '', 'gstin': ''}));
    expect(find.text('Not provided'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('click-to-call: opens the dialler with the number, keeps a leading +, shows the stored number, never calls by itself', (t) async {
    final launched = <Uri>[]; final saved = dialLauncher; dialLauncher = (u) async { launched.add(u); return true; }; addTearDown(() => dialLauncher = saved);
    await show(t, fullAdmin, user('CUSTOMER', phone: '+91 98765 43210', shop: 'Corner Shop', customer: cust()));
    expect(find.byKey(const ValueKey('customer-phone-link')), findsOneWidget); expect(launched, isEmpty);
    expect(find.text('+91 98765 43210'), findsOneWidget); expect(find.byIcon(Icons.call_outlined), findsOneWidget);
    expect(find.bySemanticsLabel('Call +91 98765 43210'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('customer-phone-link'))); await t.pump();
    expect(launched.map((u) => u.toString()), ['tel:+919876543210']);
  });

  testWidgets('click-to-call: a launch failure is reported; an invalid or missing number is plain text with no link', (t) async {
    final saved = dialLauncher; addTearDown(() => dialLauncher = saved); dialLauncher = (u) async => false;
    await show(t, fullAdmin, user('CUSTOMER', shop: 'Corner Shop', customer: cust()));
    await t.tap(find.byKey(const ValueKey('customer-phone-link'))); await t.pump(); expect(find.text('Could not open the phone app.'), findsOneWidget);
    await t.pumpWidget(const SizedBox()); await t.pump(const Duration(seconds: 6));
    await show(t, fullAdmin, user('CUSTOMER', phone: 'call after 5', shop: 'Corner Shop', customer: cust()));
    expect(find.byKey(const ValueKey('customer-phone-link')), findsNothing); expect(find.text('call after 5'), findsOneWidget);
    await t.pumpWidget(const SizedBox()); await show(t, fullAdmin, user('CUSTOMER', phone: '', shop: 'Corner Shop', customer: cust()));
    expect(find.byKey(const ValueKey('customer-phone-link')), findsNothing); expect(find.text('Not recorded'), findsOneWidget);
  });

  testWidgets('admin sees Edit, Reset password and Deactivate for someone else', (t) async {
    await show(t, fullAdmin, user('CUSTOMER', shop: 'Corner Shop', customer: cust()));
    expect(inActions(find.text('Edit')), findsOneWidget); expect(inActions(find.text('Reset password')), findsOneWidget); expect(inActions(find.text('Deactivate')), findsOneWidget);
  });
  testWidgets('office staff may edit a customer but not reset passwords or edit a salesman; a read-only user sees no actions', (t) async {
    await show(t, officeCust, user('CUSTOMER', shop: 'Corner Shop', customer: cust()));
    expect(inActions(find.text('Edit')), findsOneWidget); expect(inActions(find.text('Reset password')), findsNothing); expect(inActions(find.text('Deactivate')), findsNothing);
    await t.pumpWidget(const SizedBox()); await show(t, officeCust, user('SALESMAN'));
    expect(actions(), findsNothing);
    await t.pumpWidget(const SizedBox()); await show(t, reader, user('CUSTOMER', shop: 'Corner Shop', customer: cust()));
    expect(actions(), findsNothing);
  });
  testWidgets('you cannot reset or deactivate yourself; an inactive account shows the warning and Activate', (t) async {
    await show(t, fullAdmin, user('ADMIN', id: '1'));
    expect(inActions(find.text('Edit')), findsOneWidget); expect(inActions(find.text('Reset password')), findsNothing); expect(inActions(find.text('Deactivate')), findsNothing);
    await t.pumpWidget(const SizedBox()); await show(t, fullAdmin, user('CUSTOMER', status: 'INACTIVE', shop: 'Corner Shop', customer: cust()));
    expect(find.text('This account is inactive. The person cannot sign in.'), findsOneWidget); expect(inActions(find.text('Activate')), findsOneWidget);
  });
  testWidgets('Reset password still opens its dialog', (t) async {
    await show(t, fullAdmin, user('CUSTOMER', shop: 'Corner Shop', customer: cust()));
    await t.tap(inActions(find.text('Reset password'))); await t.pumpAndSettle();
    expect(find.text('Reset password for Person One'), findsOneWidget);
  });

  for (final w in [320.0, 360.0, 375.0, 390.0, 430.0, 600.0, 768.0, 820.0, 1024.0, 1280.0, 1440.0]) {
    testWidgets('no overflow at ${w.toInt()} px (customer with a long shop name and a long address)', (t) async {
      final c = cust()..['address'] = '14/2B, Very Long Street Name Near The Old Market Junction'..['shopName'] = 'The Extremely Long Named Corner Provision Stores And General Merchants';
      await show(t, fullAdmin, user('CUSTOMER', phone: '+91 98765 43210', shop: 'The Extremely Long Named Corner Provision Stores And General Merchants', customer: c), w: w);
      expect(t.takeException(), isNull);
    });
  }
}
