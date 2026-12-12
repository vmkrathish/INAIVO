import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/auth_repository.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart';
import 'package:inaivo/features/catalogue/pricing_screen.dart';

const _admin = AuthUser(id: '1', fullName: 'Admin', role: 'ADMIN', phone: '1', permissions: ['product:write']);
Map<String, dynamic> _p(int n, {String? price = '120.00', String? pending}) => {'id': 'p$n', 'name': 'Bisleri 10L $n', 'productCode': 'BIS-$n', 'status': 'APPROVED', 'piecesPerCase': 12, 'pieceMrp': '10.00', 'caseMrp': '130.00', 'retailerCasePrice': price, 'pendingPrice': pending, 'priceEffectiveFrom': '2026-11-01'};

Widget _app(List<Map<String, dynamic>> rows) => ProviderScope(overrides: [authUserProvider.overrideWithValue(_admin), productsProvider.overrideWith((ref, k) async => rows)], child: const MaterialApp(home: Scaffold(body: PricingScreen())));

void main() {
  for (final w in [1024.0, 1280.0, 1920.0]) {
    testWidgets('pricing at ${w.toInt()} px: columns under a header (the web table), no overflow', (t) async {
      t.view.physicalSize = Size(w, 1400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_app([_p(1), _p(2, price: null), _p(3, pending: '125.00')])); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      // the bare test page has no sidebar, so from 1024 px the list is wider than the table threshold: one header row, columns aligned
      expect(find.text('Price status'), findsOneWidget);
      for (final h in ['Product', 'Pieces / case', 'Piece MRP', 'Case MRP', 'Retailer price / case']) { expect(find.text(h), findsWidgets, reason: h); }
      expect(find.text('Propose price'), findsNWidgets(3));
    });
  }
  for (final w in [320.0, 390.0, 768.0]) {
    testWidgets('pricing at ${w.toInt()} px: cards, no header, no overflow', (t) async {
      t.view.physicalSize = Size(w, 1800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(_app([_p(1), _p(2, price: null), _p(3, pending: '125.00')])); await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Price status'), findsNothing);
      expect(find.text('Propose price'), findsNWidgets(3));
    });
  }
}
