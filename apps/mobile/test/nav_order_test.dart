import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/shell/app_shell.dart';

import 'role_parity_test.dart' show adminUser, officeUser, salesUser;

/// The sidebar order the business asked for, mirrored from the web: People, Business Operations (Create Bill directly above Orders), Inventory below it,
/// then Administration. Bill Requests is gone for every role and Agency Profile is Admin-only.
List<String> _titles(user) => [for (final g in navGroups) if (g.items.any((i) => i.visibleTo(user))) g.title];
List<String> _items(user, String group) => [for (final i in navGroups.firstWhere((g) => g.title == group).items) if (i.visibleTo(user)) i.label];

void main() {
  test('Inventory sits below Business Operations and Administration is last', () {
    for (final u in [adminUser, officeUser, salesUser]) {
      final t = _titles(u);
      expect(t.indexOf('Business Operations'), lessThan(t.indexOf('Inventory')), reason: u.role);
      if (t.contains('Administration')) { expect(t.last, 'Administration', reason: u.role); }
    }
  });

  test('Create Bill is immediately above Orders for every role that can bill', () {
    for (final u in [adminUser, officeUser, salesUser]) {
      final b = _items(u, 'Business Operations');
      expect(b.where((x) => x == 'Create Bill').length, 1, reason: '${u.role} sees exactly one Create Bill');
      expect(b.indexOf('Create Bill') + 1, b.indexOf('Orders'), reason: u.role);
    }
  });

  test('Bill Requests is gone from every role, and Agency Profile is Admin-only', () {
    for (final u in [adminUser, officeUser, salesUser]) {
      for (final g in navGroups) { expect(g.items.any((i) => i.label.contains('Bill Request') && i.visibleTo(u)), isFalse, reason: u.role); }
    }
    expect(_items(adminUser, 'Administration'), contains('Agency Profile'));
    expect(_items(officeUser, 'Administration'), isNot(contains('Agency Profile')));
    expect(navGroups.expand((g) => g.items).where((i) => i.label == 'Agency Profile' && i.visibleTo(salesUser)), isEmpty);
  });

  test('the business operations order is the requested one', () {
    final b = [for (final i in navGroups.firstWhere((g) => g.title == 'Business Operations').items) i.label].toSet().toList();   // the declared order (the two Create Bill entries are one per role), whatever a fixture's permissions
    expect(b.where((x) => ['Create Bill', 'Orders', 'Invoices', 'Routes', 'Deliveries', 'Payments', 'Returns', 'Daily Closing'].contains(x)).toList(),
      ['Create Bill', 'Orders', 'Invoices', 'Routes', 'Deliveries', 'Payments', 'Returns', 'Daily Closing']);
  });
}
