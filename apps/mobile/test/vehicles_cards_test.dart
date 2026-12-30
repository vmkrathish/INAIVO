import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/ops_screens.dart';

import 'role_parity_test.dart' show Server, host, officeUser, size;

/// Vehicles & Loading parity with the web redesign. MOCKED API with fictional vehicles; nothing is loaded, assigned or changed.
const _manager = AuthUser(id: '9', fullName: 'Manager', role: 'ADMIN', phone: '9', permissions: ['inventory:read', 'inventory:write', 'vehicle:manage', 'user:read']);
final _vehicles = [
  {'id': 'v1', 'registrationNumber': 'TN 30 AB 1234', 'vehicleName': 'Tempo 1', 'active': true, 'locationId': 'l1', 'salesmanId': 's1', 'salesmanName': 'Sana Salesman', 'totalPieces': 1440, 'productCount': 6},
  {'id': 'v2', 'registrationNumber': 'TN 30 CD 5678', 'vehicleName': 'Tempo 2 With A Very Long Display Name', 'active': true, 'locationId': 'l2', 'salesmanId': null, 'salesmanName': null, 'totalPieces': 0, 'productCount': 0},
  {'id': 'v3', 'registrationNumber': 'TN 01 ZZ 9999', 'vehicleName': 'Old Lorry', 'active': false, 'locationId': 'l3', 'salesmanId': null, 'salesmanName': null, 'totalPieces': 1, 'productCount': 1},
];
Server _server() => Server({
  '/inventory/vehicles': _vehicles,
  '/inventory/vehicles/v1/stock': {'items': [{'productId': 'p1', 'productName': 'Coca-Cola 600ml', 'productCode': 'COCA', 'piecesPerCase': 24, 'totalPieces': 54, 'cases': 2, 'loosePieces': 6}], 'total': 1},
  '/inventory/loads': {'items': <dynamic>[], 'total': 0},
  '/files/download-urls': {'items': <dynamic>[], 'missing': <dynamic>[]},
});

void main() {
  for (final w in [360.0, 390.0, 768.0]) {
    testWidgets('${w.toInt()}px: a card per vehicle with plate, status, salesman or "Not assigned", and both actions; no overflow', (t) async {
      size(t, w, 2200);
      await t.pumpWidget(host(const VehicleListScreen(), _manager, _server())); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('vehicle-v1')), findsOneWidget); expect(find.byKey(const ValueKey('vehicle-v2')), findsOneWidget);
      expect(find.text('TN 30 AB 1234'), findsOneWidget); expect(find.text('Sana Salesman'), findsOneWidget);
      expect(find.text('Not assigned'), findsNWidgets(2));                       // v2 and v3
      expect(find.text('Change salesman'), findsOneWidget); expect(find.text('Assign salesman'), findsNWidgets(2));
      expect(find.text('Inactive'), findsOneWidget);
      expect(find.text('1,440 pieces on board', findRichText: true), findsNothing);   // the counts live inside one line of text
      expect(find.textContaining('6 products · 1,440 pieces on board'), findsOneWidget);
    });
  }
  testWidgets('Stock opens what is on board; a role that cannot manage vehicles gets Stock but no assign button', (t) async {
    size(t, 390, 2200);
    await t.pumpWidget(host(const VehicleListScreen(), officeUser, _server())); await t.pumpAndSettle();
    expect(find.text('Assign salesman'), findsNothing); expect(find.text('Change salesman'), findsNothing);
    await t.tap(find.text('Stock').first); await t.pumpAndSettle();
    expect(find.text('Stock on Tempo 1'), findsOneWidget); expect(find.text('Coca-Cola 600ml'), findsOneWidget); expect(find.textContaining('2 cases + 6 pieces'), findsOneWidget);
    Navigator.of(t.element(find.text('Stock on Tempo 1'))).pop(); await t.pumpAndSettle();   // close the sheet
    expect(find.byKey(const Key('back-to-loading')), findsOneWidget);
  });
  testWidgets('the home screen lists the loading requests and opens the vehicles from a button', (t) async {
    size(t, 390, 2200);
    await t.pumpWidget(host(const VehiclesScreen(), officeUser, _server())); await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('vehicle-v1')), findsNothing);
    expect(find.byKey(const Key('open-vehicles')), findsOneWidget);
    expect(find.text('No loads yet'), findsOneWidget);
  });
}
