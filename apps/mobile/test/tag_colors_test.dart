import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/design/tag_colors.dart';
import 'package:inaivo/widgets/tags.dart';

void main() {
  test('brand and category lookup ignores case, spaces and punctuation; unknown names are neutral', () {
    expect(brandTint('Coca-Cola'), same(brandTints['cocacola']));
    expect(brandTint('coca cola'), same(brandTint('COCACOLA')));
    expect(brandTint('Some New Brand'), same(neutralTint));
    expect(brandTint(null), same(neutralTint));
    expect(categoryTint('Packaged Drinking Water'), same(categoryTints['packageddrinkingwater']));
    expect(categoryTint('Soft Drinks').accent, isNot(brandTint('Soft Drinks').accent));
  });
  test('every tag text colour reaches 4.5:1 on its tint', () {
    for (final t in [...brandTints.values, ...categoryTints.values, neutralTint]) { expect(contrastRatio(t.fg, t.bg), greaterThanOrEqualTo(4.5)); }
  });
  test('contrast helper matches known values', () {
    expect(contrastRatio(Colors.black, Colors.white), closeTo(21, 0.05));
    expect(contrastRatio(Colors.white, Colors.white), closeTo(1, 0.001));
  });
  testWidgets('BrandTag and CategoryTag render their name with the shared colours and wrap a long name without overflow', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox(width: 160, child: Wrap(spacing: 6, children: [BrandTag('Coca-Cola'), CategoryTag('Juices and Fruit Drinks With A Very Long Name')])))));
    expect(find.text('Coca-Cola'), findsOneWidget);
    expect(t.takeException(), isNull);
    final txt = t.widget<Text>(find.text('Coca-Cola'));
    expect(txt.style!.color, brandTints['cocacola']!.fg);
  });
}
