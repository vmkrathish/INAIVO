/**
 * The one place quantities are converted. Mirrors backend/app/core/quantity.py (which is authoritative):
 * Total pieces = cases x pieces per case + loose pieces. All integer arithmetic.
 * Used for immediate feedback only; the server re-checks every request.
 */
export const MAX_PIECES = 100_000_000;

export interface Normalized { cases: number; loose: number; total: number }

/** Parses a typed quantity: "" is 0; anything but whole non-negative digits is NaN. */
export function whole(v: string | number | null | undefined): number {
  if (typeof v === "number") return Number.isInteger(v) && v >= 0 ? v : NaN;
  const s = (v ?? "").trim();
  if (s === "") return 0;
  return /^\d{1,9}$/.test(s) ? Number(s) : NaN;
}

/** Splits a piece total into complete cases + remaining loose pieces. A product without a case size is all loose. */
export function split(total: number, perCase: number | null | undefined): Normalized {
  if (!perCase || perCase < 1) return { cases: 0, loose: total, total };
  return { cases: Math.floor(total / perCase), loose: total % perCase, total };
}

/** Total pieces for cases + loose, or null when the entry is invalid (negative, non-integer, cases without a case size, overflow). */
export function totalFor(cases: string | number, loose: string | number, perCase: number | null | undefined): number | null {
  const c = whole(cases), l = whole(loose);
  if (Number.isNaN(c) || Number.isNaN(l)) return null;
  if (c > 0 && (!perCase || perCase < 1)) return null;
  const t = c * (perCase && perCase > 0 ? perCase : 0) + l;
  return t > MAX_PIECES ? null : t;
}

/** Cases + loose entered together, normalised: 1 case + 456 loose at 24/case -> 20 cases + 0 loose (480 pieces). */
export function normalize(cases: string | number, loose: string | number, perCase: number | null | undefined): Normalized | null {
  const t = totalFor(cases, loose, perCase);
  return t === null ? null : split(t, perCase);
}

/** "20 cases", "1 piece" — units always spelled out. */
export const casesText = (n: number) => `${n.toLocaleString("en-IN")} ${n === 1 ? "case" : "cases"}`;
export const piecesText = (n: number) => `${n.toLocaleString("en-IN")} ${n === 1 ? "piece" : "pieces"}`;

/** "100 cases (1,200 pieces)"; "5 pieces" for a product with no case size; "2 cases + 4 pieces (28 pieces)". */
export function describe(total: number, perCase: number | null | undefined): string {
  const s = split(total, perCase);
  if (!perCase || perCase < 1) return piecesText(total);
  const parts = [s.cases > 0 || s.loose === 0 ? casesText(s.cases) : "", s.loose > 0 ? piecesText(s.loose) : ""].filter(Boolean).join(" + ");
  return `${parts} (${piecesText(total)})`;
}

export type Check = { ok: true; total: number } | { ok: false; message: string };

/** Validates a requested quantity against what is available. Messages state both numbers in pieces. */
/** Why an order quantity cannot be accepted for stock, or null. The quantity is never cut back: the person changes it. Mirrors stockError in qty.dart. */
export function stockError(cases: string | number, loose: string | number, perCase: number | null | undefined, available: number | null | undefined): string | null {
  const t = totalFor(cases, loose, perCase);
  if (available == null || t === null || t <= Math.max(0, available)) return null;
  const per = perCase && perCase >= 1 ? perCase : null;
  return `Not enough stock. Requested ${per ? `${whole(cases)} cases + ${whole(loose)} loose = ` : ""}${piecesText(t)}; available ${describe(Math.max(0, available), per)}.`;
}

export function check(cases: string | number, loose: string | number, perCase: number | null | undefined, available: number | null | undefined, requireQty = true): Check {
  const c = whole(cases), l = whole(loose);
  if (Number.isNaN(c) || Number.isNaN(l)) return { ok: false, message: "Enter whole numbers only (no negatives or decimals)." };
  if (c > 0 && (!perCase || perCase < 1)) return { ok: false, message: "This product has no case size on record — enter loose pieces only." };
  const t = totalFor(cases, loose, perCase);
  if (t === null) return { ok: false, message: "That quantity is too large." };
  if (requireQty && t <= 0) return { ok: false, message: "Enter a quantity greater than zero." };
  if (available != null && t > available) return { ok: false, message: `Only ${describe(Math.max(0, available), perCase)} available; you asked for ${describe(t, perCase)}.` };
  return { ok: true, total: t };
}

/** Low-stock threshold entered as cases + loose pieces -> effective piece threshold (2 cases + 4 at 12/case = 28). */
export const thresholdPieces = (cases: string | number, loose: string | number, perCase: number | null | undefined) => totalFor(cases, loose, perCase);

export interface Reconciled { cases: string; loose: string; total: number; capped: boolean; message: string | null }

/** "Only 50 cases (600 pieces) are available in the godown. Requested quantity exceeds available stock." `where` completes "available ...". */
export function limitMessage(available: number, perCase: number | null | undefined, where = "in the godown"): string {
  const av = Math.max(0, available);
  if (av === 0) return `Nothing is available ${where}. Requested quantity exceeds available stock.`;
  return `Only ${describe(av, perCase)} ${av === 1 ? "is" : "are"} available ${where}. Requested quantity exceeds available stock.`;
}

const digitsOf = (v: string | number | null | undefined) => String(v ?? "").replace(/\D/g, "").slice(0, 9);
const keepTyped = (typed: string, v: number) => (Number(typed || 0) === v && !(typed.length > 1 && typed.startsWith("0")) ? typed : String(v));

