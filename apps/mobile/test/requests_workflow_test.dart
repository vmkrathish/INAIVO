import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/requests/customer_request_form.dart';
import 'package:inaivo/features/requests/location_update_screen.dart';
import 'package:inaivo/features/requests/requests_screens.dart';
import 'role_parity_test.dart' show Server, host, size;

// Permissions mirror backend/app/security/permissions.py: only a salesman raises a customer request; the office and the administrator review it.
const admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['request:review', 'route:read', 'catalogue:read']);
const office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['request:review', 'route:read', 'catalogue:read']);
const sales = AuthUser(id: '3', fullName: 'Salesman', role: 'SALESMAN', phone: '3', permissions: ['request:customer:create', 'route:read', 'catalogue:read']);

const r1 = '00000000-0000-4000-8000-000000000070';
const caps = {'routeScope': true, 'shopLocation': true, 'agencyAddressDetail': true, 'customerRequestDetails': true};   // the server's database has migration 0059
Map<String, dynamic> creq([Map<String, dynamic> o = const {}]) => {'id': 'c1', 'requestNumber': 'CRQ-9', 'requestType': 'NEW_CUSTOMER', 'status': 'PENDING', 'requestedAt': '2026-12-01T10:00:00Z', 'requestedByName': 'Ravi', 'requestedByRole': 'SALESMAN',
  'shopName': 'Fresh Mart', 'ownerName': 'Owner', 'phone': '9000011111', 'altPhone': '9000022222', 'address': '5 Temple Road', 'city': 'Salem', 'district': 'Salem', 'state': 'Tamil Nadu', 'postalCode': '636007', 'routeId': r1, 'routeName': 'Salem road',
  'latitude': null, 'longitude': null, 'notes': 'near the bus stand', 'events': [{'id': 'e1', 'event': 'SUBMITTED', 'createdAt': '2026-12-01T10:00:00Z', 'actorName': 'Ravi'}], 'editable': false, 'decidable': false, ...o};
final routesList = [{'id': r1, 'name': 'Salem road', 'active': true}, {'id': '71', 'name': 'Closed road', 'active': false}];

