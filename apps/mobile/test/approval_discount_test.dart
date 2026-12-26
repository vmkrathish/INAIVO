import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/discount_input.dart';
import 'package:inaivo/features/orders/orders_screens.dart';

import 'phase_d_orders_test.dart' show adminD, flowOn, order, preview;
import 'role_parity_test.dart' show Server, host, size;

// The discount part of the approval dialog: presets, validation and the summary. The stub returns one fixed server preview, so money figures are asserted on the server's values only.
Future<Server> open(WidgetTester t, {double width = 390}) async {
  size(t, width, 2400);
  final server = Server({...flowOn, '/orders/o1': order(status: 'SUBMITTED'), '/orders/o1/approval-preview': preview()});
  await t.pumpWidget(host(const OrderDetailScreen(id: 'o1'), adminD, server));
  await t.pumpAndSettle();
  await t.tap(find.text('Approve order'));
  await t.pumpAndSettle();
  return server;
}

Finder get approveButton => find.widgetWithText(FilledButton, 'Approve order').last;
bool enabled(WidgetTester t) => t.widget<FilledButton>(approveButton).onPressed != null;
Finder get field => find.byKey(const Key('approve-discount-value'));
String typedText(WidgetTester t) => t.widget<TextField>(field).controller!.text;
ChoiceChip chip(WidgetTester t, int v) => t.widget<ChoiceChip>(find.byKey(Key('discount-preset-$v')));
Future<void> settle(WidgetTester t) async { await t.pump(const Duration(milliseconds: 400)); await t.pumpAndSettle(); }

void main() {
  test('entry rules: more than zero up to the limit, everything else explained', () {
    for (final ok in ['5', '12.50', '100', '.5', ' 10 ']) { expect(discountError('PERCENT', ok), isNull, reason: ok); }
    for (final bad in ['', '0', '-5', '101', '100.01', 'abc', '1e2', '1,000', '5.555', '5%', 'Infinity']) { expect(discountError('PERCENT', bad), isNotNull, reason: bad); }
    expect(discountError('FIXED', '240', gross: 240), isNull);
    expect(discountError('FIXED', '240.01', gross: 240), contains('more than the gross bill'));
    for (final bad in ['0', '-1', 'x']) { expect(discountError('FIXED', bad, gross: 240), isNotNull, reason: bad); }
    expect(fixedPresetsFor(240), [50, 100, 200]);
    expect(fixedPresetsFor(1000), [50, 100, 200, 500, 1000]);
    expect(fixedPresetsFor(49.99), isEmpty);
  });

  testWidgets('percentage buttons fill the field and highlight; invalid entries stay as typed and block approval', (t) async {
    final server = await open(t);
    await t.tap(find.text('Percent (%)'));
    await settle(t);
    expect(enabled(t), isFalse);
    for (final n in percentPresets) {
      await t.tap(find.byKey(Key('discount-preset-$n')));
      await settle(t);
      expect(typedText(t), '$n');
      expect(chip(t, n).selected, isTrue);
      expect(enabled(t), isTrue);
    }
    await t.enterText(field, '7.5');
    await settle(t);
    expect(percentPresets.where((n) => chip(t, n).selected), isEmpty);
    for (final blocked in ['101', '15000', '-5', 'abc']) {   // never accepted into the field
      await t.enterText(field, blocked);
      await settle(t);
      expect(typedText(t), '7.5', reason: blocked);
    }
    await t.enterText(field, '0');
    await settle(t);
    expect(t.widget<TextField>(field).decoration!.errorText, isNotNull);
    expect(enabled(t), isFalse);
    await t.enterText(field, '100');
    await settle(t);
    await t.tap(approveButton);
    await t.pumpAndSettle();
    expect(server.posts('/orders/o1/confirm').single.data, {'discount': {'mode': 'PERCENT', 'value': '100'}});
  });

  testWidgets('fixed amounts fit the bill; changing type clears the value; labels carry no "optional"', (t) async {
    await open(t);
    expect(find.textContaining(RegExp('optional', caseSensitive: false)), findsNothing);
    expect(field, findsNothing);
    expect(enabled(t), isTrue);
    await t.tap(find.text('Fixed amount (₹)'));
    await settle(t);
    expect(find.byKey(const Key('discount-preset-500')), findsNothing);
    for (final n in [50, 100, 200]) {
      await t.tap(find.byKey(Key('discount-preset-$n')));
      await settle(t);
      expect(typedText(t), '$n');
      expect(enabled(t), isTrue);
    }
    await t.enterText(field, '240');
    await settle(t);
    expect(enabled(t), isTrue);
    await t.enterText(field, '240.01');
    await settle(t);
    expect(typedText(t), '240', reason: 'above the gross bill is not accepted');
    expect(enabled(t), isTrue);
    await t.tap(find.text('Percent (%)'));
    await settle(t);
    expect(typedText(t), '');
    expect(find.text('Gross bill amount'), findsOneWidget);
  });
}
