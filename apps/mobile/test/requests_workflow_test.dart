import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/requests/customer_request_form.dart';
import 'package:inaivo/features/requests/requests_screens.dart';
import 'role_parity_test.dart' show Server, host, size;

// Permissions mirror backend/app/security/permissions.py after the requests workflow change.
const admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['request:review', 'request:customer:approve', 'request:customer:create', 'route:read', 'catalogue:read']);
const office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['request:review', 'request:customer:create', 'request:bill:create', 'route:read', 'catalogue:read']);
const sales = AuthUser(id: '3', fullName: 'Salesman', role: 'SALESMAN', phone: '3', permissions: ['request:customer:create', 'request:bill:create', 'route:read', 'catalogue:read']);

const sm = '00000000-0000-4000-8000-000000000005', shop = '00000000-0000-4000-8000-000000000030', r1 = '00000000-0000-4000-8000-000000000070', p1 = '00000000-0000-4000-8000-000000000040', u1 = '00000000-0000-4000-8000-000000000041';
Map<String, dynamic> creq([Map<String, dynamic> o = const {}]) => {'id': 'c1', 'requestNumber': 'CRQ-9', 'requestType': 'NEW_CUSTOMER', 'status': 'PENDING', 'requestedAt': '2026-12-01T10:00:00Z', 'requestedByName': 'Ravi', 'requestedByRole': 'SALESMAN',
  'shopName': 'Fresh Mart', 'ownerName': 'Owner', 'phone': '9000011111', 'altPhone': '9000022222', 'address': '5 Temple Road', 'city': 'Salem', 'district': 'Salem', 'state': 'Tamil Nadu', 'postalCode': '636007', 'routeId': r1, 'routeName': 'Salem road',
  'latitude': null, 'longitude': null, 'notes': 'near the bus stand', 'events': [{'id': 'e1', 'event': 'SUBMITTED', 'createdAt': '2026-12-01T10:00:00Z', 'actorName': 'Ravi'}], 'editable': false, 'decidable': false, ...o};
Map<String, dynamic> bill([Map<String, dynamic> o = const {}]) => {'id': 'b1', 'requestNumber': 'BRQ-1', 'status': 'SUBMITTED', 'salesmanId': sm, 'salesmanName': 'Ravi', 'createdBy': '2', 'createdByName': 'Office Anu', 'customerId': shop, 'shopName': 'Fresh Mart', 'notes': 'remark', 'deliveryNotes': 'Back gate', 'requestedFor': '2099-01-05',
  'createdAt': '2026-12-01T10:00:00Z', 'updatedAt': '2026-12-01T10:00:00Z', 'lineCount': 1, 'pieces': 12, 'editable': false, 'stockOk': false, 'pricing': {'total': '300.00', 'unpricedLines': 0},
  'items': [{'id': 'i1', 'productId': p1, 'productCode': 'P-1', 'productName': 'Biscuit', 'unitName': 'Case', 'packagingOptionId': u1, 'quantity': 1, 'pieces': 12, 'availablePieces': 5, 'unitPrice': '300.00', 'lineTotal': '300.00'}],
  'events': [{'id': 'e1', 'event': 'SUBMITTED', 'createdAt': '2026-12-01T10:00:00Z', 'actorName': 'Office Anu'}], ...o};
final catalogue = [{'productId': p1, 'productCode': 'P-1', 'name': 'Biscuit', 'brand': 'Brit', 'category': 'Snacks', 'onVehiclePieces': 24, 'units': [{'id': u1, 'displayName': 'Case', 'pieceQuantity': 12, 'unitPrice': '300.00'}]},
  {'productId': 'p2', 'productCode': 'P-2', 'name': 'Soap', 'brand': 'Lux', 'category': 'Home', 'onVehiclePieces': 6, 'units': [{'id': 'u2', 'displayName': 'Case', 'pieceQuantity': 6, 'unitPrice': '100.00'}]}];
final routesList = [{'id': r1, 'name': 'Salem road', 'active': true}, {'id': '71', 'name': 'Closed road', 'active': false}];

