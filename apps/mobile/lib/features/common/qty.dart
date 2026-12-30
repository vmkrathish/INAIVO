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

/// "100 cases", "13 cases + 12 pieces", "5 pieces" when the product has no case size.
String describeQty(int total, int? perCase) {
  if (perCase == null || perCase < 1) return piecesText(total);
  final s = splitPieces(total, perCase);
  final parts = [if (s.cases > 0 || s.loose == 0) caseCountText(s.cases), if (s.loose > 0) piecesText(s.loose)].join(' + ');
  return parts;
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
/// Why an order quantity cannot be accepted for stock, or null. The quantity is never cut back: the person changes it.
String? stockError(String? cases, String? loose, int? perCase, int? available) {
  final t = totalFor(cases, loose, perCase);
  if (available == null || t == null || t <= (available < 0 ? 0 : available)) return null;
  final av = available < 0 ? 0 : available, per = (perCase != null && perCase >= 1) ? perCase : null;
  return 'Not enough stock. Requested ${describeQty(t, per)}; available ${describeQty(av, per)}.';
}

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


// ------------------------------------------------------------------------------------------------------------------------------------------------------------
// Combined case + piece notation (invoices / bills). Mirrors apps/web/src/lib/qty.ts and backend/app/domain/invoice_calc.py; all three are tested against
// packages/contracts/qty-vectors.json. The digits after the point are LOOSE PIECES, not a fraction of a case: "3" = 3 cases, "0.03" = 3 pieces,
// "5.02" = 5 cases + 2 pieces, "10.11" = 10 cases + 11 pieces. The text is split, never converted to a number; every sum is on integers (cases, pieces, paise).

class QtyParse {
  final int cases, loose, total; final String? message;
  const QtyParse.ok(this.cases, this.loose, this.total) : message = null;
  const QtyParse.error(String this.message) : cases = 0, loose = 0, total = 0;
  bool get ok => message == null;
  @override
  bool operator ==(Object other) => other is QtyParse && other.cases == cases && other.loose == loose && other.total == total && other.message == message;
  @override
  int get hashCode => Object.hash(cases, loose, total, message);
  @override
  String toString() => ok ? 'QtyParse($cases cases + $loose loose = $total)' : 'QtyParse.error($message)';
}

final RegExp _qtyShape = RegExp(r'^(\d{0,6})(?:\.(\d{0,3}))?$');

QtyParse parseQty(String? text, int? perCase) {
  final t = (text ?? '').trim();
  if (t.isEmpty) return const QtyParse.error('Enter a quantity');
  if (t.startsWith('-')) return const QtyParse.error('Quantity cannot be negative');
  final m = _qtyShape.firstMatch(t);
  if (m == null || ((m.group(1) ?? '').isEmpty && (m.group(2) ?? '').isEmpty)) return const QtyParse.error('Enter cases, or cases.pieces such as 5.02 (5 cases and 2 pieces)');
  final cases = int.tryParse(m.group(1) ?? '') ?? 0, loose = int.tryParse(m.group(2) ?? '') ?? 0, ppc = (perCase ?? 1) < 1 ? 1 : perCase!;
  if (loose > 0 && loose >= ppc) {
    return QtyParse.error(ppc > 1 ? 'Loose pieces ($loose) must be fewer than the pack size ($ppc). Enter ${cases + loose ~/ ppc}.${(loose % ppc).toString().padLeft(2, '0')} instead.'
        : 'This product is sold only in whole cases, so there are no loose pieces');
  }
  final total = cases * ppc + loose;
  if (total < 1) return const QtyParse.error('Enter a quantity greater than zero');
  return QtyParse.ok(cases, loose, total);
}

/// Total pieces -> "3", "5.02", "0.03", "10.11" (loose pieces always two digits).
String formatQty(int total, int? perCase) {
  final ppc = (perCase ?? 1) < 1 ? 1 : perCase!, cases = total ~/ ppc, loose = total % ppc;
  return loose == 0 ? '$cases' : '$cases.${loose.toString().padLeft(2, '0')}';
}

/// Rate of one piece in paise: case rate / pieces per case, half up (what the invoice prints and loose pieces are billed at).
int pieceRatePaise(int casePaise, int perCase) { final per = perCase < 1 ? 1 : perCase; return (casePaise * 2 + per) ~/ (per * 2); }

/// whole cases x case rate + loose pieces x piece rate, in paise.
int lineAmountPaise(int casePaise, int cases, int loose, int perCase) { final looseCost = loose * pieceRatePaise(casePaise, perCase); return cases * casePaise + (looseCost > casePaise ? casePaise : looseCost); }   // loose pieces never cost more than one whole case

String paiseText(int p) => '${p ~/ 100}.${(p % 100).toString().padLeft(2, '0')}';

/// "Bisleri 1L" + 12 -> "Bisleri 1L 12qty" (catalogue name = brand + variety + volume; pieces per case from the packaging).
String describeProduct(String name, int? perCase, {bool complementary = false}) {
  final base = name.trim(), full = perCase != null && perCase >= 1 && !RegExp(r'\d+\s*qty$', caseSensitive: false).hasMatch(base) ? '$base ${perCase}qty' : base;
  return complementary ? '$full (Complementary)' : full;
}

/// A total over mixed pack sizes, cases first: "5 cases + 2 loose (62 pcs)". The case and loose figures are the server's (or [mixedSplit]'s): each product by its own case size.
String mixedText(Object? cases, Object? loose, Object? total) {
  final c = cases is num ? cases.toInt() : 0, l = loose is num ? loose.toInt() : 0, t = total is num ? total.toInt() : int.tryParse('${total ?? ''}') ?? 0;
  if (c == 0) return piecesText(t);
  return '${caseCountText(c)}${l > 0 ? ' + ${piecesText(l)}' : ''}';
}

/// Cases and loose pieces over several products, each split by its own case size; one with no case size counts as loose.
Normalized mixedSplit(Iterable<(int, int?)> rows) {
  var cases = 0, loose = 0, total = 0;
  for (final (pieces, per) in rows) { final q = splitPieces(pieces < 0 ? 0 : pieces, per); cases += q.cases; loose += q.loose; total += q.total; }
  return Normalized(cases, loose, total);
}
