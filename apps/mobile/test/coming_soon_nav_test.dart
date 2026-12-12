import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/common/coming_soon.dart';
import 'package:inaivo/features/common/common.dart' show Gate;
import 'package:inaivo/features/payments/payments_pause.dart';
import 'package:inaivo/features/shell/app_shell.dart';

// What the INAIVO server grants today (backend/app/security/permissions.py) versus what the Render server grants (none of the three modules).
const _base = <String, List<String>>{
  'ADMIN': ['agency:write', 'user:create:staff', 'inventory:read', 'product:write'],
  'OFFICE_STAFF': ['agency:read', 'inventory:read', 'product:write'],
  'SALESMAN': ['route:read', 'catalogue:read'],
  'CUSTOMER': ['catalogue:read', 'order:read', 'order:place'],
};
const _current = <String, List<String>>{
  'ADMIN': ['delivery:read', 'delivery:record', 'delivery:review', 'payment:read', 'settings:read', 'settings:write'],
  'OFFICE_STAFF': ['delivery:read', 'delivery:record', 'delivery:review', 'payment:read', 'settings:read'],
  'SALESMAN': ['delivery:read', 'delivery:record', 'payment:read', 'payment:collect'],
  'CUSTOMER': ['payment:read'],
};
AuthUser who(String role, {bool current = false}) =>
    AuthUser(id: role, fullName: role, role: role, phone: '9100000001', permissions: [..._base[role]!, if (current) ..._current[role]!]);

Widget app(AuthUser user, {String start = '/'}) {
  Widget real(String t) => Text('REAL $t SCREEN');
  final router = GoRouter(initialLocation: start, routes: [ShellRoute(builder: (c, s, child) => AppShell(location: s.uri.path, child: child), routes: [
    GoRoute(path: '/', builder: (_, __) => const Text('home')),
    GoRoute(path: '/deliveries', builder: (_, __) => ModuleGate(module: 'Deliveries', perm: 'delivery:read', roles: deliveryRoles, body: 'Deliveries is coming soon.', child: Gate(anyOf: const ['delivery:read'], child: real('deliveries')))),
    GoRoute(path: '/payments', builder: (_, __) => ModuleGate(module: 'Payments', perm: 'payment:read', roles: paymentRoles, paused: kPaymentsPaused, body: 'Payments is paused.', child: Gate(anyOf: const ['payment:read'], child: real('payments')))),
    GoRoute(path: '/settings', builder: (_, __) => ModuleGate(module: 'Settings', perm: 'settings:read', roles: settingsRoles, body: 'Settings is coming soon.', child: Gate(anyOf: const ['settings:read'], child: real('settings')))),
  ])]);
  return ProviderScope(overrides: [
    authUserProvider.overrideWithValue(user),
    agencyProvider.overrideWith((ref) async => {'displayName': 'SRS Agency'}),
    approvalsProvider.overrideWith((ref) async => {'total': 0}),
  ], child: MaterialApp.router(routerConfig: router, theme: ThemeData(useMaterial3: true)));
}

/// The sidebar row for [label] and whether it carries the SOON badge.
Finder row(String label) => find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first;
bool soon(String label) => find.descendant(of: row(label), matching: find.text('SOON')).evaluate().isNotEmpty;

