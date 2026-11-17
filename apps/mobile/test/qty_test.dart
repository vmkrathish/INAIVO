import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/qty.dart';

void main() {
  group('quantity conversion (same rules as the server and the web app)', () {
    test('normalises loose pieces into complete cases', () {
      expect(normalizeQty('1', '456', 24), const Normalized(20, 0, 480));
      expect(normalizeQty('2', '6', 12), const Normalized(2, 6, 30));
      expect(normalizeQty('2', '5', 1), const Normalized(7, 0, 7));
      expect(normalizeQty('2', '6', 40), const Normalized(2, 6, 86));
    });
    test('pack sizes 1, 12, 24, 40', () {
      for (final per in [1, 12, 24, 40]) {
        final n = normalizeQty('0', '${per * 3 + 1}', per)!;
        expect(n.total, per * 3 + 1);
        expect(n.cases, per == 1 ? 4 : 3);
        expect(n.loose, per == 1 ? 0 : 1);
      }
    });
    test('rejects invalid entries', () {
      expect(totalFor('-1', '0', 12), isNull);
      expect(totalFor('1.5', '0', 12), isNull);
      expect(totalFor('abc', '', 12), isNull);
      expect(totalFor('2', '', null), isNull);
      expect(totalFor('999999999', '999999999', 40), isNull);
    });
    test('validates against available stock', () {
      expect(checkQty('7', '0', 24, 168), isNull);
      expect(checkQty('8', '0', 24, 168), isNotNull);
      expect(checkQty('7', '1', 24, 168), isNotNull);
      expect(checkQty('0', '0', 24, 168), isNotNull);
      expect(checkQty('8', '', 24, 168), contains('7 cases (168 pieces)'));
    });
    test('threshold and unit text', () {
      expect(thresholdPieces('2', '4', 12), 28);
      expect(describeQty(28, 12), '2 cases + 4 pieces (28 pieces)');
      expect(describeQty(1200, 12), '100 cases (1,200 pieces)');
      expect(describeQty(5, null), '5 pieces');
      expect(piecesText(1), '1 piece');
      expect(piecesText(123456), '1,23,456 pieces');
    });
  });
}
