import { z } from "zod";
import { EMAIL_MESSAGE, GSTIN_MESSAGE, PHONE_MESSAGE, PIN_MESSAGE, PREFIX_MESSAGE } from "./common.ts";
/** Only the display name is required. Anything left empty stays empty (nothing is invented), but whatever is provided must be valid. */
export const AgencyProfileIn = z.object({
  legalName: z.string().max(200).default(""), displayName: z.string().trim().min(1, "Enter the agency name").max(200), ownerName: z.string().max(150).nullable().optional(),
  gstin: z.string().trim().refine(v => v === "" || /^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/.test(v.toUpperCase()), GSTIN_MESSAGE).nullable().optional(),  // empty = not provided
  addressLine1: z.string().max(500).default(""), addressLine2: z.string().max(500).nullable().optional(),
  locality: z.string().max(150).nullable().optional(), city: z.string().max(100).default(""), district: z.string().max(100).nullable().optional(), state: z.string().max(100).default(""),
  postalCode: z.string().trim().refine(v => v === "" || /^[0-9]{6}$/.test(v), PIN_MESSAGE).default(""), countryCode: z.string().length(2).default("IN"),
  phone: z.string().trim().refine(v => v === "" || /^[0-9]{10}$/.test(v), PHONE_MESSAGE).default(""),
  email: z.string().trim().refine(v => v === "" || /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(v), EMAIL_MESSAGE).default(""),
  invoicePrefix: z.string().trim().regex(/^[A-Za-z0-9][A-Za-z0-9/-]{0,9}$/, PREFIX_MESSAGE).default("INV"), invoiceFooter: z.string().max(2000).nullable().optional(),
  timezone: z.string().max(64).default("Asia/Kolkata"), currencyCode: z.string().length(3).default("INR"), taxEnabled: z.boolean().default(true),
});

/** What the server returns. Deliberately tolerant: a newly set-up agency may still have a blank address, phone and e-mail (nothing is invented),
 *  and reading a profile must never fail because of the stricter rules for saving one (AgencyProfileIn). */
export const AgencyProfile = z.object({
  legalName: z.string(), displayName: z.string(), gstin: z.string().nullable().optional(),
  addressLine1: z.string(), addressLine2: z.string().nullable().optional(), locality: z.string().nullable().optional(), city: z.string(), district: z.string().nullable().optional(), state: z.string(), postalCode: z.string(),
  countryCode: z.string(), phone: z.string(), email: z.string(), invoicePrefix: z.string(), invoiceFooter: z.string().nullable().optional(),
  timezone: z.string(), currencyCode: z.string(), taxEnabled: z.boolean(), ownerName: z.string().nullable().optional(), logoFileId: z.string().uuid().nullable(), updatedAt: z.string(),
});
