import { z } from "zod";

/** Phase 2: sales, customer orders, reservations, returns and daily closing. Quantities are whole pieces; money is a decimal string, never a float. */
const Id = z.string().uuid();
const Int = z.number().int();
const Money = z.string();
const When = z.string().nullable();

export const OrderStatus = z.enum(["SUBMITTED", "CONFIRMED", "INVOICED", "PARTIALLY_DELIVERED", "DELIVERED", "CANCELLED"]);
export type OrderStatus = z.infer<typeof OrderStatus>;
export const OrderType = z.enum(["CUSTOMER_ORDER", "FIELD_SALE"]);

export const OrderRow = z.object({
  id: Id, orderNumber: z.string(), orderType: OrderType, status: OrderStatus, orderDate: z.string(), grandTotal: Money, customerId: Id, shopName: z.string().nullable(),
  salesmanId: Id.nullable(), salesmanName: z.string().nullable(), lineCount: Int, pieces: Int, fulfilledPieces: Int, invoiceNumber: z.string().nullable(), unpricedLines: Int.optional(),
});
export type OrderRow = z.infer<typeof OrderRow>;
export const OrderList = z.object({ items: z.array(OrderRow), total: Int });

export const OrderItem = z.object({
  id: Id, productId: Id, productCode: z.string(), productName: z.string(), unitName: z.string(), unitPieces: Int.optional(), orderedQuantity: Int, quantityPieces: Int, fulfilledPieces: Int, unitPrice: Money.nullable(), lineTotal: Money.nullable(),
  reservedPieces: Int.nullable().optional(), consumedPieces: Int.nullable().optional(), releasedPieces: Int.nullable().optional(), reservationStatus: z.string().nullable().optional(),
});
export const ReservationEvent = z.object({ id: Id, createdAt: z.string(), event: z.enum(["RESERVED", "RELEASED", "CONSUMED"]), pieces: Int, note: z.string().nullable(), productName: z.string(), createdByName: z.string() });
export const OrderDetail = OrderRow.extend({
  notes: z.string().nullable(), confirmedAt: When, cancelledAt: When, cancelReason: z.string().nullable(), sourceLocation: z.string().nullable(),
  items: z.array(OrderItem),
  fulfilments: z.array(z.object({ id: Id, createdAt: z.string(), sourceType: z.enum(["GODOWN", "VEHICLE"]), sourceLocation: z.string().nullable(), createdByName: z.string(), pieces: Int })),
  invoice: z.object({ id: Id, invoiceNumber: z.string(), status: z.string(), invoiceDate: z.string() }).nullable(),
  reservationEvents: z.array(ReservationEvent),
  replayed: z.boolean().optional(),
});
export type OrderDetail = z.infer<typeof OrderDetail>;

export const CatalogueUnit = z.object({ id: Id, unitCode: z.string(), displayName: z.string(), pieceQuantity: Int, unitPrice: Money.nullable() });
export const CatalogueItem = z.object({
  productId: Id, productCode: z.string(), name: z.string(), brand: z.string().nullable(), priced: z.boolean(), casePieces: Int.nullable().optional(), caseLabel: z.string().nullable().optional(), units: z.array(CatalogueUnit),
  availability: z.enum(["AVAILABLE", "OUT_OF_STOCK"]).optional(), onVehiclePieces: Int.optional(), orderablePieces: Int.optional(),
});
export type CatalogueItem = z.infer<typeof CatalogueItem>;

export const ReservationRow = z.object({
  id: Id, orderId: Id, orderNumber: z.string(), shopName: z.string().nullable(), productId: Id, productCode: z.string(), productName: z.string(), location: z.string(),
  reservedPieces: Int, consumedPieces: Int, releasedPieces: Int, activePieces: Int, status: z.enum(["ACTIVE", "CONSUMED", "RELEASED"]), createdAt: z.string(),
});
export const ReservationList = z.object({ items: z.array(ReservationRow), total: Int });

export const SaleCustomer = z.object({ id: Id, shopName: z.string(), ownerName: z.string(), city: z.string(), phone: z.string() });
export const SalesDashboard = z.object({
  vehicle: z.object({ id: Id, vehicleName: z.string(), registrationNumber: z.string() }).nullable(),
  today: z.object({ sales: Int, pieces: Int }), stock: z.object({ pieces: Int, products: Int }),
  closing: z.object({ id: Id, closingNumber: z.string(), status: z.string() }).nullable(), pendingLoads: Int, recent: z.array(z.object({ id: Id, orderNumber: z.string() }).passthrough()),
});

