import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/design/tag_colors.dart';
import 'package:inaivo/features/catalogue/catalogue_api.dart' show StoredImage;
import 'package:inaivo/features/inventory/stock_card.dart';
import 'package:inaivo/features/inventory/stock_screens.dart' show GodownStockScreen;
import 'package:inaivo/widgets/tags.dart';

import 'role_parity_test.dart' show adminUser, host, size;
import 'stock_card_test.dart' show row, serve;

/// Godown Stock card colours: the brand and the category use the shared tag colours and the card carries the brand's accent stripe (as the web card does).
Future<void> pump(WidgetTester t, Map<String, dynamic> r, double w) async {
  size(t, w, 1400);
  await t.pumpWidget(host(SingleChildScrollView(child: StockProductCard(r: r)), adminUser, serve([r])));
  await t.pumpAndSettle();
}

void main() {
  godownLightboxTests();
  for (final w in [360.0, 390.0, 768.0]) {
    testWidgets('${w.toInt()}px: brand and category tags and the brand stripe, no overflow', (t) async {
      await pump(t, row('1', 'Coca-Cola 600ml Pet Bottle With A Long Name', brand: 'Coca-Cola', category: 'Soft Drinks'), w);
      expect(t.takeException(), isNull);
      expect(find.byType(BrandTag), findsOneWidget); expect(find.byType(CategoryTag), findsOneWidget);
      expect(t.widget<Text>(find.text('Coca-Cola')).style!.color, brandTint('Coca-Cola').fg);
      expect(t.widget<Text>(find.text('Soft Drinks')).style!.color, categoryTint('Soft Drinks').fg);
      final stripe = t.widget<Container>(find.byKey(const ValueKey('stock-card-stripe')));
      expect(((stripe.foregroundDecoration! as BoxDecoration).border! as Border).left.color, brandTint('Coca-Cola').accent);
    });
  }
  testWidgets('an unknown brand gets the neutral stripe, and a product with no brand or category shows no tags', (t) async {
    await pump(t, row('2', 'Mystery', brand: null, category: null), 390);
    expect(find.byType(BrandTag), findsNothing); expect(find.byType(CategoryTag), findsNothing);
    final stripe = t.widget<Container>(find.byKey(const ValueKey('stock-card-stripe')));
    expect(((stripe.foregroundDecoration! as BoxDecoration).border! as Border).left.color, neutralTint.accent);
  });
}

/// Godown Stock parity with the web card: the picture opens the full-size preview (web Thumb is viewable), the rest of the card still opens the product.
void godownLightboxTests() {
  testWidgets('the thumbnail on a stock card is viewable, like the web Thumb', (t) async {
    size(t, 390, 1600);
    await t.pumpWidget(host(const GodownStockScreen(), adminUser, serve([row('p1', 'Coca-Cola 600ml')]))); await t.pumpAndSettle();
    final img = t.widget<StoredImage>(find.descendant(of: find.byType(StockProductCard), matching: find.byType(StoredImage)).first);
    expect(img.viewable, isTrue);
  });
}
