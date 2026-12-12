import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/settings/settings_screen.dart';

import 'role_parity_test.dart' show Server, host, size;

const admin = AuthUser(id: 'a1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['settings:read', 'settings:write']);
const office = AuthUser(id: 'o1', fullName: 'Office', role: 'OFFICE_STAFF', phone: '2', permissions: ['settings:read']);

Map<String, dynamic> it(String key, String group, String label, String kind, dynamic value, {bool applied = true, num? min, num? max}) =>
    {'key': key, 'group': group, 'label': label, 'help': 'help for $label', 'kind': kind, 'default': value, 'min': min, 'max': max, 'applied': applied, 'value': value, 'isDefault': true};
Map<String, dynamic> data({bool edit = true, int attempts = 3}) => {
  'canEdit': edit, 'groups': ['Deliveries', 'Reminders', 'Payments (paused)'],
  'items': [
    it('delivery.max_attempts', 'Deliveries', 'Delivery attempts allowed', 'int', attempts, min: 1, max: 10),
    it('delivery.stock_posting', 'Deliveries', 'Post stock for manual invoices on delivery', 'bool', false),
    it('reminders.working_days', 'Reminders', 'Working days', 'days', [1, 2, 3, 4, 5, 6]),
    it('reminders.quiet_start', 'Reminders', 'Quiet hours start', 'time', '21:00')..['proposed'] = true,
    it('agency.timezone', 'Deliveries', 'Agency timezone', 'readonly', 'Asia/Kolkata'),
    it('payments.settlement_shortage_threshold', 'Payments (paused)', 'Settlement shortage allowed (₹)', 'num', 0, applied: false, min: 0, max: 100000),
  ],
};

void main() {
  testWidgets('office staff see the settings read-only, with no save button', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const SettingsScreen(), office, Server({'GET /settings': data(edit: false)}))); await t.pumpAndSettle();
    expect(find.text('Delivery attempts allowed'), findsOneWidget);
    expect(find.textContaining('only the administrator can change them'), findsOneWidget);
    expect(find.textContaining('Save changes'), findsNothing);
    expect(t.widget<TextField>(find.byKey(const Key('set-delivery.max_attempts'))).enabled, isFalse);
    expect(t.widget<SwitchListTile>(find.byKey(const Key('set-delivery.stock_posting'))).onChanged, isNull);
  });

  testWidgets('the timezone is shown as text, not an editable field', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const SettingsScreen(), admin, Server({'GET /settings': data()}))); await t.pumpAndSettle();
    expect(find.text('Asia/Kolkata'), findsOneWidget);
    expect(find.byType(TextField).evaluate().where((e) => (e.widget as TextField).controller?.text == 'Asia/Kolkata'), isEmpty);
  });

  testWidgets('payment settings are marked not applied while Payments is paused', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const SettingsScreen(), admin, Server({'GET /settings': data()}))); await t.pumpAndSettle();
    expect(find.text('Not applied yet'), findsOneWidget);
    expect(find.textContaining('Payments is paused'), findsOneWidget);
  });

  testWidgets('the admin saves only the values they changed, with a reason', (t) async {
    size(t, 420, 3600); final s = Server({'GET /settings': data(), 'PUT /settings': data(attempts: 4)});
    await t.pumpWidget(host(const SettingsScreen(), admin, s)); await t.pumpAndSettle();
    expect(find.text('Save changes'), findsOneWidget);
    await t.enterText(find.byKey(const Key('set-delivery.max_attempts')), '4'); await t.pump();
    await t.tap(find.byKey(const Key('reminders.working_days-Fri'))); await t.pump();
    await t.enterText(find.byKey(const Key('reason')), 'busy season'); await t.pump();
    expect(find.text('Save changes (2)'), findsOneWidget);
    await t.tap(find.text('Save changes (2)')); await t.pumpAndSettle();
    final put = s.calls.firstWhere((c) => c.method == 'PUT' && c.path == '/settings');
    expect(put.data, {'values': {'delivery.max_attempts': 4, 'reminders.working_days': [1, 2, 3, 4, 6]}, 'reason': 'busy season'});
    expect(find.text('Save changes'), findsOneWidget);   // draft cleared after saving
  });

  testWidgets('changing a value back means nothing is left to save', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const SettingsScreen(), admin, Server({'GET /settings': data()}))); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('set-delivery.max_attempts')), '5'); await t.pump();
    expect(find.text('Save changes (1)'), findsOneWidget);
    await t.enterText(find.byKey(const Key('set-delivery.max_attempts')), '3'); await t.pump();
    expect(find.text('Save changes'), findsOneWidget);
  });
  testWidgets('proposed values are marked, and unsaved changes can be seen and discarded', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const SettingsScreen(), admin, Server({'GET /settings': data()}))); await t.pumpAndSettle();
    expect(find.text('Proposed - not confirmed'), findsOneWidget);
    expect(find.byKey(const Key('unsaved')), findsNothing);
    await t.enterText(find.byKey(const Key('set-delivery.max_attempts')), '5'); await t.pump();
    expect(find.byKey(const Key('unsaved')), findsOneWidget); expect(find.textContaining('1 unsaved change'), findsOneWidget);
    await t.tap(find.text('Discard changes')); await t.pumpAndSettle();
    expect(find.byKey(const Key('unsaved')), findsNothing);
    expect(t.widget<TextField>(find.byKey(const Key('set-delivery.max_attempts'))).controller?.text, '3');
  });

  testWidgets('an emptied number box is sent as null (not ignored), and restoring the value clears it', (t) async {
    size(t, 420, 3000); final s = Server({'GET /settings': data(), 'PUT /settings': data()});
    await t.pumpWidget(host(const SettingsScreen(), admin, s)); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('set-delivery.max_attempts')), ''); await t.pump();
    expect(find.text('Save changes (1)'), findsOneWidget);
    await t.tap(find.text('Save changes (1)')); await t.pumpAndSettle();
    final put = s.calls.firstWhere((c) => c.method == 'PUT' && c.path == '/settings');
    expect((put.data as Map)['values'], {'delivery.max_attempts': null});
  });
  testWidgets('empty then back to the saved value leaves nothing to save', (t) async {
    size(t, 420, 3000);
    await t.pumpWidget(host(const SettingsScreen(), admin, Server({'GET /settings': data()}))); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('set-delivery.max_attempts')), ''); await t.pump();
    await t.enterText(find.byKey(const Key('set-delivery.max_attempts')), '3'); await t.pump();
    expect(find.text('Save changes'), findsOneWidget);
  });
}
