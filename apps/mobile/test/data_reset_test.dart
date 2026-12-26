import 'package:flutter/foundation.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/settings/data_reset_card.dart';

import 'role_parity_test.dart' show Server, host, adminUser, size;

/// Reset records: the button stays locked until reason, password and the tick are all given. MOCKED API.
void main() {
  testWidgets('admin must give a reason, password and tick before the reset is sent', (t) async {
    size(t, 360, 740);
    final server = Server({'/settings/data-reset': {'ready': true, 'counts': {'orders': 5, 'invoices': 11}, 'history': <dynamic>[]}});
    await t.pumpWidget(host(const DataResetCard(), adminUser, server)); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('data-reset-open'))); await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    Future<void> tapConfirm() async { await t.tap(find.byKey(const Key('data-reset-confirm')), warnIfMissed: false); await t.pumpAndSettle(); }
    await tapConfirm();
    expect(server.posts('/settings/data-reset'), isEmpty);
    await t.enterText(find.byKey(const Key('data-reset-reason')), 'Testing is over, starting fresh');
    await t.enterText(find.byKey(const Key('data-reset-password')), 'my-password');
    await t.pumpAndSettle();
    await tapConfirm();
    expect(server.posts('/settings/data-reset'), isEmpty, reason: 'not ticked yet');
    await t.ensureVisible(find.byKey(const Key('data-reset-understand')));
    await t.tap(find.byKey(const Key('data-reset-understand'))); await t.pumpAndSettle();
    await tapConfirm();
    expect(server.posts('/settings/data-reset').single.data, {'password': 'my-password', 'reason': 'Testing is over, starting fresh', 'godownStock': 'KEEP'});
    expect(t.takeException(), isNull);
  });
}
