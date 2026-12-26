/** Approval discount entry rules. The server calculates and enforces the discount; this only explains early why a value cannot be used. Mirrored in the Flutter app (discount_input.dart). */
export type DiscountKind = "PERCENT" | "FIXED";
export const PERCENT_PRESETS = [5, 10, 15, 20, 25];
export const FIXED_PRESETS = [50, 100, 200, 500, 1000];

/** Fixed presets that fit inside the gross bill. */
export const fixedPresets = (gross: number) => FIXED_PRESETS.filter(v => v <= gross);

/** Why this entry cannot be approved, or null when it can. `gross` is only needed for a fixed amount; `money` formats it. */
export function discountError(kind: DiscountKind, raw: string, gross?: number, money: (v: number) => string = v => `₹${v.toFixed(2)}`): string | null {
  const text = raw.trim(), pct = kind === "PERCENT";
  if (!text) return pct ? "Enter a discount percentage" : "Enter a discount amount";
  if (text.startsWith("-")) return "The discount cannot be negative";
  if (!/^(\d+(\.\d*)?|\.\d+)$/.test(text)) return "Enter numbers only";
  if ((text.split(".")[1] ?? "").length > 2) return "Use at most 2 decimal places";
  const v = Number(text);
  if (v <= 0) return pct ? "Enter more than 0%" : "Enter more than ₹0";
  if (pct && v > 100) return "The discount cannot be more than 100%";
  if (!pct && gross !== undefined && v > gross) return `The discount cannot be more than the gross bill amount (${money(gross)})`;
  return null;
}
