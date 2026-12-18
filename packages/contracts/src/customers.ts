import { z } from "zod";
import { MoneySchema } from "./common.ts";

const n = z.number().int();
const money = MoneySchema.nullable();
const page = { total: n, limit: n, offset: n };

/** Balances, credit and payments are staff-only: for a salesman the server sends null (or leaves the field out). */
export const CustomerSummary = z.object({
  activeCustomers: n, allCustomers: n, totalOutstanding: money, totalCredit: money, customersWithDues: n.nullable(),
});
export const CustomerRow = z.object({
  id: z.string().uuid(), customerCode: z.string(), ownerName: z.string(), shopName: z.string(), phone: z.string(), address: z.string().nullable().optional(), city: z.string().nullable().optional(),
  routeId: z.string().uuid().nullable(), routeName: z.string().nullable(), status: z.string(), lastInvoiceDate: z.string().nullable(),
  outstanding: money, creditBalance: money, openInvoiceCount: n.nullable(),
});
export const CustomerPage = z.object({ items: z.array(CustomerRow), ...page, summary: CustomerSummary });

export const CustomerDetail = z.object({
  id: z.string().uuid(), userId: z.string().uuid(), customerCode: z.string(), ownerName: z.string(), shopName: z.string(), phone: z.string(), email: z.string().nullable().optional(),
  status: z.string(), address: z.string(), city: z.string(), postalCode: z.string(), state: z.string().nullable().optional(), gstin: z.string().nullable(),
  routeId: z.string().uuid().nullable(), routeName: z.string().nullable(), creditLimit: MoneySchema.nullable().optional(), latitude: z.union([z.number(), z.string()]).nullable().optional(), longitude: z.union([z.number(), z.string()]).nullable().optional(),
  createdAt: z.string(), updatedAt: z.string(), createdByName: z.string().nullable().optional(), updatedByName: z.string().nullable().optional(),
});

export const CustomerFinancials = z.object({
  totalInvoiced: MoneySchema, totalPaid: MoneySchema, outstanding: MoneySchema, issuedInvoiceCount: n, outstandingInvoiceCount: n, lastInvoiceDate: z.string().nullable(),
  creditBalance: MoneySchema, creditLimit: MoneySchema.nullable(), creditLimitEnforced: z.boolean(), awaitingVerification: MoneySchema, awaitingVerificationCount: n,
  draftInvoiceCount: n, draftInvoiceTotal: MoneySchema, definitions: z.record(z.string()),
});

/** Money columns are absent for a salesman (the invoice itself shows no balance to him), so they are optional here. */
export const CustomerInvoiceRow = z.object({
  id: z.string().uuid(), invoiceNumber: z.string().nullable(), invoiceDate: z.string().nullable(), status: z.string(), productCount: n,
  grandTotal: MoneySchema.optional(), amountReceived: money.optional(), balance: money.optional(), paymentStatus: z.string().nullable().optional(),
});
export const CustomerInvoicePage = z.object({
  items: z.array(CustomerInvoiceRow), ...page,
  totals: z.object({ issuedInvoiced: MoneySchema, issuedReceived: MoneySchema, issuedOutstanding: MoneySchema }).nullable(),
});

export const CustomerPaymentPage = z.object({
  items: z.array(z.object({
    id: z.string().uuid(), paidOn: z.string().nullable(), invoiceId: z.string().uuid().nullable(), invoiceNumber: z.string().nullable(), paymentMethod: z.string(),
    reference: z.string().nullable(), amount: MoneySchema, status: z.string(), recordedBy: z.string().nullable(), verifiedAt: z.string().nullable(),
  })), ...page,
  totals: z.object({ confirmed: MoneySchema, pending: MoneySchema, rejectedOrReversedCount: n }),
});

export const CustomerOrderPage = z.object({
  items: z.array(z.object({
    id: z.string().uuid(), orderNumber: z.string(), orderDate: z.string(), status: z.string(), grandTotal: MoneySchema.optional(), productCount: n, products: z.string().nullable(),
    confirmationStatus: z.string(), fulfilmentStatus: z.string(), orderedPieces: n, fulfilledPieces: n,
  })), ...page,
});

export const CustomerActivityPage = z.object({
  items: z.array(z.object({ id: z.union([z.string(), z.number()]), action: z.string(), area: z.string(), entityId: z.string().nullable(), at: z.string(), actor: z.string().nullable(), changedFields: z.array(z.string()) })), ...page,
});
export type CustomerRowT = z.infer<typeof CustomerRow>;