void main() {
  group('customer request detail: who may decide', () {
    testWidgets('a reviewer is offered Approve, Return and Reject', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const CustomerRequestDetailScreen(id: 'c1'), office, Server({'/customer-requests/c1': creq({'decidable': true}), '/routes': routesList, '/capabilities': caps})));
      await t.pumpAndSettle();
      for (final l in ['Approve', 'Return for correction', 'Reject']) { expect(find.text(l), findsWidgets, reason: l); }
    });
    testWidgets('a request the server marks as not decidable offers no decision', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const CustomerRequestDetailScreen(id: 'c1'), office, Server({'/customer-requests/c1': creq(), '/routes': routesList, '/capabilities': caps})));
      await t.pumpAndSettle();
      expect(find.text('Fresh Mart'), findsWidgets);
      expect(find.text('Approve'), findsNothing); expect(find.text('Reject'), findsNothing);
      expect(find.textContaining('Waiting for the office'), findsOneWidget);
    });
    testWidgets('the owner of a returned request sees the reason and a way to correct it', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const CustomerRequestDetailScreen(id: 'c1'), sales, Server({'/customer-requests/c1': creq({'status': 'RETURNED', 'reviewNote': 'Add the GPS point', 'reviewedByName': 'Admin', 'editable': true}), '/routes': routesList, '/capabilities': caps})));
      await t.pumpAndSettle();
      expect(find.textContaining('Add the GPS point'), findsOneWidget); expect(find.text('Correct and resend'), findsOneWidget);
    });
    testWidgets('approving a new customer needs a route, and rejecting needs a reason', (t) async {
      size(t, 900, 2400);
      final server = Server({'/customer-requests/c1': creq({'decidable': true, 'routeId': null, 'routeName': null}), '/routes': routesList, '/capabilities': caps});
      await t.pumpWidget(host(const CustomerRequestDetailScreen(id: 'c1'), office, server));
      await t.pumpAndSettle();
      await t.tap(find.text('Approve').first); await t.pumpAndSettle();
      await t.tap(find.text('Approve and register customer')); await t.pumpAndSettle();
      expect(find.textContaining('Choose a route'), findsOneWidget); expect(server.posts('/approve'), isEmpty);
      await t.tap(find.text('Back')); await t.pumpAndSettle();
      await t.tap(find.text('Reject').first); await t.pumpAndSettle();
      await t.tap(find.text('Confirm rejection')); await t.pumpAndSettle();
      expect(find.textContaining('Give the reason'), findsOneWidget); expect(server.posts('/reject'), isEmpty);
    });
  });

  group('customer request form', () {
    testWidgets('only the shop name, phone, city and PIN code are required, and each is named', (t) async {
      size(t, 900, 4600);
      final server = Server({'/routes': routesList, '/capabilities': caps});
      await t.pumpWidget(host(const CustomerRequestFormScreen(), sales, server));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('send-request'))); await t.tap(find.byKey(const Key('send-request'))); await t.pumpAndSettle();
      for (final m in ['Enter the shop name.', 'Enter a 10-digit phone number.', 'Enter the city.', 'Enter the 6-digit PIN code.']) { expect(find.text(m), findsOneWidget, reason: m); }
      expect(server.posts('/customer-requests'), isEmpty);
      for (final (label, v) in [('Shop name *', 'Fresh Mart'), ('Phone *', '9000011111'), ('City *', 'Salem'), ('PIN code *', '636007')]) {
        await t.enterText(find.widgetWithText(TextField, label), v);
      }
      await t.ensureVisible(find.byKey(const Key('send-request'))); await t.tap(find.byKey(const Key('send-request'))); await t.pumpAndSettle();
      final sent = server.calls.firstWhere((c) => c.method == 'POST' && c.path == '/customer-requests').data as Map;
      expect(sent, containsPair('ownerName', 'Fresh Mart')); expect(sent, containsPair('address', 'Salem'));
    });
    testWidgets('one page: offers only active routes and submits every field', (t) async {
      size(t, 900, 4600);
      final server = Server({'/routes': routesList, '/capabilities': caps});
      await t.pumpWidget(host(const CustomerRequestFormScreen(), sales, server));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('more-details'))); await t.pumpAndSettle();
      for (final (label, v) in [('Shop name *', 'Fresh Mart'), ('Owner name', 'Owner'), ('Phone *', '9000011111'), ('Alternate phone', '9000022222'), ('Address', '5 Temple Road'), ('City *', 'Salem'), ('District', 'Salem'), ('PIN code *', '636007')]) {
        await t.enterText(find.widgetWithText(TextField, label), v);
      }
      await t.tap(find.byType(DropdownButtonFormField<String>)); await t.pumpAndSettle();
      expect(find.text('Closed road'), findsNothing); await t.tap(find.text('Salem road').last); await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('send-request'))); await t.tap(find.byKey(const Key('send-request'))); await t.pumpAndSettle();
      final sent = server.calls.firstWhere((c) => c.method == 'POST' && c.path == '/customer-requests').data as Map;
      expect(sent, containsPair('shopName', 'Fresh Mart')); expect(sent, containsPair('altPhone', '9000022222')); expect(sent, containsPair('routeId', r1)); expect(sent, containsPair('state', 'Tamil Nadu')); expect(sent.containsKey('latitude'), isFalse);
    });
  });

  group('without migration 0059 on the server', () {
    testWidgets('the extra shop details are hidden and never sent, and Return for correction is not offered', (t) async {
      size(t, 900, 4600);
      final server = Server({'/routes': routesList, '/capabilities': {...caps, 'customerRequestDetails': false}});
      await t.pumpWidget(host(const CustomerRequestFormScreen(), sales, server));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('more-details'))); await t.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Alternate phone'), findsNothing); expect(find.widgetWithText(TextField, 'District'), findsNothing); expect(find.widgetWithText(TextField, 'State'), findsNothing);
      for (final (label, v) in [('Shop name *', 'Fresh Mart'), ('Owner name', 'Owner'), ('Phone *', '9000011111'), ('Address', '5 Temple Road'), ('City *', 'Salem'), ('PIN code *', '636007')]) {
        await t.enterText(find.widgetWithText(TextField, label), v);
      }
      await t.ensureVisible(find.byKey(const Key('send-request'))); await t.tap(find.byKey(const Key('send-request'))); await t.pumpAndSettle();
      final sent = server.calls.firstWhere((c) => c.method == 'POST' && c.path == '/customer-requests').data as Map;
      expect(sent, containsPair('shopName', 'Fresh Mart')); expect(sent.containsKey('altPhone'), isFalse); expect(sent.containsKey('district'), isFalse); expect(sent.containsKey('state'), isFalse);
    });
    testWidgets('a reviewer can approve and reject but is not offered Return for correction', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const CustomerRequestDetailScreen(id: 'c1'), office, Server({'/customer-requests/c1': creq({'decidable': true}), '/routes': routesList, '/capabilities': {...caps, 'customerRequestDetails': false}})));
      await t.pumpAndSettle();
      expect(find.text('Approve'), findsWidgets); expect(find.text('Reject'), findsWidgets); expect(find.text('Return for correction'), findsNothing);
    });
  });

  group('location update', () {
    testWidgets('type to find the shop, tap the map, send the pin; no number fields', (t) async {
      size(t, 900, 2800);
      final server = Server({'/sales/customers': [{'id': 'c1', 'shopName': 'Fresh Mart', 'city': 'Salem', 'phone': '9000011111'}, {'id': 'c2', 'shopName': 'Sri Stores', 'city': 'Attur', 'phone': '9000022222'}]});
      await t.pumpWidget(host(const LocationUpdateScreen(), sales, server));
      await t.pumpAndSettle();
      expect(find.text('Latitude'), findsNothing); expect(find.text('New latitude'), findsNothing);
      await t.tap(find.byKey(const Key('send-location'))); await t.pumpAndSettle();
      expect(find.text('Choose the shop.'), findsOneWidget);
      await t.enterText(find.byKey(const Key('shop-search')), 'sri'); await t.pumpAndSettle();
      expect(find.text('Fresh Mart'), findsNothing);
      await t.tap(find.text('Sri Stores')); await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('send-location'))); await t.pumpAndSettle();
      expect(find.text('Pin the shop on the map.'), findsOneWidget);
      expect(server.posts('/customer-requests'), isEmpty);
    });
  });

  group('live name and phone check', () {
    testWidgets('a used name is shown with the next number, and blocks sending until changed', (t) async {
      size(t, 900, 4600);
      final server = Server({'/routes': routesList, '/capabilities': caps, '/customers/name-check': {'nameTaken': true, 'phoneTaken': false, 'suggestion': 'Indian Bakes 2', 'matches': [{'shopName': 'Indian Bakes', 'city': 'Salem', 'pending': false}]}});
      await t.pumpWidget(host(const CustomerRequestFormScreen(), sales, server));
      await t.pumpAndSettle();
      for (final (label, v) in [('Shop name *', 'Indian Bakes'), ('City *', 'Salem'), ('PIN code *', '636007'), ('Phone *', '9000011111')]) {
        await t.enterText(find.widgetWithText(TextField, label), v);
      }
      await t.pump(const Duration(milliseconds: 500)); await t.pumpAndSettle();
      expect(find.text('This shop name already exists.'), findsOneWidget); expect(find.text('SIMILAR SHOPS'), findsOneWidget); expect(find.text('Salem'), findsWidgets);
      await t.ensureVisible(find.byKey(const Key('send-request'))); await t.tap(find.byKey(const Key('send-request'))); await t.pumpAndSettle();
      expect(server.posts('/customer-requests'), isEmpty);
      await t.ensureVisible(find.byKey(const ValueKey('use-suggestion'))); await t.tap(find.byKey(const ValueKey('use-suggestion'))); await t.pump();
      expect(find.text('Indian Bakes 2'), findsWidgets);
    });
  });
}

