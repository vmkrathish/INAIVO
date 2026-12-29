import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/customers/customers_screen.dart';
import 'package:inaivo/features/inventory/ops_screens.dart';
import 'package:inaivo/features/inventory/stock_screens.dart';
import 'package:inaivo/features/settings/settings_screen.dart';

import 'customers_module_test.dart' show CustServer;
import 'role_parity_test.dart' show Server, adminUser, host, officeUser, salesUser, size;

/// Vehicles page, Customers for office staff and salesmen, and the low-stock default/override UI. MOCKED API; nothing is changed.
const _dispatcher = AuthUser(id: '9', fullName: 'Boss', role: 'ADMIN', phone: '9', permissions: ['inventory:read', 'inventory:write', 'vehicle:manage', 'dispatch:manage', 'dispatch:read', 'user:read']);

Map<String, dynamic> _row({int low = 120, bool custom = false}) => {
  'productId': 'p1', 'productCode': 'COKE', 'productName': 'Coca-Cola 1.25L', 'brand': null, 'location': 'Main Godown', 'locationId': 'l1', 'piecesPerCase': 12, 'cases': 100, 'loosePieces': 0,
  'totalPieces': 1200, 'status': 'IN_STOCK', 'lowStockAt': low, 'lowStockCustom': custom, 'pendingInwardPieces': 0, 'pendingOutPieces': 0, 'reservedPieces': 0, 'damagedPieces': 0, 'availablePieces': 1200,
};
Server _stock(Map<String, dynamic> row, {int defaultCases = 10}) => Server({
  '/inventory/stock': {'items': [row], 'total': 1, 'categories': [], 'summary': {'products': 1, 'low': 0, 'outOfStock': 0, 'totalPieces': 1200, 'lowStockDefaultCases': defaultCases}},
  '/inventory/stock/p1': {'godown': [row], 'vehicles': []},
});

AuthUser _withPerms(AuthUser u, List<String> perms) => AuthUser(id: u.id, fullName: u.fullName, role: u.role, phone: u.phone, permissions: perms);