/**
 * The rule behind every Cases + Loose pieces input: total = cases x pieces per case + loose; extra loose pieces become whole cases; the total never exceeds what is
 * available (a partial case stays partial: 30 pieces at 12/case caps at 2 cases + 6, never rounded up). Returns the text the two inputs must now show.
 * Idempotent (reconcile of a reconciled value changes nothing), so feeding the result back into the inputs cannot loop. The total is preserved unless it was capped.
 */
export function reconcile(cases: string | number, loose: string | number, perCase: number | null | undefined, available?: number | null, where = "in the godown"): Reconciled {
  const cs = digitsOf(cases), ls = digitsOf(loose), per = perCase && perCase >= 1 ? perCase : 0;
  let total = (per ? Number(cs || 0) * per : 0) + Number(ls || 0), capped = false, message: string | null = null;
  if (total > MAX_PIECES) { total = MAX_PIECES; capped = true; message = "That quantity is too large."; }
  if (available != null && total > Math.max(0, available)) { total = Math.max(0, available); capped = true; message = limitMessage(available, perCase, where); }
  const n = split(total, per || null);
  return { cases: per ? keepTyped(cs, n.cases) : "", loose: keepTyped(ls, n.loose), total, capped, message };
}


/* ------------------------------------------------------------------------------------------------------------------------------------------------------------
 * Combined case + piece notation (invoices / bills). Mirrors backend/app/domain/invoice_calc.py (parse_qty, format_qty, piece_rate, line_amount).
 * The digits after the point are LOOSE PIECES, not a fraction of a case: "3" = 3 cases, "0.03" = 3 pieces, "5.02" = 5 cases + 2 pieces, "10.11" = 10 cases + 11 pieces.
 * The encoded text is never converted to a number: it is split as text, and all arithmetic is on integers (cases, loose pieces, paise).
 * ---------------------------------------------------------------------------------------------------------------------------------------------------------- */
export type QtyParse = { ok: true; cases: number; loose: number; total: number } | { ok: false; message: string };

export function parseQty(text: string, perCase: number | null | undefined): QtyParse {
  const t = (text ?? "").trim();
  if (t === "") return { ok: false, message: "Enter a quantity" };
  if (t.startsWith("-")) return { ok: false, message: "Quantity cannot be negative" };
  const m = /^(\d{0,6})(?:\.(\d{0,3}))?$/.exec(t);
  if (!m || (m[1] === "" && !m[2])) return { ok: false, message: "Enter cases, or cases.pieces such as 5.02 (5 cases and 2 pieces)" };
  const cases = Number(m[1] || 0), loose = Number(m[2] || 0), ppc = Math.max(perCase ?? 1, 1);
  if (loose > 0 && loose >= ppc) {
    return { ok: false, message: ppc > 1 ? `Loose pieces (${loose}) must be fewer than the pack size (${ppc}). Enter ${cases + Math.floor(loose / ppc)}.${String(loose % ppc).padStart(2, "0")} instead.`
      : "This product is sold only in whole cases, so there are no loose pieces" };
  }
  const total = cases * ppc + loose;
  if (total < 1) return { ok: false, message: "Enter a quantity greater than zero" };
  return { ok: true, cases, loose, total };
}

/** Total pieces -> "3", "5.02", "0.03", "10.11" (loose pieces always two digits). */
export function formatQty(total: number, perCase: number | null | undefined): string {
  const ppc = Math.max(perCase ?? 1, 1), cases = Math.floor(total / ppc), loose = total % ppc;
  return loose === 0 ? String(cases) : `${cases}.${String(loose).padStart(2, "0")}`;
}

/** Rate of one piece in paise: case rate / pieces per case, half up (what the invoice prints and bills loose pieces at). */
export function pieceRatePaise(casePaise: bigint, perCase: number): bigint {
  const per = BigInt(Math.max(1, perCase));
  return (casePaise * 2n + per) / (per * 2n);
}

/** whole cases x case rate + loose pieces x piece rate, in paise. */
export function lineAmountPaise(casePaise: bigint, cases: number, loose: number, perCase: number): bigint {
  const looseCost = BigInt(loose) * pieceRatePaise(casePaise, perCase);
  return BigInt(cases) * casePaise + (looseCost > casePaise ? casePaise : looseCost);   // loose pieces never cost more than one whole case
}

/** "Bisleri 1L" + 12 -> "Bisleri 1L 12qty" (catalogue name = brand + variety + volume; pieces per case from the packaging). */
export function describeProduct(name: string, perCase: number | null | undefined, complementary = false): string {
  const base = (name ?? "").trim();
  const full = perCase && perCase >= 1 && !/\d+\s*qty$/i.test(base) ? `${base} ${perCase}qty` : base;
  return complementary ? `${full} (Complementary)` : full;
}

/** A total over mixed pack sizes, cases first: "5 cases + 2 loose (62 pcs)". The case and loose figures are the server's (or mixedSplit's): each product by its own case size. */
export function mixedText(cases: number | null | undefined, loose: number | null | undefined, total: number): string {
  if (cases == null || cases === 0) return `${total.toLocaleString("en-IN")} ${total === 1 ? "piece" : "pieces"}`;
  return `${cases.toLocaleString("en-IN")} ${cases === 1 ? "case" : "cases"}${loose ? ` + ${loose.toLocaleString("en-IN")} loose` : ""} (${total.toLocaleString("en-IN")} pcs)`;
}

/** Cases and loose pieces over several products: each is split by its own case size; one with no case size counts as loose. */
export function mixedSplit(rows: readonly (readonly [number, number | null | undefined])[]): Normalized {
  let cases = 0, loose = 0, total = 0;
  for (const [pieces, per] of rows) { const s = split(Math.max(pieces, 0), per); cases += s.cases; loose += s.loose; total += s.total; }
  return { cases, loose, total };
}
