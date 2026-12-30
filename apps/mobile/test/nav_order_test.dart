import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/shell/app_shell.dart';

import 'role_parity_test.dart' show adminUser, officeUser, salesUser;

/// The sidebar, mirrored from the web: grouped by job, Create Bill directly above Orders, Agency Profile for the administrator only.
List<String> _titles(user) => [for (final g in navGroups) if (g.items.any((i) => i.visibleTo(user))) g.title];
List<String> _items(user, String group) => [for (final i in navGroups.firstWhere((g) => g.title == group).items) if (i.visibleTo(user)) i.label];

void main() {
  test('the groups come in the agreed order and Help & Account is last', () {
    const order = ['Home', 'Orders & Bills', 'Money', 'Delivery', 'Stock', 'Products', 'People', 'Action Needed', 'Help & Account'];
    expect([for (final g in navGroups) g.title], order);
    for (final u in [adminUser, officeUser, salesUser]) { expect(_titles(u).last, 'Help & Account', reason: u.role); }
  });

  test('every entry has its own icon and every group its own colour', () {
    final items = [for (final g in navGroups) ...g.items];
    expect({for (final i in items) i.icon}.length, items.length);
    expect({for (final g in navGroups) g.color}.length, navGroups.length);
  });

  test('Create Bill is immediately above Orders for every role that can bill', () {
    for (final u in [adminUser, officeUser, salesUser]) {
      final b = _items(u, 'Orders & Bills');
      expect(b.where((x) => x == 'Create Bill').length, 1, reason: '${u.role} sees exactly one Create Bill');
      expect(b.indexOf('Create Bill') + 1, b.indexOf('Orders'), reason: u.role);
    }
  });

  test('Bill Requests is gone from every role, and Agency Profile is Admin-only', () {
    for (final u in [adminUser, officeUser, salesUser]) {
      for (final g in navGroups) { expect(g.items.any((i) => i.label.contains('Bill Request') && i.visibleTo(u)), isFalse, reason: u.role); }
    }
    expect(_items(adminUser, 'Help & Account'), contains('Agency Profile'));
    expect(_items(officeUser, 'Help & Account'), isNot(contains('Agency Profile')));
    expect(navGroups.expand((g) => g.items).where((i) => i.label == 'Agency Profile' && i.visibleTo(salesUser)), isEmpty);
  });
}
