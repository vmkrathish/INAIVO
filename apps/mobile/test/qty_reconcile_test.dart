import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/common/qty.dart';

(String, String) go(String c, String l, int per, {int? available}) { final r = reconcileQty(c, l, per, available: available); return (r.cases, r.loose); }
int total(String c, String l, int per) => (int.tryParse(c) ?? 0) * per + (int.tryParse(l) ?? 0);

void main() {
  group('reconcileQty normalises into whole cases + loose', () {
    for (final (per, c, l, ec, el) in [(12, '', '13', 1, 1), (12, '', '24', 2, 0), (12, '', '25', 2, 1), (24, '', '456', 19, 0), (40, '', '86', 2, 6), (1, '', '5', 5, 0), (12, '2', '13', 3, 1), (24, '1', '456', 20, 0)]) {
      test('$per per case: $c cases + $l loose -> $ec + $el', () {
        final r = reconcileQty(c, l, per);
        expect((int.parse(r.cases.isEmpty ? '0' : r.cases), int.parse(r.loose.isEmpty ? '0' : r.loose)), (ec, el));
        expect(r.message, isNull);
      });
    }
    test('idempotent: re-applying the result changes nothing (no update loop)', () {
      final a = reconcileQty('', '13', 12), b = reconcileQty(a.cases, a.loose, 12);
      expect((b.cases, b.loose), (a.cases, a.loose));
    });
    test('total pieces are preserved', () {
      for (final per in [1, 12, 24, 40]) { for (final (c, l) in [('0', '97'), ('3', '55'), ('7', '0')]) { final r = reconcileQty(c, l, per); expect(total(r.cases, r.loose, per), total(c, l, per)); } }
    });
    test('negative and non-digit input is sanitised', () {
      final r = reconcileQty('-3', 'ab5', 12);
      expect(int.parse(r.cases.isEmpty ? '0' : r.cases) * 12 + int.parse(r.loose.isEmpty ? '0' : r.loose), 41);   // the minus sign is dropped, never a negative quantity
    });
  });
  group('stock cap', () {
    test('53 cases of 12 against 600 pieces is capped to 50 + 0 with the warning', () {
      final r = reconcileQty('53', '', 12, available: 600);
      expect((int.parse(r.cases), int.parse(r.loose.isEmpty ? '0' : r.loose)), (50, 0));
      expect(r.message, 'Only 50 cases (600 pieces) are available in the godown. Requested quantity exceeds available stock.');
    });
    test('excess loose pieces are capped', () {
      final r = reconcileQty('', '700', 12, available: 600);
      expect((int.parse(r.cases), int.parse(r.loose.isEmpty ? '0' : r.loose)), (50, 0));
      expect(r.message, isNotNull);
    });
    test('partial case keeps exact pieces, never rounded up', () {
      final r = reconcileQty('3', '', 12, available: 28);
      expect((int.parse(r.cases), int.parse(r.loose)), (2, 4));
      expect(r.message, contains('2 cases + 4 pieces (28 pieces)'));
    });
    test('within stock is accepted without warning, reducing clears the warning', () {
      expect(reconcileQty('50', '', 12, available: 600).message, isNull);
      expect(reconcileQty('49', '', 12, available: 600).message, isNull);
    });
    test('zero stock', () { expect(reconcileQty('1', '', 12, available: 0).message, startsWith('Nothing is available')); });
  });
}
