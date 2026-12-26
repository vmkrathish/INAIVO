import 'package:flutter/foundation.dart' show Key;
import 'package:flutter/material.dart' show TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/settings/settings_screen.dart';

import 'role_parity_test.dart' show Server, host, adminUser, size;

/// Quiet hours move in 30 minute steps and go round midnight. MOCKED API.
void main() {
  testWidgets('up and down buttons change the quiet hour', (t) async {
    size(t, 390, 1400);
    final server = Server({'/settings': {'canEdit': true, 'groups': ['Reminders'], 'items': [
      {'key': 'reminders.quiet_start', 'group': 'Reminders', 'label': 'Quiet hours start', 'help': 'h', 'kind': 'time', 'default': '21:00', 'value': '23:30', 'applied': true}]}});
    await t.pumpWidget(host(const SettingsScreen(), adminUser, server)); await t.pumpAndSettle();
    String shown() => t.widget<TextField>(find.byKey(const Key('set-reminders.quiet_start'))).controller!.text;
    await t.tap(find.byKey(const Key('up-reminders.quiet_start'))); await t.pumpAndSettle();
    expect(shown(), '00:00');
    await t.tap(find.byKey(const Key('down-reminders.quiet_start'))); await t.tap(find.byKey(const Key('down-reminders.quiet_start'))); await t.pumpAndSettle();
    expect(shown(), '23:00');
    expect(t.takeException(), isNull);
  });
}
