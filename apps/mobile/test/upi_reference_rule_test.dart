import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/features/payments/payment_screens.dart' show validUpiRef;

/// The UPI transaction-reference rule must give the same answer here, in React, in FastAPI and in PostgreSQL (payment_reference_ok):
/// trimmed, 6-40 characters, first a letter or digit, then letters, digits and . _ @ / -
void main() {
  final accept = ['UTR123456', '  abc123  ', 'a' * 40, 'ab.c_d@e/f-g', 'UPI-123', '\tUTR123456\n', ' UTR123456 ', 'abcdef', 'ABC/12345', 'ab@ok12'];
  final refuse = ['abc12', 'a' * 41, '_abc123', '.abc123', 'abc 123', 'abc#123', '', '   ', 'abcde', 'é12345', '-abcdef'];
  for (final v in accept) { test('accepts ${v.length > 12 ? '${v.substring(0, 12)}…' : v.replaceAll('\n', r'\n').replaceAll('\t', r'\t')}', () => expect(validUpiRef(v), isTrue)); }
  for (final v in refuse) { test('refuses "${v.length > 12 ? '${v.substring(0, 12)}…' : v}"', () => expect(validUpiRef(v), isFalse)); }
}
