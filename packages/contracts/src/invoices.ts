import { z } from "zod";

/** Invoices: drafts, issued snapshots, payments and share links. Money is a decimal string, never a float; quantities are whole pieces. */
const Id = z.string().uuid();
const Int = z.number().int();
const Money = z.string();
const When = z.string().nullable();

export const InvoiceStatus = z.enum(["DRAFT", "ISSUED", "PARTIALLY_PAID", "PAID", "CANCELLED"]);
export type InvoiceStatus = z.infer<typeof InvoiceStatus>;
export const InvoiceLineType = z.enum(["ORDERED", "COMPLEMENTARY"]);

export const InvoiceRow = z.object({
  id: Id, invoiceNumber: z.string().nullable(), status: z.string(), displayStatus: InvoiceStatus, customerId: Id, shopName: z.string(), customerCode: z.string(),
  orderId: Id.nullable(), orderNumber: z.string().nullable(), sourceType: z.enum(["ORDER", "MANUAL"]).nullable(), invoiceDate: z.string(), grandTotal: Money.nullable(), amountPayable: Money.nullable(),
});
export type InvoiceRow = z.infer<typeof InvoiceRow>;
export const InvoiceList = z.object({ items: z.array(InvoiceRow), total: Int, issuedTotal: Money });

export const InvoiceLine = z.object({
  lineNo: Int.nullable(), productId: Id, productCode: z.string().nullable(), productName: z.string(), hsnCode: z.string().nullable(), quantityPieces: Int, piecesPerCase: Int.nullable(),
  ratePerCase: Money.nullable(), unitPrice: Money, pieceMrp: Money.nullable().optional(), pieceRate: Money.nullable().optional(), lineTotal: Money, taxRate: Money, cgstAmount: Money, sgstAmount: Money, igstAmount: Money, lineType: InvoiceLineType, orderItemId: Id.nullable(),
  discountShare: Money.nullable().optional(), authorisedAt: z.string().nullable().optional(), authorisedByName: z.string().nullable().optional(),
});
export type InvoiceLine = z.infer<typeof InvoiceLine>;

export const InvoiceParty = z.record(z.string(), z.unknown());
export const InvoicePayment = z.object({ id: Id, paymentReference: z.string(), method: z.string(), amount: Money, reference: z.string().nullable(), receivedAt: z.string() });

export const InvoiceDetail = z.object({
  id: Id, invoiceNumber: z.string().nullable(), status: z.string(), displayStatus: InvoiceStatus, customerId: Id, shopName: z.string(), ownerName: z.string().nullable(), customerCode: z.string(),
  orderId: Id.nullable(), orderNumber: z.string().nullable(), sourceType: z.enum(["ORDER", "MANUAL"]).nullable(), invoiceDate: z.string(), issuedAt: When, createdAt: z.string(), updatedAt: z.string(),
  vehicleNumber: z.string().nullable(), notes: z.string().nullable().optional(), cancelledAt: When, cancelReason: z.string().nullable(),
  replacesInvoiceId: Id.nullable(), replacesNumber: z.string().nullable(), replacedById: Id.nullable(), versionId: Id, versionNumber: Int,
  subtotal: Money, cgstTotal: Money, sgstTotal: Money, igstTotal: Money, roundOff: Money, grandTotal: Money, balancePayable: Money, creditAvailable: Money, amountPayable: Money,
  paymentStatus: z.enum(["UNPAID", "PARTIALLY_PAID", "PAID"]), paidTotal: Money, outstanding: Money.nullable(),
  discountTotal: Money.nullable().optional(), discountType: z.enum(["FIXED", "PERCENT"]).nullable().optional(), discountValue: Money.nullable().optional(), discountReason: z.string().nullable().optional(),
  discountSource: z.enum(["INVOICE", "CUSTOMER_POLICY"]).nullable().optional(), discountAppliedAt: z.string().nullable().optional(), discountAppliedByName: z.string().nullable().optional(),
  receivedOnInvoice: Money.nullable().optional(), returnCredit: Money.nullable().optional(), pendingOnInvoice: Money.nullable().optional(), moneyWaiting: z.boolean().optional(), previousOutstanding: Money.nullable().optional(), totalPayable: Money.nullable().optional(), remainingBalance: Money.nullable().optional(),
  lines: z.array(InvoiceLine), payments: z.array(InvoicePayment), blockers: z.array(z.string()).optional(), canIssue: z.boolean().optional(),
  amountInWords: z.string().nullable().optional(), isSnapshot: z.boolean(), agency: InvoiceParty, buyer: InvoiceParty, taxEnabled: z.boolean(),
});
export type InvoiceDetail = z.infer<typeof InvoiceDetail>;

export const InvoiceShare = z.object({ url: z.string().url(), expiresAt: z.string(), whatsappUrl: z.string().url(), message: z.string() });
export type InvoiceShare = z.infer<typeof InvoiceShare>;

/** What the draft editor sends. The server computes every amount; a missing rate falls back to the product's approved price (never invented). */
export const InvoiceLineInput = z.object({
  productId: Id, cases: Int.min(0), pieces: Int.min(0), ratePerCase: z.string().regex(/^\d+(\.\d{1,2})?$/, "Rate with at most 2 decimals").optional(), lineType: InvoiceLineType, orderItemId: Id.optional(),
});
export type InvoiceLineInput = z.infer<typeof InvoiceLineInput>;

export const PAYMENT_METHODS = ["CASH", "UPI", "BANK_TRANSFER", "OTHER"] as const;

/** The invoice's own discount, as the office sends it: FIXED rupees or PERCENT of the bill amount; NONE removes it. The server re-checks and computes the amount. */
export const InvoiceDiscountInput = z.object({ type: z.enum(["FIXED", "PERCENT", "NONE"]), value: z.string().regex(/^\d+(\.\d{1,2})?$/, "Amount with at most 2 decimals"), reason: z.string().max(300).optional() });
export type InvoiceDiscountInput = z.infer<typeof InvoiceDiscountInput>;
export function discountError(type: "FIXED" | "PERCENT" | "NONE", value: string, billAmount?: number): string | null {
  if (type === "NONE") return null;
  if (!/^\d+(\.\d{1,2})?$/.test(value.trim())) return "Enter the discount as a positive amount with at most 2 decimals";
  const n = Number(value);
  if (n <= 0) return "Enter the discount, or choose No discount";
  if (type === "PERCENT" && n > 100) return "A percentage discount cannot be more than 100";
  if (type === "FIXED" && billAmount !== undefined && n > billAmount) return "The discount cannot be more than the bill amount";
  return null;
}
