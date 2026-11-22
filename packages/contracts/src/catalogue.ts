import { z } from "zod";
import { MoneySchema } from "./common.ts";

export const ProductStatus = z.enum(["PENDING", "APPROVED", "REJECTED", "INACTIVE"]);
/** Quantities only. Half-case and quarter-case PRICES are internal and never part of the catalogue. */
export const Packaging = z.object({ piecesPerCase: z.number().int().nullable(), halfCasePieces: z.number().int().nullable(), quarterCasePieces: z.number().int().nullable() });
export const PendingPrice = z.object({ id: z.string().uuid(), pieceMrp: MoneySchema.nullable(), caseMrp: MoneySchema.nullable(), retailerCasePrice: MoneySchema.nullable(), createdAt: z.string() });
/** The catalogue presentation. There is deliberately no retailer price per piece in this shape. */
export const Product = z.object({
  id: z.string().uuid(), productCode: z.string(), name: z.string(), description: z.string().nullable(), barcode: z.string().nullable(), status: ProductStatus,
  categoryId: z.string().uuid().nullable(), category: z.string().nullable(), brandId: z.string().uuid().nullable(), brand: z.string().nullable(),
  manufacturerId: z.string().uuid().nullable(), manufacturer: z.string().nullable(), imageFileId: z.string().uuid().nullable(),
  piecesPerCase: z.number().int().nullable(), pieceMrp: MoneySchema.nullable(), caseMrp: MoneySchema.nullable(), retailerCasePrice: MoneySchema.nullable(),
 
  priceEffectiveFrom: z.string().nullable(), hsnCode: z.string().nullable(), taxRate: MoneySchema, packaging: Packaging, pendingPrice: PendingPrice.nullable(),
  pendingChangeRequests: z.number().int(), rejectionReason: z.string().nullable(),
});
export const OrderUnit = z.object({ id: z.string().uuid(), unitCode: z.enum(["CASE", "HALF_CASE", "QUARTER_CASE", "PIECE"]), displayName: z.string(), pieceQuantity: z.number().int().positive(), amount: MoneySchema.nullable() });
export const PriceHistory = z.object({
  id: z.string().uuid(), pieceMrp: MoneySchema.nullable(), caseMrp: MoneySchema.nullable(), retailerCasePrice: MoneySchema.nullable(), piecesPerCase: z.number().int().nullable(),
  approvalStatus: z.enum(["PENDING", "APPROVED", "REJECTED"]), effectiveFrom: z.string(), effectiveTo: z.string().nullable(), createdByName: z.string().nullable(),
  approvedByName: z.string().nullable(), createdAt: z.string(), approvedAt: z.string().nullable(), rejectionReason: z.string().nullable(),
});

const money = z.string().regex(/^\d+(\.\d{1,2})?$/, "Enter an amount such as 40 or 40.50");
/** Form values for add / edit. Amounts are typed as text and sent as decimal strings; the server does the arithmetic with NUMERIC / Decimal. */
export const ProductForm = z.object({
  productCode: z.string().trim().min(2, "Enter a product code").max(60).regex(/^[A-Za-z0-9][A-Za-z0-9._\/-]*$/, "Letters, digits and . _ / - only"),
  name: z.string().trim().min(1, "Enter the product name").max(200),
  description: z.string().max(2000).optional(), barcode: z.string().max(100).optional(),
  categoryId: z.string().uuid("Choose a brand that has a category configured"), brandId: z.string().uuid("Choose a brand: it sets the category and manufacturer"), manufacturerId: z.string().optional(),   // category and manufacturer come from the brand
  piecesPerCase: z.coerce.number().int("Whole pieces only").min(1, "At least 1").max(100000),
  halfCasePieces: z.string().optional(), quarterCasePieces: z.string().optional(),
  pieceMrp: money,
  /** Optional: leave empty and an administrator enters it later ("Pending retailer price"). */
  retailerCasePrice: money.or(z.literal("")).optional(),
  /** Optional, typed by hand: 4, 6 or 8 digits. */
  hsnCode: z.string().trim().regex(/^(\d{4}|\d{6}|\d{8})?$/, "HSN code must be 4, 6 or 8 digits (numbers only)").optional(),
});
export const RetailerPriceForm = z.object({ retailerCasePrice: money });

export const MasterOut = z.object({ id: z.string().uuid(), name: z.string(), active: z.boolean(), description: z.string().nullable(), manufacturerId: z.string().uuid().nullable(), manufacturer: z.string().nullable(), categoryId: z.string().uuid().nullable().optional(), category: z.string().nullable().optional(), productCount: z.number().int() });
export const Lookup = z.object({ id: z.string().uuid(), name: z.string(), detail: z.string().nullable() });

export const ApprovalProduct = z.object({ id: z.string().uuid(), productCode: z.string(), name: z.string(), createdByName: z.string().nullable(), createdAt: z.string(), kind: z.string() });
export const ApprovalPrice = z.object({
  id: z.string().uuid(), productId: z.string().uuid(), productCode: z.string(), productName: z.string(), pieceMrp: MoneySchema.nullable(), caseMrp: MoneySchema.nullable(),
  retailerCasePrice: MoneySchema.nullable(), currentRetailerCasePrice: MoneySchema.nullable(), createdByName: z.string().nullable(), createdAt: z.string(),
});
export const ApprovalChange = z.object({
  id: z.string().uuid(), productId: z.string().uuid().nullable(), productCode: z.string().nullable(), productName: z.string().nullable(), requestType: z.string(),
  proposedData: z.record(z.string(), z.unknown()), requestedByName: z.string().nullable(), createdAt: z.string(),
});
export const Approvals = z.object({ products: z.array(ApprovalProduct), prices: z.array(ApprovalPrice), changeRequests: z.array(ApprovalChange), stockInwards: z.number().int(), total: z.number().int() });