void main() {
  group('Vehicles & Loading', () {
    for (final (user, who) in [(_dispatcher, 'admin with dispatch rights'), (officeUser, 'office staff')]) {
      testWidgets('$who: no "Merge Bills & Prepare Route Dispatch" button; Vehicles and Loading requests stay', (t) async {
        size(t, 900, 1800);
        await t.pumpWidget(host(const VehiclesScreen(), user, Server({'/inventory/vehicles': <dynamic>[], '/inventory/loads': {'items': <dynamic>[], 'total': 0}})));
        await t.pumpAndSettle();
        expect(find.textContaining('Merge Bills'), findsNothing);
        expect(find.textContaining('Prepare Route Dispatch'), findsNothing);
        expect(find.byKey(const Key('open-loads')), findsOneWidget); expect(find.textContaining('Loading requests'), findsOneWidget);
        expect(find.text('Load / unload'), findsOneWidget);                                   // the other actions are unchanged
        if (user.role == 'ADMIN') expect(find.text('Add vehicle'), findsWidgets);
      });
    }
  });

  group('Customers for office staff and salesmen', () {
    for (final user in [officeUser, salesUser]) {
      testWidgets('${user.role}: customers of every route are listed and searchable by shop, owner and phone; no admin actions', (t) async {
        size(t, 900, 2400);
        final server = CustServer();
        await t.pumpWidget(host(const CustomersScreen(), user, server)); await t.pumpAndSettle();
        expect(find.text('Alpha Stores'), findsOneWidget); expect(find.text('Beta Mart'), findsOneWidget);          // routes North and South, no route limit
        expect(find.text('North'), findsWidgets); expect(find.text('South'), findsWidgets);
        expect(find.text('Total outstanding balance'), user.role == 'SALESMAN' ? findsNothing : findsOneWidget);       // money is staff-only
        for (final (term, shop) in [('Beta', 'Beta Mart'), ('Owner 1', 'Alpha Stores'), ('900002', 'Beta Mart')]) {
          await t.enterText(find.byType(TextField).first, term); await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle();
          expect(find.text(shop), findsOneWidget, reason: term);
          expect(server.calls.where((c) => c.path == '/customers').last.queryParameters['search'], term);
        }
        expect(find.text('Add customer'), findsNothing); expect(find.text('Deactivate'), findsNothing);
      });
    }
  });

  group('Low-stock threshold', () {
    testWidgets('a product without its own level shows "Default" and the default in cases, with no Use default button', (t) async {
      size(t, 420, 2400);
      await t.pumpWidget(host(const GodownStockScreen(), adminUser, _stock(_row(low: 144), defaultCases: 12))); await t.pumpAndSettle();
      expect(find.textContaining('Alert threshold: 12 cases · Default'), findsOneWidget);
      await t.tap(find.text('Coca-Cola 1.25L')); await t.pumpAndSettle();
      expect(find.textContaining('Using the default of 12 cases = 144 pieces for this product (12 per case)'), findsOneWidget);
      expect(find.byKey(const Key('use-default')), findsNothing);
    });

    testWidgets('a product with its own level shows "Custom"; Use default clears it (an empty body) and the product follows the default again', (t) async {
      size(t, 420, 2400);
      final server = _stock(_row(low: 36, custom: true), defaultCases: 12);
      await t.pumpWidget(host(const GodownStockScreen(), adminUser, server)); await t.pumpAndSettle();
      expect(find.textContaining('· Custom'), findsOneWidget);
      await t.tap(find.text('Coca-Cola 1.25L')); await t.pumpAndSettle();
      expect(find.textContaining('replaces the default of 12 cases (144 pieces for this product) here only'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('use-default'))); await t.tap(find.byKey(const Key('use-default'))); await t.pumpAndSettle();
      final put = server.calls.where((c) => c.method == 'PUT').single;
      expect(put.path, '/inventory/products/p1/low-stock'); expect(put.data, <String, dynamic>{});
    });

    testWidgets('saving a level sends cases and loose pieces only (the server turns them into one piece count)', (t) async {
      size(t, 420, 2400);
      final server = _stock(_row());
      await t.pumpWidget(host(const GodownStockScreen(), adminUser, server)); await t.pumpAndSettle();
      await t.tap(find.text('Coca-Cola 1.25L')); await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'Low-stock threshold (Cases)'), '3'); await t.enterText(find.widgetWithText(TextField, 'Low-stock threshold (Loose pieces)'), '0'); await t.pump();
      await t.ensureVisible(find.text('Save alert level')); await t.tap(find.text('Save alert level')); await t.pumpAndSettle();
      expect(server.calls.where((c) => c.method == 'PUT').single.data, {'cases': 3, 'loose': 0});
    });

    testWidgets('a read-only role cannot change a product level', (t) async {
      size(t, 420, 2400);
      await t.pumpWidget(host(const GodownStockScreen(), _withPerms(salesUser, ['inventory:read']), _stock(_row(custom: true)))); await t.pumpAndSettle();
      await t.tap(find.text('Coca-Cola 1.25L')); await t.pumpAndSettle();
      expect(find.text('Save alert level'), findsNothing); expect(find.byKey(const Key('use-default')), findsNothing);
    });
  });

  group('Settings: global low-stock default', () {
    Map<String, dynamic> item(num v) => {'key': 'inventory.low_stock_cases', 'group': 'Inventory', 'label': 'Low-stock warning threshold (cases)', 'help': 'The DEFAULT warning level', 'kind': 'int', 'default': 10, 'min': 5, 'max': 20, 'applied': true, 'value': v, 'isDefault': false};
    const admin = AuthUser(id: 'a1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['settings:read', 'settings:write']);

    testWidgets('a selector offers exactly 5 to 20 cases and saves the chosen whole number', (t) async {
      size(t, 420, 3000);
      final saved = {'canEdit': true, 'groups': ['Inventory'], 'items': [item(15)]};
      final s = Server({'GET /settings': {'canEdit': true, 'groups': ['Inventory'], 'items': [item(10)]}, 'PUT /settings': saved});
      await t.pumpWidget(host(const SettingsScreen(), admin, s)); await t.pumpAndSettle();
      expect(find.text('Low-stock warning threshold (cases)'), findsOneWidget);
      expect(find.text('10 cases'), findsOneWidget);
      await t.tap(find.byKey(const Key('set-inventory.low_stock_cases'))); await t.pumpAndSettle();
      for (final n in [5, 12, 20]) { expect(find.text('$n cases'), findsWidgets); }
      expect(find.text('4 cases'), findsNothing); expect(find.text('21 cases'), findsNothing);
      await t.tap(find.text('15 cases').last); await t.pumpAndSettle();
      await t.tap(find.textContaining('Save changes')); await t.pumpAndSettle();
      final put = s.calls.firstWhere((c) => c.method == 'PUT' && c.path == '/settings');
      expect((put.data as Map)['values'], {'inventory.low_stock_cases': 15});
    });

    testWidgets('office staff see the value but cannot change it', (t) async {
      size(t, 420, 3000);
      await t.pumpWidget(host(const SettingsScreen(), _withPerms(officeUser, ['settings:read']), Server({'GET /settings': {'canEdit': false, 'groups': ['Inventory'], 'items': [item(8)]}}))); await t.pumpAndSettle();
      expect(find.text('8 cases'), findsOneWidget);
      expect(t.widget<DropdownButtonFormField<int>>(find.byKey(const Key('set-inventory.low_stock_cases'))).onChanged, isNull);
    });
  });
}
