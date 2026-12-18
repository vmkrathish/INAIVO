import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/common/common.dart';
import 'package:inaivo/features/shell/app_shell.dart';

import 'role_parity_test.dart' show Server, adminUser, customerUser, host, officeUser, salesUser, size;

/// /create-bill is guarded by order:place | order:create (router.dart) and the nav entry uses the same rule. A role without either is refused.
const _rule = ['order:place', 'order:create'];

AuthUser _without(AuthUser u, String perm) => AuthUser(id: u.id, fullName: u.fullName, role: u.role, phone: u.phone, permissions: [for (final p in u.permissions) if (p != perm) p]);

void main() {
  for (final u in [adminUser, officeUser, salesUser, customerUser]) {
    testWidgets('${u.role} can open the Create Bill route', (t) async {
      size(t, 390);
      await t.pumpWidget(host(const Gate(anyOf: _rule, child: Text('CREATE-BILL')), u, Server({})));
      await t.pumpAndSettle();
      expect(find.text('CREATE-BILL'), findsOneWidget);
    });
  }

  testWidgets('a staff session from an API that predates order:create is refused (the production symptom)', (t) async {
    size(t, 390);
    await t.pumpWidget(host(const Gate(anyOf: _rule, child: Text('CREATE-BILL')), _without(officeUser, 'order:create'), Server({})));
    await t.pumpAndSettle();
    expect(find.text('CREATE-BILL'), findsNothing);
  });

  test('the nav entry follows the same rule and is hidden without the permission', () {
    List<String> items(AuthUser u) => [for (final i in navGroups.firstWhere((g) => g.title == 'Business Operations').items) if (i.visibleTo(u)) i.label];
    for (final u in [adminUser, officeUser, salesUser]) {
      expect(items(u), contains('Create Bill'), reason: u.role);
      expect(items(_without(u, 'order:create')), isNot(contains('Create Bill')), reason: '${u.role} without order:create');
    }
  });
}
