import { z } from "zod";
/** Money crosses the API as a decimal string ("300.00"); never a float. */
export const MoneySchema = z.string().regex(/^-?\d+(\.\d+)?$/, "Money as a decimal string");
export const GstinSchema = z.string().regex(/^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/, "GSTIN must be 15 characters in the standard format");
export const ErrorSchema = z.object({ code: z.string(), message: z.string(), requestId: z.string().nullable().optional() });

/* ---- input rules shared by every form (the server applies the same rules again; these exist so people see the problem next to the field) ---- */
export const PHONE_MESSAGE = "Enter a 10-digit mobile number (digits only)";
export const PIN_MESSAGE = "Enter a 6-digit PIN code";
export const GSTIN_MESSAGE = "Enter a valid 15-character GSTIN";
export const EMAIL_MESSAGE = "Enter a valid email address, for example name@example.com";
export const PREFIX_MESSAGE = "Use 1 to 10 letters, digits, hyphens or slashes (for example INV or SRS/24)";
const GSTIN_RE = /^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;
/** Each helper returns an error message, or null when the value is fine. Surrounding spaces are ignored; spaces alone count as empty. */
export const phoneError = (v: string): string | null => (/^[0-9]{10}$/.test(v.trim()) ? null : PHONE_MESSAGE);
export const optionalPhoneError = (v: string): string | null => (v.trim() === "" ? null : phoneError(v));
export const pinError = (v: string): string | null => (/^[0-9]{6}$/.test(v.trim()) ? null : PIN_MESSAGE);
export const optionalPinError = (v: string): string | null => (v.trim() === "" ? null : pinError(v));
export const optionalGstinError = (v: string): string | null => (v.trim() === "" || GSTIN_RE.test(v.trim().toUpperCase()) ? null : GSTIN_MESSAGE);
export const optionalEmailError = (v: string): string | null => (v.trim() === "" || EMAIL_RE.test(v.trim()) ? null : EMAIL_MESSAGE);
export const requiredError = (v: string, message: string): string | null => (v.trim() === "" ? message : null);
export const invoicePrefixError = (v: string): string | null => (/^[A-Za-z0-9][A-Za-z0-9/-]{0,9}$/.test(v.trim()) ? null : PREFIX_MESSAGE);
/** What an invoice number will look like for this prefix: PREFIX-DD-MM-YYYY-NNN, numbered per day. Only an example: the real numbers are issued by the server and are never changed by editing the prefix. */
export function invoiceNumberExample(prefix: string, serial = 1, on: Date = new Date()): string {
  const p = prefix.trim().toUpperCase(), two = (n: number) => String(n).padStart(2, "0");
  return `${p === "" ? "…" : p}-${two(on.getDate())}-${two(on.getMonth() + 1)}-${on.getFullYear()}-${String(serial).padStart(3, "0")}`;
}
