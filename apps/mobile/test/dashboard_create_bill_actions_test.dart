import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/dashboard/dash_kit.dart';
import 'package:inaivo/features/dashboard/dashboard_screen.dart';
import 'package:inaivo/features/dashboard/role_dashboards.dart';

import 'role_parity_test.dart' show Server, host, size;

/// The welcome panel's quick actions, exactly and in order: Admin = Create Bill, Create user; Office = Record stock inward, Create Bill.
void main() {
  const admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['dashboard:read', 'order:read', 'order:create', 'invoice:manage', 'user:create:staff']);
  const office = AuthUser(id: '2', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['order:read', 'order:create', 'invoice:manage', 'inventory:read', 'inventory:write']);
  Server server() => Server({'/notifications': {'unread': 0, 'items': <dynamic>[]}});

  List<(String, String)> actions(WidgetTester t) => [for (final a in t.widget<DashHero>(find.byType(DashHero)).actions) (a.label, a.to)];

  for (final w in [390.0, 820.0, 1440.0]) {
    testWidgets('admin at ${w.toInt()}', (t) async {
      size(t, w, 3000);
      await t.pumpWidget(host(const DashboardScreen(), admin, server())); await t.pumpAndSettle();
      expect(actions(t), [('Create Bill', '/create-bill'), ('Create user', '/users/new')]);
      expect(find.text('View orders'), findsNothing);
    });
    testWidgets('office at ${w.toInt()}', (t) async {
      size(t, w, 3000);
      await t.pumpWidget(host(const OfficeDashboard(), office, server())); await t.pumpAndSettle();
      expect(actions(t), [('Record stock inward', '/inventory/inwards'), ('Create Bill', '/create-bill')]);
    });
  }
}