Future<void> open(WidgetTester t, AuthUser u, {String start = '/'}) async {
  t.view.physicalSize = const Size(1280, 2600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  await t.pumpWidget(app(u, start: start)); await t.pumpAndSettle();
}

void main() {
  group('server that grants none of the three modules (Render today): the entries are present, marked SOON, per role', () {
    for (final (role, d, p, s) in [('ADMIN', true, true, true), ('OFFICE_STAFF', true, true, true), ('SALESMAN', true, true, false), ('CUSTOMER', false, true, false)]) {
      testWidgets(role, (t) async {
        await open(t, who(role));
        expect(find.text('Deliveries'), d ? findsOneWidget : findsNothing);
        expect(find.text('Payments'), p ? findsOneWidget : findsNothing);
        expect(find.text('Settings'), s ? findsOneWidget : findsNothing);
        if (d) expect(soon('Deliveries'), isTrue);
        if (p) expect(soon('Payments'), isTrue);
        if (s) expect(soon('Settings'), isTrue);
        expect(find.text('SOON'), findsNWidgets([d, p, s].where((x) => x).length));
      });
    }
  });

  group('server that grants the modules: Deliveries and Settings are real, Payments stays paused', () {
    for (final (role, d, s) in [('ADMIN', true, true), ('OFFICE_STAFF', true, true), ('SALESMAN', true, false), ('CUSTOMER', false, false)]) {
      testWidgets(role, (t) async {
        await open(t, who(role, current: true));
        if (d) { expect(find.text('Deliveries'), findsOneWidget); expect(soon('Deliveries'), isFalse); } else { expect(find.text('Deliveries'), findsNothing); }
        if (s) { expect(find.text('Settings'), findsOneWidget); expect(soon('Settings'), isFalse); } else { expect(find.text('Settings'), findsNothing); }
        expect(find.text('Payments'), findsOneWidget); expect(soon('Payments'), isTrue);       // paused on purpose, whatever the server grants
      });
    }
  });

  group('opening an entry', () {
    for (final (label, key) in [('Deliveries', 'deliveries'), ('Payments', 'payments'), ('Settings', 'settings')]) {
      testWidgets('$label (not granted): Coming Soon page with no action on it, nothing real is built', (t) async {
        await open(t, who('ADMIN'));
        await t.tap(find.text(label)); await t.pumpAndSettle();
        expect(find.byKey(const Key('coming-soon')), findsOneWidget);
        expect(find.text('Coming Soon'), findsOneWidget);
        expect(find.text('REAL $key SCREEN'), findsNothing);
        expect(find.byType(FilledButton), findsNothing); expect(find.byType(OutlinedButton), findsNothing); expect(find.byType(TextField), findsNothing); expect(find.byType(Switch), findsNothing);
      });
    }
    testWidgets('Deliveries and Settings (granted): the real screen opens', (t) async {
      await open(t, who('ADMIN', current: true));
      await t.tap(find.text('Deliveries')); await t.pumpAndSettle();
      expect(find.text('REAL deliveries SCREEN'), findsOneWidget); expect(find.byKey(const Key('coming-soon')), findsNothing);
      await t.tap(find.text('Settings')); await t.pumpAndSettle();
      expect(find.text('REAL settings SCREEN'), findsOneWidget);
    });
    testWidgets('Payments is paused even for an administrator who holds payment:read: Coming Soon, never the payments screen', (t) async {
      await open(t, who('ADMIN', current: true), start: '/payments');
      expect(find.byKey(const Key('coming-soon')), findsOneWidget);
      expect(find.text('REAL payments SCREEN'), findsNothing);
    });
    testWidgets('a role that never has the module is told it is not available (not Coming Soon)', (t) async {
      await open(t, who('CUSTOMER'), start: '/settings');
      expect(find.byKey(const Key('coming-soon')), findsNothing);
      expect(find.text('This page is not available for your role'), findsOneWidget);
      await open(t, who('SALESMAN'), start: '/settings');
      expect(find.text('This page is not available for your role'), findsOneWidget);
    });
  });

  test('the real router puts all three modules behind the same Coming Soon gate, and keeps Payments paused', () {
    final r = File('lib/routing/router.dart').readAsStringSync();
    for (final m in ["module: 'Deliveries', perm: 'delivery:read', roles: deliveryRoles", "module: 'Settings', perm: 'settings:read', roles: settingsRoles",
        "module: 'Payments', perm: 'payment:read', roles: paymentRoles, paused: kPaymentsPaused"]) {
      expect(r, contains(m));
    }
    expect(r, contains("GoRoute(path: '/payments/:id', redirect: (_, __) => kPaymentsPaused ? '/' : null"));   // a payment record itself still cannot be opened while paused
    expect(File('lib/features/payments/payments_pause.dart').readAsStringSync(), contains('const bool kPaymentsPaused = true;'));
  });
}
