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
