import { z } from "zod";
/** Money crosses the API as a decimal string ("300.00"); never a float. */
export const MoneySchema = z.string().regex(/^-?\d+(\.\d+)?$/, "Money as a decimal string");
export const GstinSchema = z.string().regex(/^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/, "GSTIN must be 15 characters in the standard format");
export const ErrorSchema = z.object({ code: z.string(), message: z.string(), requestId: z.string().nullable().optional() });
