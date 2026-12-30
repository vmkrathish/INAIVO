import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/payments/day_sheet.dart';
import 'package:inaivo/features/payments/payment_screens.dart';
import 'package:inaivo/features/routes/routes_screen.dart';

import 'role_parity_test.dart';

void main() {
  int gets(Server s, String path) => s.calls.where((c) => c.method == 'GET' && c.path.endsWith(path)).length;
  Future<void> pull(WidgetTester t, {PointerDeviceKind kind = PointerDeviceKind.touch}) async {
    await t.fling(find.byType(RefreshIndicator).first, const Offset(0, 500), 1200, deviceKind: kind);
    await t.pumpAndSettle();
  }

  for (final (name, page, path, answer) in <(String, Widget, String, Object)>[
    ('money report', const DailyMoneyReport(), '/payments/daily', {'totals': {'total': '0.00', 'cash': '0.00', 'upi': '0.00', 'waiting': '0.00'}, 'collectors': []}),
    ('day sheet', const DaySheet(), '/payments/day-sheet', {'totals': {}, 'shops': [], 'notSent': []}),
    ('routes', const RoutesScreen(), '/routes', []),
  ]) {
    testWidgets('pulling down reads the $name again', (t) async {
      size(t, 390, 900);
      final s = Server({path: answer, '/customers': {'items': [], 'total': 0}});
      await t.pumpWidget(host(page, adminUser, s));
      await t.pumpAndSettle();
      final before = gets(s, path);
      expect(before, greaterThan(0));
      await pull(t);
      expect(gets(s, path), before + 1);
      expect(find.byIcon(Icons.refresh), findsNothing);
    });
  }

  test('no screen has a refresh icon or a Refresh button, and a mouse drag can pull too (web)', () {
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final code = f.readAsStringSync();
      expect(RegExp(r"Icons\.(refresh|autorenew|cached|replay)|Text\('Refresh'\)|tooltip: 'Refresh'").hasMatch(code), isFalse, reason: f.path);
    }
    expect(File('lib/app.dart').readAsStringSync(), contains('dragDevices: PointerDeviceKind.values.toSet()'));
  });
}
