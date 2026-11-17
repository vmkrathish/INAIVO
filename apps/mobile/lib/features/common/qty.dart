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

/// What the two quantity inputs must show after an edit: [cases] and [loose] are the text for the boxes, [total] the pieces, [capped] when the stock limit cut the quantity.
class Reconciled {
  final String cases, loose; final int total; final bool capped; final String? message;
  const Reconciled(this.cases, this.loose, this.total, this.capped, this.message);
}

/// "Only 50 cases (600 pieces) are available in the godown. Requested quantity exceeds available stock." [where] completes "available ...".
String limitMessage(int available, int? perCase, [String where = 'in the godown']) {
  final av = available < 0 ? 0 : available;
  if (av == 0) return 'Nothing is available $where. Requested quantity exceeds available stock.';
  return 'Only ${describeQty(av, perCase)} ${av == 1 ? 'is' : 'are'} available $where. Requested quantity exceeds available stock.';
}

String _digits(String? v) { final d = (v ?? '').replaceAll(RegExp(r'\D'), ''); return d.length > 9 ? d.substring(0, 9) : d; }
String _keepTyped(String typed, int v) => (int.tryParse(typed.isEmpty ? '0' : typed) == v && !(typed.length > 1 && typed.startsWith('0'))) ? typed : '$v';

/// The rule behind every Cases + Loose pieces input (mirror of apps/web/src/lib/qty.ts `reconcile`): total = cases x pieces per case + loose, extra loose pieces become whole
/// cases, the total never exceeds [available] (a partial case stays partial). Idempotent, so writing the result back into the boxes cannot loop. Integers only.
Reconciled reconcileQty(String? cases, String? loose, int? perCase, {int? available, String where = 'in the godown'}) {
  final cs = _digits(cases), ls = _digits(loose), per = (perCase != null && perCase >= 1) ? perCase : 0;
  var total = (per > 0 ? int.parse(cs.isEmpty ? '0' : cs) * per : 0) + int.parse(ls.isEmpty ? '0' : ls), capped = false;
  String? message;
  if (total > maxPieces) { total = maxPieces; capped = true; message = 'That quantity is too large.'; }
  if (available != null && total > (available < 0 ? 0 : available)) { total = available < 0 ? 0 : available; capped = true; message = limitMessage(available, perCase, where); }
  final n = splitPieces(total, per > 0 ? per : null);
  return Reconciled(per > 0 ? _keepTyped(cs, n.cases) : '', _keepTyped(ls, n.loose), total, capped, message);
}