export const ReturnStatus = z.enum(["REQUESTED", "APPROVED", "REJECTED", "COMPLETED"]);
export const ReturnOutcome = z.enum(["RESTOCK", "DAMAGED", "REJECTED", "PENDING_INSPECTION"]);
export type ReturnOutcome = z.infer<typeof ReturnOutcome>;
export const ReturnRow = z.object({
  id: Id, returnNumber: z.string(), status: ReturnStatus, requestedAt: z.string(), reason: z.string().nullable(), orderId: Id.nullable(), orderNumber: z.string().nullable(), customerId: Id,
  shopName: z.string().nullable(), reviewNote: z.string().nullable(), reviewedAt: When, completedAt: When, reviewedByName: z.string().nullable(), evidenceFileId: Id.nullable(),
  lineCount: Int, pieces: Int, pendingInspection: Int,
});
export type ReturnRow = z.infer<typeof ReturnRow>;
export const ReturnList = z.object({ items: z.array(ReturnRow), total: Int });
export const ReturnItem = z.object({
  id: Id, productId: Id, productCode: z.string(), productName: z.string(), quantityPieces: Int, approvedQuantityPieces: Int, unitValue: Money, approvedValue: Money,
  outcome: ReturnOutcome.nullable(), postedAt: When, location: z.string().nullable().optional(), note: z.string().nullable(),
});
export const ReturnDetail = ReturnRow.extend({ items: z.array(ReturnItem) });
export type ReturnDetail = z.infer<typeof ReturnDetail>;
export const EligibleItem = z.object({ productId: Id, productName: z.string(), productCode: z.string(), deliveredPieces: Int, returnedPieces: Int, unitValue: Money.nullable(), eligiblePieces: Int });

export const ClosingStage = z.enum(["AWAITING_REVIEW", "SENT_BACK", "AWAITING_ADMIN", "CLOSED"]);
export const ClosingRow = z.object({
  id: Id, closingNumber: z.string(), closingDate: z.string(), status: z.enum(["SUBMITTED", "REVIEWED", "REJECTED"]), submittedAt: z.string(), reviewedAt: When, reviewNote: z.string().nullable(),
  notes: z.string().nullable(), vehicleId: Id, vehicleName: z.string(), registrationNumber: z.string(), salesmanId: Id, salesmanName: z.string(), reviewedByName: z.string().nullable(),
  lineCount: Int, varianceLines: Int, variancePieces: Int, pendingAdjustments: Int, stage: ClosingStage,
});
export type ClosingRow = z.infer<typeof ClosingRow>;
export const ClosingList = z.object({ items: z.array(ClosingRow), total: Int });
export const ClosingItem = z.object({
  id: Id, productId: Id, productCode: z.string(), productName: z.string(), expectedPieces: Int, actualPieces: Int, variancePieces: Int,
  adjustmentNumber: z.string().nullable(), adjustmentStatus: z.string().nullable(), adjustmentKind: z.string().nullable(),
});
export const ClosingDetail = ClosingRow.extend({ items: z.array(ClosingItem) });
export type ClosingDetail = z.infer<typeof ClosingDetail>;
export const ClosingPreview = z.object({
  vehicle: z.object({ id: Id, vehicleName: z.string(), registrationNumber: z.string() }).nullable(),
  products: z.array(z.object({ productId: Id, productCode: z.string(), productName: z.string(), piecesPerCase: Int.nullable() })),
  today: z.object({ id: Id, closingNumber: z.string(), status: z.string() }).nullable(),
});

/** The customer's own dashboard: what they owe, and what they bought in the chosen period. */
export const CustomerPeriod = z.enum(["7d", "4w", "2m"]);
export type CustomerPeriod = z.infer<typeof CustomerPeriod>;
export const CustomerDashboard = z.object({
  balance: z.object({
    outstanding: Money, totalBilled: Money, paid: Money, openInvoiceCount: Int, overdueTracked: z.boolean(),
    openInvoices: z.array(z.object({ id: Id, invoiceNumber: z.string().nullable(), invoiceDate: z.string(), total: Money, paid: Money, balance: Money })),
  }),
  analytics: z.object({
    period: CustomerPeriod, from: z.string(), to: z.string(),
    totals: z.object({ invoicedSales: Money, invoiceCount: Int, ordersPlaced: Int, ordersPlacedValue: Money, ordersConfirmed: Int, ordersDelivered: Int, ordersCancelled: Int }),
    trend: z.array(z.object({ label: z.string(), from: z.string(), to: z.string(), invoiced: Money, ordered: Money, orders: Int })),
    contributionSource: z.enum(["INVOICED", "ORDERED"]),
    byCategory: z.array(z.object({ name: z.string(), amount: Money })),
    topProducts: z.array(z.object({ name: z.string(), amount: Money, pieces: Int })),
  }),
  generatedAt: z.string(),
});
export type CustomerDashboard = z.infer<typeof CustomerDashboard>;
