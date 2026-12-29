import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/inventory/load_rounds.dart';
import 'package:inaivo/features/inventory/load_screens.dart';
import 'package:inaivo/features/inventory/vehicle_sheets.dart';

import 'role_parity_test.dart' show Server, host, size;

const admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['inventory:read', 'inventory:write', 'inventory:approve']);
Map<String, dynamic> row(String id, String number, {String direction = 'LOAD', String date = '2026-12-29', int cases = 0, String status = 'APPROVED'}) => {'id': id, 'loadNumber': number, 'direction': direction, 'status': status,
  'loadDate': date, 'vehicleName': 'Bisleri Auto', 'registrationNumber': 'TN52L1392', 'salesmanName': 'Gokul', 'createdByName': 'Rathish', 'cases': cases, 'loosePieces': 0, 'itemCount': 1, 'approvedAt': '${date}T07:00:00Z'};
Map<String, dynamic> detail(Map<String, dynamic> r, int pieces) => {...r, 'vehicleId': 'v1', 'godown': 'Main Godown', 'items': [{'productId': 'p1', 'productName': 'Bovonto 1.5L', 'piecesPerCase': 12, 'totalPieces': pieces}]};

void main() {
  final first = row('a', 'VL-2612-00001', cases: 19), extra = row('b', 'VL-2612-00002', cases: 1);

  test('one trip per vehicle and full date; an unloading or the same day next year starts another', () {
    expect(loadTrips([extra, first]).single.map((r) => r['id']), ['a', 'b']);
    expect(loadTrips([first, row('n', 'VL-2712-00001', date: '2027-12-29')]).length, 2);
    final after = loadTrips([first, row('u', 'VL-2612-00002', direction: 'UNLOAD'), row('c', 'VL-2612-00003')]);
    expect(after.length, 3);
    final list = combineLoadRows([extra, first, row('old', 'VL-2612-00000', date: '2026-12-28')]);
    expect(list.length, 2);
    expect((list.first['rounds'] as List).length, 2);
  });

  testWidgets('the list card and the load page show the full quantity with each round', (t) async {
    final server = Server({'/inventory/loads': {'items': [extra, first], 'total': 2}, '/inventory/loads/a': detail(first, 228), '/inventory/loads/b': detail(extra, 12)});
    for (final w in [320.0, 390.0]) {
      size(t, w, 2600);
      await t.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: LoadTripCard(combineLoadRows([extra, first]).single))), admin, server));
      await t.pumpAndSettle();
      expect(find.text('20 cases'), findsOneWidget);
      expect(find.textContaining('Extra load 1'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(host(const LoadDetailScreen(id: 'b'), admin, server));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('full-total')), findsOneWidget);
      expect(find.text('First load: 19 cases · Extra load 1: 1 case'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the combined sheet is made as a PDF', (t) async {
    await t.runAsync(() async {
      final bytes = await buildTripSheet([detail(first, 228), detail(extra, 12)], {'p1': (12, 970.0)}, agency: 'SRS Agencies');
      File('../../build/local_sheet_preview/trip-sheet.pdf')..createSync(recursive: true)..writeAsBytesSync(bytes);
    });
  });
}
