import { z } from "zod";
import { GstinSchema } from "./common.ts";
const opt = (rule: z.ZodString) => rule.or(z.literal(""));
/** Only the display name is required. Anything left empty stays empty (nothing is invented), but whatever is provided must be valid. */
export const AgencyProfileIn = z.object({
  legalName: z.string().max(200).default(""), displayName: z.string().trim().min(1, "Enter the agency name").max(200), ownerName: z.string().max(150).nullable().optional(),
  gstin: GstinSchema.or(z.literal("")).nullable().optional(),  // empty = not provided
  addressLine1: z.string().max(500).default(""), addressLine2: z.string().max(500).nullable().optional(), city: z.string().max(100).default(""), state: z.string().max(100).default(""),
  postalCode: opt(z.string().regex(/^[0-9A-Za-z -]{3,15}$/, "Enter a valid PIN code")).default(""), countryCode: z.string().length(2).default("IN"),
  phone: opt(z.string().regex(/^[0-9+ -]{8,20}$/, "Enter a phone number with 8 to 20 digits")).default(""), email: opt(z.string().email("Enter a valid email address")).default(""),
  invoicePrefix: z.string().min(1, "Enter a prefix").max(20).regex(/^[A-Za-z0-9/-]+$/, "Letters, digits, / and - only").default("INV"), invoiceFooter: z.string().max(2000).nullable().optional(),
  timezone: z.string().max(64).default("Asia/Kolkata"), currencyCode: z.string().length(3).default("INR"), taxEnabled: z.boolean().default(true),
});

/** What the server returns. Deliberately tolerant: a newly set-up agency may still have a blank address, phone and e-mail (nothing is invented),
 *  and reading a profile must never fail because of the stricter rules for saving one (AgencyProfileIn). */
export const AgencyProfile = z.object({
  legalName: z.string(), displayName: z.string(), gstin: z.string().nullable().optional(),
  addressLine1: z.string(), addressLine2: z.string().nullable().optional(), city: z.string(), state: z.string(), postalCode: z.string(),
  countryCode: z.string(), phone: z.string(), email: z.string(), invoicePrefix: z.string(), invoiceFooter: z.string().nullable().optional(),
  timezone: z.string(), currencyCode: z.string(), taxEnabled: z.boolean(), ownerName: z.string().nullable().optional(), logoFileId: z.string().uuid().nullable(), updatedAt: z.string(),
});
