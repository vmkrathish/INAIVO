import { z } from "zod";
import { EMAIL_MESSAGE, GSTIN_MESSAGE, PHONE_MESSAGE, PIN_MESSAGE, PREFIX_MESSAGE } from "./common.ts";
/** Mandatory: agency name, proprietor, GSTIN (15 characters), phone (10 digits), e-mail, address line 1, district, state, PIN (6 digits) and country.
 *  Optional: legal name, address line 2, invoice footer. The server enforces the same rules again. */
const req = (label: string, max: number) => z.string().trim().min(1, `Enter ${label}`).max(max);
export const AgencyProfileIn = z.object({
  legalName: z.string().max(200).default(""), displayName: z.string().trim().min(1, "Enter the agency name").max(200), ownerName: req("the proprietor name", 150),
  gstin: z.string().trim().min(1, "Enter the GSTIN").refine(v => /^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/.test(v.toUpperCase()), GSTIN_MESSAGE),
  addressLine1: req("address line 1", 500), addressLine2: z.string().max(500).nullable().optional(),
  locality: z.string().max(150).nullable().optional(), city: z.string().max(100).default(""), district: req("the district", 100), state: req("the state", 100),
  postalCode: z.string().trim().min(1, "Enter the PIN code").regex(/^[0-9]{6}$/, PIN_MESSAGE), countryCode: z.string().length(2, "Select the country").default("IN"),
  phone: z.string().trim().min(1, "Enter the phone number").regex(/^[0-9]{10}$/, PHONE_MESSAGE),
  email: z.string().trim().min(1, "Enter the email address").regex(/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/, EMAIL_MESSAGE),
  invoicePrefix: z.string().trim().regex(/^[A-Za-z0-9][A-Za-z0-9/-]{0,9}$/, PREFIX_MESSAGE).default("INV"), invoiceFooter: z.string().max(2000).nullable().optional(),
  timezone: z.string().max(64).default("Asia/Kolkata"), currencyCode: z.string().length(3).default("INR"), taxEnabled: z.boolean().default(true),
  upiId: z.string().max(100).refine(v => v === "" || /^[A-Za-z0-9._-]{2,64}@[A-Za-z][A-Za-z0-9.-]{1,31}$/.test(v), "Enter a valid UPI id such as name@bank").nullable().optional(),
  upiPayeeName: z.string().max(100).refine(v => v === "" || /^[\p{L}\p{N}_ .,'&()/-]{2,100}$/u.test(v.trim()), "Enter the payee name using letters, digits and . , ' & ( ) / - only").nullable().optional(),
  fssaiNumber: z.string().refine(v => v === "" || /^[0-9]{14}$/.test(v), "The FSSAI License / Registration Number must be exactly 14 digits").nullable().optional(), invoiceDeclaration: z.string().max(2000).nullable().optional(),
  bankName: z.string().max(100).refine(v => v === "" || /^[\p{L}\p{N}_ .,'&()/-]{2,100}$/u.test(v.trim()), "Enter the bank name using letters, digits and . , ' & ( ) / - only").nullable().optional(),
  bankAccountNumber: z.string().refine(v => v === "" || /^[0-9]{6,24}$/.test(v.replace(/[ -]/g, "")), "The account number must be 6 to 24 digits").nullable().optional(),
  bankIfsc: z.string().refine(v => v === "" || /^[A-Z]{4}0[A-Z0-9]{6}$/.test(v.replace(/ /g, "").toUpperCase()), "The IFSC must be 11 characters: 4 letters, the digit 0, then 6 letters or digits (for example ABCD0123456)").nullable().optional(),
});

/** What the server returns. Deliberately tolerant: a newly set-up agency may still have a blank address, phone and e-mail (nothing is invented),
 *  and reading a profile must never fail because of the stricter rules for saving one (AgencyProfileIn). */
export const AgencyProfile = z.object({
  legalName: z.string(), displayName: z.string(), gstin: z.string().nullable().optional(),
  addressLine1: z.string(), addressLine2: z.string().nullable().optional(), locality: z.string().nullable().optional(), city: z.string(), district: z.string().nullable().optional(), state: z.string(), postalCode: z.string(),
  countryCode: z.string(), phone: z.string(), email: z.string(), invoicePrefix: z.string(), invoiceFooter: z.string().nullable().optional(),
  timezone: z.string(), currencyCode: z.string(), taxEnabled: z.boolean(), ownerName: z.string().nullable().optional(), upiId: z.string().nullable().optional(), upiPayeeName: z.string().nullable().optional(), bankName: z.string().nullable().optional(), bankAccountNumber: z.string().nullable().optional(), bankIfsc: z.string().nullable().optional(), fssaiNumber: z.string().nullable().optional(), invoiceDeclaration: z.string().nullable().optional(), logoFileId: z.string().uuid().nullable(), updatedAt: z.string(),
});
