import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/ops_screens.dart';
import 'package:inaivo/features/inventory/vehicle_history.dart';

import 'role_parity_test.dart' show Server, host, salesUser, size;

/// Several salesmen per vehicle and the day-by-day vehicle history. MOCKED API with fictional data.
const _admin = AuthUser(id: '9', fullName: 'Manager', role: 'ADMIN', phone: '9', permissions: ['inventory:read', 'vehicle:manage', 'user:read']);
Server _server() => Server({
  '/inventory/vehicles': [{'id': 'v1', 'registrationNumber': 'TN 30 AB 1234', 'vehicleName': 'Tempo 1', 'active': true, 'locationId': 'l1', 'salesmanId': 's1', 'salesmanName': 'Asha, Bala',
    'salesmen': [{'id': 's1', 'name': 'Asha'}, {'id': 's2', 'name': 'Bala'}], 'totalPieces': 24, 'productCount': 1}],
  '/users': {'items': [{'id': 's1', 'fullName': 'Asha'}, {'id': 's2', 'fullName': 'Bala'}, {'id': 's3', 'fullName': 'Chitra'}]},
  '/inventory/vehicles/v1/history': {'vehicle': {'id': 'v1', 'vehicleName': 'Tempo 1', 'registrationNumber': 'TN 30 AB 1234'}, 'salesmen': [{'id': 's1', 'name': 'Asha'}],
    'days': [{'date': '2026-12-20', 'summary': {'openingPieces': 0, 'loadedPieces': 24, 'unloadedPieces': 0, 'soldPieces': null, 'closingPieces': null, 'dispatchBilledPieces': 12, 'complimentaryPieces': 1},
      'loads': [{'id': 'x', 'number': 'VL-1', 'direction': 'LOAD', 'status': 'APPROVED', 'at': '2026-12-20T08:00:00+05:30', 'createdBy': 'Office', 'approvedBy': 'Admin', 'items': [{'name': 'Cola', 'pieces': 24, 'perCase': 12}]}],
      'bills': [{'invoiceId': 'i1', 'invoiceNumber': 'INV-1', 'orderId': 'o1', 'orderNumber': 'ORD-1', 'shop': 'Alpha Stores', 'dispatchNumber': 'DSP-1', 'status': 'DELIVERED', 'salesman': 'Asha', 'items': [{'name': 'Cola', 'pieces': 12, 'perCase': 12, 'complimentary': false}]}],
      'orders': []}]},
});

void main() {
  testWidgets('a vehicle shows every salesman and the multi-select saves the whole set', (t) async {
    size(t, 390, 2200);
    final server = _server();
    await t.pumpWidget(host(const VehicleListScreen(), _admin, server)); await t.pumpAndSettle();
    expect(find.text('Asha'), findsOneWidget); expect(find.text('Bala'), findsOneWidget); expect(find.text('History'), findsOneWidget);
    await t.tap(find.text('Assign salesmen')); await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('pick-s2'))); await t.tap(find.byKey(const ValueKey('pick-s3'))); await t.pumpAndSettle();
    await t.tap(find.text('Save assignment')); await t.pumpAndSettle();
    final put = server.calls.lastWhere((c) => c.method == 'PUT');
    expect(put.path, '/inventory/vehicles/v1/salesmen');
    expect(Set.of((put.data as Map)['salesmanIds'] as List), {'s1', 's3'});
    // after saving: success message, no error message, and the list is read again
    expect(find.text('Assignment saved.'), findsOneWidget);
    expect(find.textContaining('Something went wrong'), findsNothing);
    expect(server.calls.where((c) => c.method == 'GET' && c.path == '/inventory/vehicles').length, greaterThan(1));
  });

  testWidgets('history: unavailable figures say so (not zero), shop bills expand, no amounts', (t) async {
    size(t, 390, 2600);
    await t.pumpWidget(host(const VehicleHistoryScreen(id: 'v1'), salesUser, _server())); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('20-12-2026'), findsOneWidget);
    expect(find.text('Not available'), findsNWidgets(2));
    await t.tap(find.text('Alpha Stores')); await t.pumpAndSettle();
    expect(find.text('Cola'), findsOneWidget);
    expect(find.textContaining('₹'), findsNothing);
  });
}
