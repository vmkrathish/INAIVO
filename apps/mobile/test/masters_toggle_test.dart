import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/catalogue/masters_screen.dart';

import 'role_parity_test.dart' show Server, adminUser, customerUser, host, officeUser, salesUser, size;

/// Activate / Deactivate on Categories, Brands and Manufacturers: confirmation, the PUT sent, the messages, the inactive look, and who gets the control.
/// MOCKED API (fictional records); the server-side rule for new products is covered by backend/tests/test_master_active_rules.py against a local database.
// the shared role fixtures predate master:write / master:deactivate; the backend gives master:write to ADMIN and OFFICE_STAFF and master:deactivate to ADMIN only (permissions.py)
AuthUser _withMaster(AuthUser u, {bool deactivate = false}) => AuthUser(id: u.id, fullName: u.fullName, role: u.role, phone: u.phone, permissions: [...u.permissions, 'master:write', if (deactivate) 'master:deactivate']);
final _admin = _withMaster(adminUser, deactivate: true), _office = _withMaster(officeUser);

Map<String, dynamic> _m(String id, String name, {bool active = true, String? catId, String? cat, String? makerId, String? maker}) =>
    {'id': id, 'name': name, 'active': active, 'productCount': 3, 'description': null, 'categoryId': catId, 'category': cat, 'manufacturerId': makerId, 'manufacturer': maker};

Server _server() => Server({
  '/masters/categories': [_m('c1', 'Soft Drinks'), _m('c2', 'Energy Drinks', active: false)],
  '/masters/manufacturers': [_m('m1', 'Kali'), _m('m2', 'Old Maker', active: false)],
  '/masters/brands': [
    _m('b1', 'Sprite', catId: 'c1', cat: 'Soft Drinks', makerId: 'm1', maker: 'Kali'),
    _m('b2', 'Blocked Brand', catId: 'c2', cat: 'Energy Drinks', makerId: 'm1', maker: 'Kali'),
    _m('b3', 'Retired', active: false, catId: 'c1', cat: 'Soft Drinks', makerId: 'm1', maker: 'Kali')],
});

void main() {
  for (final (kind, one, activeName, _) in [('categories', 'category', 'Soft Drinks', 'Energy Drinks'), ('brands', 'brand', 'Sprite', 'Retired'), ('manufacturers', 'manufacturer', 'Kali', 'Old Maker')]) {
    testWidgets('$kind: Deactivate explains first, sends active=false only after confirming, then says so', (t) async {
      size(t, 390, 2400); final s = _server();
      await t.pumpWidget(host(MastersScreen(kind: kind), _admin, s)); await t.pumpAndSettle();
      await t.tap(find.widgetWithText(OutlinedButton, 'Deactivate').first); await t.pumpAndSettle();
      expect(find.text('Deactivate this $one?'), findsOneWidget);
      expect(find.textContaining('no longer be available for new assignments'), findsOneWidget);
      expect(find.textContaining('Existing products and historical records will remain unchanged'), findsOneWidget);
      expect(s.calls.where((c) => c.method == 'PUT'), isEmpty);                       // nothing is sent before the confirmation
      await t.tap(find.text('Cancel')); await t.pumpAndSettle();
      expect(s.calls.where((c) => c.method == 'PUT'), isEmpty);
      await t.tap(find.widgetWithText(OutlinedButton, 'Deactivate').first); await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Deactivate')); await t.pumpAndSettle();
      final put = s.calls.singleWhere((c) => c.method == 'PUT');
      expect(put.path, startsWith('/masters/$kind/')); expect((put.data as Map)['active'], false); expect((put.data as Map)['name'], activeName);
      expect(find.textContaining('$activeName deactivated'), findsOneWidget);
    });
    testWidgets('$kind: an inactive record looks inactive and Activate needs no confirmation', (t) async {
      size(t, 390, 2400); final s = _server();
      await t.pumpWidget(host(MastersScreen(kind: kind), _admin, s)); await t.pumpAndSettle();
      expect(find.text('Inactive'), findsWidgets);
      expect(find.text('Not available for new assignments. Existing products keep it.'), findsOneWidget);
      await t.tap(find.widgetWithText(OutlinedButton, 'Activate').first); await t.pumpAndSettle();
      final put = s.calls.singleWhere((c) => c.method == 'PUT');
      expect((put.data as Map)['active'], true);
      expect(find.textContaining('activated. It can be used for new assignments again'), findsOneWidget);
    });
  }
  testWidgets('an active brand whose category is inactive is flagged and explained', (t) async {
    size(t, 390, 2400);
    await t.pumpWidget(host(const MastersScreen(kind: 'brands'), _admin, _server())); await t.pumpAndSettle();
    expect(find.text('Category inactive'), findsOneWidget);                             // only "Blocked Brand"
    expect(find.textContaining('New products cannot use this brand until its category is active again'), findsOneWidget);
  });
  testWidgets('office staff manage the lists but get NO Activate / Deactivate (administrator only); a salesman and a customer get no controls', (t) async {
    size(t, 390, 2400);
    await t.pumpWidget(host(const MastersScreen(kind: 'categories'), _office, _server())); await t.pumpAndSettle();
    expect(find.widgetWithText(OutlinedButton, 'Edit'), findsWidgets);                  // they can still edit
    expect(find.widgetWithText(OutlinedButton, 'Deactivate'), findsNothing); expect(find.widgetWithText(OutlinedButton, 'Activate'), findsNothing);
    await t.tap(find.widgetWithText(OutlinedButton, 'Edit').first); await t.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsNothing);                                   // no Active switch in the edit dialog either
    await t.tap(find.text('Cancel')); await t.pumpAndSettle();
    await t.pumpWidget(host(const MastersScreen(kind: 'categories'), _admin, _server())); await t.pumpAndSettle();
    expect(find.widgetWithText(OutlinedButton, 'Deactivate'), findsOneWidget);
    await t.tap(find.widgetWithText(OutlinedButton, 'Edit').first); await t.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsOneWidget);                                 // the administrator has it
    for (final u in [salesUser, customerUser]) {
      await t.pumpWidget(host(const MastersScreen(kind: 'categories'), u, _server())); await t.pumpAndSettle();
      expect(find.textContaining('Deactivate'), findsNothing); expect(find.text('Edit'), findsNothing);
      expect(find.text('Soft Drinks'), findsNothing);                                   // the lists are not offered to them at all
    }
  });
}
