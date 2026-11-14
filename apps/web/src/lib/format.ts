/** Money crosses the API as a decimal string. All arithmetic here is on integer paise (BigInt): never a floating point number. */
export function money(v: string | null | undefined): string {
  if (v == null || v === "") return "—";
  const neg = v.startsWith("-");
  const [i, f = ""] = (neg ? v.slice(1) : v).split(".");
  const last3 = i.slice(-3), rest = i.slice(0, -3);
  const grouped = (rest ? rest.replace(/\B(?=(\d{2})+(?!\d))/g, ",") + "," : "") + last3;
  return `${neg ? "-" : ""}₹${grouped}.${(f + "00").slice(0, 2)}`;
}
/** "40.5" -> 4050n; null when the text is not a plain amount with at most two decimals. */
export function toPaise(text: string | undefined): bigint | null {
  const m = /^(\d+)(?:\.(\d{1,2}))?$/.exec((text ?? "").trim());
  return m ? BigInt(m[1]) * 100n + BigInt((m[2] ?? "").padEnd(2, "0") || "0") : null;
}
export function fromPaise(p: bigint): string {
  const s = p.toString().padStart(3, "0");
  return `${s.slice(0, -2)}.${s.slice(-2)}`;
}
/** Case MRP = piece MRP x pieces per case, exactly (what the server computes with NUMERIC / Decimal). */
export function caseMrpText(pieceMrp: string | undefined, piecesPerCase: number | string | undefined): string | null {
  const p = toPaise(pieceMrp), n = Number(piecesPerCase);
  return p === null || !Number.isInteger(n) || n < 1 ? null : fromPaise(p * BigInt(n));
}
const DATE = new Intl.DateTimeFormat("en-IN", { day: "2-digit", month: "short", year: "numeric" });
const TIME = new Intl.DateTimeFormat("en-IN", { day: "2-digit", month: "short", hour: "2-digit", minute: "2-digit" });
export const formatDate = (iso: string | null | undefined) => (iso ? DATE.format(new Date(iso)) : "—");
export const formatDateTime = (iso: string | null | undefined) => (iso ? TIME.format(new Date(iso)) : "—");
export const initials = (name: string | undefined) => (name ?? "?").split(/\s+/).filter(Boolean).slice(0, 2).map(w => w[0]!.toUpperCase()).join("");
export const ROLE_LABEL: Record<string, string> = { ADMIN: "Administrator", OFFICE_STAFF: "Office staff", SALESMAN: "Salesman", CUSTOMER: "Customer" };
/** A temporary password for a new account: 16 characters from an unambiguous alphabet, generated in the browser and never stored. */
export function generatePassword(): string {
  const chars = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789";
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  return Array.from(bytes, b => chars[b % chars.length]).join("") ;
}
