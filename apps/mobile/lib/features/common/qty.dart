/// The one place quantities are converted on the phone. Mirrors apps/web/src/lib/qty.ts and backend/app/core/quantity.py (the server is authoritative):
/// total pieces = cases x pieces per case + loose pieces. Integer arithmetic only.
library;

const int maxPieces = 100000000;

class Normalized {
  final int cases, loose, total;
  const Normalized(this.cases, this.loose, this.total);
  @override
  bool operator ==(Object other) => other is Normalized && other.cases == cases && other.loose == loose && other.total == total;
  @override
  int get hashCode => Object.hash(cases, loose, total);
  @override
  String toString() => 'Normalized($cases, $loose, $total)';
}

/// "" is 0; anything but whole non-negative digits is null (invalid).
int? wholeOf(String? v) {
  final s = (v ?? '').trim();
  if (s.isEmpty) return 0;
  return RegExp(r'^\d{1,9}$').hasMatch(s) ? int.parse(s) : null;
}

Normalized splitPieces(int total, int? perCase) {
  if (perCase == null || perCase < 1) return Normalized(0, total, total);
  return Normalized(total ~/ perCase, total % perCase, total);
}

/// Total pieces, or null for an invalid entry (negative/decimal text, cases without a case size, overflow).
int? totalFor(String? cases, String? loose, int? perCase) {
  final c = wholeOf(cases), l = wholeOf(loose);
  if (c == null || l == null) return null;
  if (c > 0 && (perCase == null || perCase < 1)) return null;
  final t = c * ((perCase ?? 0) > 0 ? perCase! : 0) + l;
  return t > maxPieces ? null : t;
}

Normalized? normalizeQty(String? cases, String? loose, int? perCase) {
  final t = totalFor(cases, loose, perCase);
  return t == null ? null : splitPieces(t, perCase);
}

String _group(int n) {
  // Indian grouping: 12,34,567
  final s = n.abs().toString();
  if (s.length <= 3) return n < 0 ? '-$s' : s;
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final parts = <String>[];
  while (rest.length > 2) { parts.insert(0, rest.substring(rest.length - 2)); rest = rest.substring(0, rest.length - 2); }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '${n < 0 ? '-' : ''}${parts.join(',')},$last3';
}

String caseCountText(int n) => '${_group(n)} ${n == 1 ? 'case' : 'cases'}';
String piecesText(int n) => '${_group(n)} ${n == 1 ? 'piece' : 'pieces'}';

/// "100 cases (1,200 pieces)", "2 cases + 4 pieces (28 pieces)", "5 pieces" when the product has no case size.
String describeQty(int total, int? perCase) {
  if (perCase == null || perCase < 1) return piecesText(total);
  final s = splitPieces(total, perCase);
  final parts = [if (s.cases > 0 || s.loose == 0) caseCountText(s.cases), if (s.loose > 0) piecesText(s.loose)].join(' + ');
  return '$parts (${piecesText(total)})';
}

/// null when fine; otherwise the message to show (states both numbers in pieces).
String? checkQty(String? cases, String? loose, int? perCase, int? available, {bool requireQty = true}) {
  final c = wholeOf(cases), l = wholeOf(loose);
  if (c == null || l == null) return 'Enter whole numbers only (no negatives or decimals).';
  if (c > 0 && (perCase == null || perCase < 1)) return 'This product has no case size on record — enter loose pieces only.';
  final t = totalFor(cases, loose, perCase);
  if (t == null) return 'That quantity is too large.';
  if (requireQty && t <= 0) return 'Enter a quantity greater than zero.';
  if (available != null && t > available) return 'Only ${describeQty(available < 0 ? 0 : available, perCase)} available; you asked for ${describeQty(t, perCase)}.';
  return null;
}

/// Low-stock threshold entered as cases + loose pieces (2 cases + 4 at 12/case = 28).
int? thresholdPieces(String? cases, String? loose, int? perCase) => totalFor(cases, loose, perCase);