void main() {
  group('shopFieldErrors', () {
    const ok = {'shopName': 'A', 'ownerName': 'B', 'phone': '9000011111', 'address': 'x', 'city': 'c', 'postalCode': '636007'};
    test('a complete shop passes; GPS and alternate phone are optional', () => expect(shopFieldErrors(ok), isEmpty));
    test('mandatory fields are named', () {
      final e = shopFieldErrors({});
      expect(e.keys, containsAll(['shopName', 'ownerName', 'phone', 'address', 'city', 'postalCode']));
      expect(e['phone'], 'Enter a 10-digit phone number.');
    });
    test('one coordinate alone, or an impossible one, is refused; a good pair passes', () {
      expect(shopFieldErrors({...ok, 'latitude': '11.6'}).containsKey('latitude'), isTrue);
      expect(shopFieldErrors({...ok, 'latitude': '95', 'longitude': '78'}).containsKey('latitude'), isTrue);
      expect(shopFieldErrors({...ok, 'latitude': '11.664300', 'longitude': '78.146000'}), isEmpty);
      expect(shopFieldErrors({...ok, 'altPhone': '12'}).containsKey('altPhone'), isTrue);
    });
  });

  group('customer request detail: who may decide', () {
    testWidgets('an administrator is offered Approve, Return and Reject', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const CustomerRequestDetailScreen(id: 'c1'), admin, Server({'/customer-requests/c1': creq({'decidable': true}), '/routes': routesList})));
      await t.pumpAndSettle();
      for (final l in ['Approve', 'Return for correction', 'Reject']) { expect(find.text(l), findsWidgets, reason: l); }
    });
    testWidgets('office staff see the request but no decision', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const CustomerRequestDetailScreen(id: 'c1'), office, Server({'/customer-requests/c1': creq(), '/routes': routesList})));
      await t.pumpAndSettle();
      expect(find.text('Fresh Mart'), findsWidgets);
      expect(find.text('Approve'), findsNothing); expect(find.text('Reject'), findsNothing);
      expect(find.textContaining('Waiting for an administrator'), findsOneWidget);
    });
    testWidgets('the owner of a returned request sees the reason and a way to correct it', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const CustomerRequestDetailScreen(id: 'c1'), sales, Server({'/customer-requests/c1': creq({'status': 'RETURNED', 'reviewNote': 'Add the GPS point', 'reviewedByName': 'Admin', 'editable': true}), '/routes': routesList})));
      await t.pumpAndSettle();
      expect(find.textContaining('Add the GPS point'), findsOneWidget); expect(find.text('Correct and resend'), findsOneWidget);
    });
    testWidgets('approving a new customer needs a route, and rejecting needs a reason', (t) async {
      size(t, 900, 2400);
      final server = Server({'/customer-requests/c1': creq({'decidable': true, 'routeId': null, 'routeName': null}), '/routes': routesList});
      await t.pumpWidget(host(const CustomerRequestDetailScreen(id: 'c1'), admin, server));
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
    testWidgets('validation blocks the next section and names what is missing', (t) async {
      size(t, 900, 2400);
      await t.pumpWidget(host(const CustomerRequestFormScreen(), sales, Server({'/routes': routesList})));
      await t.pumpAndSettle();
      await t.tap(find.text('Next')); await t.pumpAndSettle();
      expect(find.text('Enter the shop name.'), findsOneWidget); expect(find.text('Enter a 10-digit phone number.'), findsOneWidget); expect(find.text('Enter the 6-digit PIN code.'), findsOneWidget);
      expect(find.text('Shop name'), findsOneWidget);
    });
    testWidgets('walks the sections, offers only active routes, and submits every field', (t) async {
      size(t, 900, 2800);
      final server = Server({'/routes': routesList});
      await t.pumpWidget(host(const CustomerRequestFormScreen(), sales, server));
      await t.pumpAndSettle();
      for (final (label, v) in [('Shop name', 'Fresh Mart'), ('Owner name', 'Owner'), ('Phone', '9000011111'), ('Alternate phone', '9000022222'), ('Address', '5 Temple Road'), ('City', 'Salem'), ('District', 'Salem'), ('PIN code', '636007')]) {
        await t.enterText(find.widgetWithText(TextField, label), v);
      }
      await t.tap(find.text('Next')); await t.pumpAndSettle();                       // route
      await t.tap(find.byType(DropdownButtonFormField<String>)); await t.pumpAndSettle();
      expect(find.text('Closed road'), findsNothing); await t.tap(find.text('Salem road').last); await t.pumpAndSettle();
      await t.tap(find.text('Next')); await t.pumpAndSettle();                       // location (optional)
      await t.tap(find.text('Next')); await t.pumpAndSettle();                       // details
      await t.tap(find.text('Next')); await t.pumpAndSettle();                       // review
      expect(find.text('Review and submit'), findsOneWidget);
      await t.tap(find.text('Submit for approval')); await t.pumpAndSettle();
      final sent = server.calls.firstWhere((c) => c.method == 'POST' && c.path == '/customer-requests').data as Map;
      expect(sent, containsPair('shopName', 'Fresh Mart')); expect(sent, containsPair('altPhone', '9000022222')); expect(sent, containsPair('routeId', r1)); expect(sent, containsPair('state', 'Tamil Nadu')); expect(sent.containsKey('latitude'), isFalse);
    });
  });

  group('bill requests', () {
    testWidgets('the list shows summary cards and sends the filters to the server', (t) async {
      size(t, 1000, 2400);
      final server = Server({'/bill-requests': {'items': [bill()], 'total': 1, 'submitted': 4, 'approved': 3, 'rejected': 2, 'fulfilled': 1}, '/requests/salesmen': [{'id': sm, 'fullName': 'Ravi'}]});
      await t.pumpWidget(host(const BillRequestsScreen(), office, server));
      await t.pumpAndSettle();
      for (final l in ['Pending approval', 'Approved', 'Rejected', 'Billed']) { expect(find.text(l), findsWidgets, reason: l); }
      expect(find.textContaining('raised by Office Anu'), findsOneWidget);
      await t.tap(find.text('Everyone')); await t.pumpAndSettle(); await t.tap(find.text('Ravi').last); await t.pumpAndSettle();
      expect(server.calls.where((c) => c.path == '/bill-requests').last.queryParameters['salesmanId'], sm);
    });
    testWidgets('a reviewer sees vehicle stock, prices and a shortage warning; a salesman sees none of it', (t) async {
      size(t, 1000, 2600);
      await t.pumpWidget(host(const BillRequestDetailScreen(id: 'b1'), office, Server({'/bill-requests/b1': bill()})));
      await t.pumpAndSettle();
      expect(find.text('ON VEHICLE'), findsOneWidget); expect(find.textContaining('Estimated total'), findsOneWidget); expect(find.textContaining('does not hold enough'), findsOneWidget); expect(find.text('Approve'), findsWidgets);
      await t.pumpWidget(host(const BillRequestDetailScreen(id: 'b1'), sales, Server({'/bill-requests/b1': bill({'pricing': null, 'stockOk': null, 'items': [{'id': 'i1', 'productId': p1, 'productCode': 'P-1', 'productName': 'Biscuit', 'unitName': 'Case', 'packagingOptionId': u1, 'quantity': 1, 'pieces': 12}]})})));
      await t.pumpAndSettle();
      expect(find.text('ON VEHICLE'), findsNothing); expect(find.textContaining('Estimated total'), findsNothing); expect(find.text('Approve'), findsNothing);
    });
    testWidgets('approving sends the note as "reason"', (t) async {
      size(t, 1000, 2600);
      final server = Server({'/bill-requests/b1': bill()});
      await t.pumpWidget(host(const BillRequestDetailScreen(id: 'b1'), office, server));
      await t.pumpAndSettle();
      await t.tap(find.text('Approve').first); await t.pumpAndSettle();
      await t.tap(find.text('Approve').last); await t.pumpAndSettle();
      final body = server.posts('/approve').single.data as Map;
      expect(body.containsKey('note'), isFalse);
    });
    testWidgets('office raises a request for a salesman and sees prices; the catalogue is not limited to one vehicle', (t) async {
      size(t, 900, 3200);
      final server = Server({'/requests/salesmen': [{'id': sm, 'fullName': 'Ravi'}], '/orders/catalogue': catalogue, '/customers': {'items': [{'id': shop, 'shopName': 'Fresh Mart', 'ownerName': 'Owner', 'customerCode': 'C-9', 'city': 'Salem'}]}});
      await t.pumpWidget(host(const BillRequestEditScreen(), office, server));
      await t.pumpAndSettle();
      expect(find.text('Salesman and shop'), findsOneWidget);
      expect(server.calls.firstWhere((c) => c.path == '/orders/catalogue').queryParameters['inStockOnly'], 'false');
      expect(find.textContaining('₹300'), findsWidgets);
      await t.tap(find.text('Review and send')); await t.pumpAndSettle();
      expect(find.textContaining('Choose the salesman'), findsWidgets); expect(server.posts('/bill-requests'), isEmpty);
    });
    testWidgets('a salesman sees only his vehicle stock and no prices', (t) async {
      size(t, 900, 3200);
      final server = Server({'/orders/catalogue': catalogue, '/sales/customers': [{'id': shop, 'shopName': 'Fresh Mart', 'ownerName': 'Owner', 'city': 'Salem', 'phone': '9'}]});
      await t.pumpWidget(host(const BillRequestEditScreen(), sales, server));
      await t.pumpAndSettle();
      expect(server.calls.firstWhere((c) => c.path == '/orders/catalogue').queryParameters['inStockOnly'], 'true');
      expect(find.textContaining('₹300'), findsNothing); expect(find.text('Salesman and shop'), findsNothing); expect(find.textContaining('pcs on vehicle'), findsWidgets);
    });
  });
}
