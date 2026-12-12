import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/orders/returns_closing_screens.dart';

import 'role_parity_test.dart' show Server, host, officeUser, salesUser, size;

/// Daily closing tabs: a salesman has only "All" and "Sent back" (as the web); the reviewing roles keep their own set. MOCKED API.
Server _server() => Server({'/closings': {'items': [], 'total': 0}, '/closings/preview': {'items': <dynamic>[], 'today': '2026-12-01'}});

void main() {
  testWidgets('a salesman sees only All and Sent back', (t) async {
    size(t, 390, 1400);
    await t.pumpWidget(host(const ClosingScreen(), salesUser, _server())); await t.pumpAndSettle();
    expect(find.text('All'), findsOneWidget); expect(find.text('Sent back'), findsOneWidget);
    for (final gone in ['Submitted', 'Reviewed', 'To review']) { expect(find.text(gone), findsNothing, reason: gone); }
  });
  testWidgets('office staff keep To review / Reviewed / Sent back / All', (t) async {
    size(t, 390, 1400);
    await t.pumpWidget(host(const ClosingScreen(), officeUser, _server())); await t.pumpAndSettle();
    for (final label in ['To review', 'Reviewed', 'Sent back', 'All']) { expect(find.text(label), findsOneWidget, reason: label); }
    expect(find.text('Submitted'), findsNothing);
  });
}
