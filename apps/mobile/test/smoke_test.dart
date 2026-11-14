import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/design/tokens.g.dart';

void main() {
  test('design tokens are generated', () {
    expect(InaivoColors.forest.toARGB32(), 0xFF0B6812);
    expect(InaivoSpacing.space4, 16.0);
    expect(InaivoRadius.radiusMd, 4.0);
  });
}
