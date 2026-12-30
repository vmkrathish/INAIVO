import { z } from "zod";

/** Phase 2: sales, customer orders, reservations, returns and daily closing. Quantities are whole pieces; money is a decimal string, never a float. */
const Id = z.string().uuid();
const Int = z.number().int();
const Money = z.string();
const When = z.string().nullable();

export const OrderStatus = z.enum(["SUBMITTED", "CONFIRMED", "INVOICED", "PARTIALLY_DELIVERED", "DELIVERED", "CANCELLED", "REJECTED"]);
export type OrderStatus = z.infer<typeof OrderStatus>;
export const OrderType = z.enum(["CUSTOMER_ORDER", "FIELD_SALE"]);
/** P1: who placed the order, and where its preparation stands. Both are absent / null on orders made before order preparation existed. */
export const OrderOrigin = z.enum(["CUSTOMER", "OFFICE", "SALESMAN"]);
export const PreparationStatus = z.enum(["IN_PREPARATION", "PREPARED"]);

export const PaymentStatus = z.enum(["NOT_INVOICED", "UNPAID", "PARTIALLY_PAID", "PAID", "PENDING_VERIFICATION"]);
export type PaymentStatus = z.infer<typeof PaymentStatus>;

/** What actually reached the door, read from the order's delivery records. fulfilledPieces is only what the office RELEASED from stock, so the two can differ (released 100, delivered 0, still out for delivery).
 *  null/absent: the order has no live delivery, or this user cannot read it; clients then show the released quantity as before. */
export const OrderDeliveryProgress = z.object({ status: z.string(), deliveryId: Id, deliveryNumber: z.string(), deliveredPieces: Int });
export type OrderDeliveryProgress = z.infer<typeof OrderDeliveryProgress>;

export const OrderRow = z.object({
  id: Id, orderNumber: z.string(), orderType: OrderType, status: OrderStatus, orderDate: z.string(), grandTotal: Money.optional(), customerId: Id, shopName: z.string().nullable(), customerCode: z.string().nullable().optional(),
  salesmanId: Id.nullable(), salesmanName: z.string().nullable(), lineCount: Int, pieces: Int, fulfilledPieces: Int, cases: Int.optional(), loosePieces: Int.optional(), fulfilledCases: Int.optional(), fulfilledLoosePieces: Int.optional(), invoiceNumber: z.string().nullable(), unpricedLines: Int.optional(),
  origin: OrderOrigin.nullable().optional(), preparationStatus: PreparationStatus.nullable().optional(),
  deliveryProgress: OrderDeliveryProgress.nullable().optional(),
  /** Read-only, derived by the server from the live invoice and the ledger's CONFIRMED allocations. Separate from the order, invoice and delivery states. */
  paymentStatus: PaymentStatus.optional(),
  // Order Schedule: route and discount figures, plus (staff only) contact, products and approver
  routeName: z.string().nullable().optional(), discountAmount: Money.nullable().optional(), finalAmount: Money.nullable().optional(), grossAmount: Money.nullable().optional(), payableAmount: Money.nullable().optional(), customerPhone: z.string().nullable().optional(),
  itemSummary: z.array(z.string()).optional(), createdByName: z.string().nullable().optional(), confirmedAt: z.string().nullable().optional(), confirmedByName: z.string().nullable().optional(),
});
export type OrderRow = z.infer<typeof OrderRow>;
export const OrderList = z.object({ items: z.array(OrderRow), total: Int });

/** A direct route sale as the salesman sees it: never its value. */
export const SaleRow = z.object({ id: Id, orderNumber: z.string(), orderDate: z.string(), shopName: z.string().nullable(), pieces: Int, cases: Int.optional(), loosePieces: Int.optional(), lineCount: Int, invoiceNumber: z.string().nullable().optional() });
export type SaleRow = z.infer<typeof SaleRow>;
export const SaleList = z.object({ items: z.array(SaleRow), total: Int });

export const OrderItem = z.object({
  id: Id, productId: Id, packagingOptionId: Id.optional(), productCode: z.string(), productName: z.string(), unitName: z.string(), unitPieces: Int.optional(), casePieces: Int.nullish(), orderedQuantity: Int, quantityPieces: Int, fulfilledPieces: Int, unitPrice: Money.nullable().optional(), lineTotal: Money.nullable().optional(),
  reservedPieces: Int.nullable().optional(), consumedPieces: Int.nullable().optional(), releasedPieces: Int.nullable().optional(), reservationStatus: z.string().nullable().optional(),
  preparedPieces: Int.nullable().optional(),
});
export const ReservationEvent = z.object({ id: Id, createdAt: z.string(), event: z.enum(["RESERVED", "RELEASED", "CONSUMED"]), pieces: Int, note: z.string().nullable(), productName: z.string(), createdByName: z.string() });
/** Staff only: the internal side of the preparation and the discount (the server returns it to nobody else). */
export const OrderInternal = z.object({
  draftDiscountType: z.enum(["PERCENT", "FIXED"]).nullable().optional(), draftDiscountValue: Money.nullable().optional(), draftDiscountAmount: Money.nullable().optional(),
  discountReason: z.string().nullable().optional(), appliedByName: z.string().nullable().optional(), discountAppliedAt: When.optional(), confirmedByName: z.string().nullable().optional(),
  discountConfirmedAt: When.optional(), preparedByName: z.string().nullable().optional(), preparedAt: When.optional(), internalRejectionNote: z.string().nullable().optional(), invoiceId: Id.nullable().optional(),
});
export type OrderInternal = z.infer<typeof OrderInternal>;
/** Phase D (staff only): an office discount request, or the last decision on one. A pending request changes no amount on the order. */
export const DiscountRequestInfo = z.object({
  id: Id, status: z.string(), discountType: z.enum(["PERCENT", "FIXED"]), discountValue: Money, requestedAmount: Money.optional(), reason: z.string().nullable().optional(),
  createdAt: When.optional(), decisionNote: z.string().nullable().optional(), decidedAt: When.optional(), requestedByName: z.string().nullable().optional(), current: z.boolean().optional(),
});
export type DiscountRequestInfo = z.infer<typeof DiscountRequestInfo>;
/** One row of the administrator's discount-request queue (GET /orders/discount-requests). */
export const DiscountRequestRow = z.object({
  id: Id, orderId: Id, orderNumber: z.string(), requestedBy: Id.optional(), requestedByName: z.string().nullable().optional(), discountType: z.enum(["PERCENT", "FIXED"]), discountValue: Money,
  requestedAmount: Money, reason: z.string().nullable().optional(), status: z.enum(["PENDING", "APPROVED", "REJECTED", "SUPERSEDED"]), decidedBy: Id.nullable().optional(), decidedAt: When.optional(),
  decisionNote: z.string().nullable().optional(), appliedAmount: Money.nullable().optional(), createdAt: When.optional(),
});
export type DiscountRequestRow = z.infer<typeof DiscountRequestRow>;
export const DiscountDecisionResult = z.object({ result: z.enum(["APPROVED", "REJECTED", "STALE"]) });
export const OrderDetail = OrderRow.extend({
  notes: z.string().nullable(), confirmedAt: When, cancelledAt: When, cancelReason: z.string().nullable(), sourceLocation: z.string().nullable(),
  items: z.array(OrderItem),
  fulfilments: z.array(z.object({ id: Id, createdAt: z.string(), sourceType: z.enum(["GODOWN", "VEHICLE"]), sourceLocation: z.string().nullable(), createdByName: z.string(), pieces: Int })),
  invoice: z.object({ id: Id, invoiceNumber: z.string(), status: z.string(), invoiceDate: z.string() }).nullable(),
  reservationEvents: z.array(ReservationEvent),
  replayed: z.boolean().optional(),
  // P1 (customer-facing figures are calculated by the server; clients only display them)
  rejectionReason: z.string().nullable().optional(), rejectedAt: When.optional(), preparedSubtotal: Money.nullable().optional(), subtotal: Money.nullable().optional(),   // subtotal: sent to a salesman (his own order's total before discount)
  discountType: z.enum(["PERCENT", "FIXED"]).nullable().optional(), discountValue: Money.nullable().optional(), discountAmount: Money.nullable().optional(), finalAmount: Money.nullable().optional(),
  discountConfirmed: z.boolean().optional(), billingRev: Int.optional(), createdByRole: z.string().nullable().optional(), invoiceMismatch: z.string().nullable().optional(),
  generatedInvoiceId: Id.nullable().optional(), internal: OrderInternal.nullable().optional(),
  // Phase D (staff only)
  confirmedByName: z.string().nullable().optional(), rejectedByName: z.string().nullable().optional(),
  pendingDiscountRequest: DiscountRequestInfo.nullable().optional(), lastDiscountDecision: DiscountRequestInfo.nullable().optional(),
  // E1: edit before approval, lock after it, cancel-and-replace
  editHistory: z.array(z.object({ at: z.string(), by: z.string().nullable(), totalBefore: z.union([z.number(), z.string()]).nullable(), totalAfter: z.union([z.number(), z.string()]).nullable(), entries: z.array(z.string()) })).optional(),
  replacedDiscount: z.object({ type: z.enum(["PERCENT", "FIXED"]).nullable(), value: Money.nullable(), amount: Money.nullable() }).nullable().optional(),
  lockedAt: z.string().nullable().optional(), editable: z.boolean().optional(), staffNote: z.string().nullable().optional(), replacesOrderNumber: z.string().nullable().optional(), replacedByOrderNumber: z.string().nullable().optional(),
  // W1: the customer's default discount this order was created with (a snapshot)
  defaultDiscountType: z.enum(["PERCENT", "FIXED"]).nullable().optional(), defaultDiscountValue: Money.nullable().optional(),
});
export type OrderDetail = z.infer<typeof OrderDetail>;

/** What an edit would change, worked out by the server before anything is saved. */
export const OrderEditPreview = z.object({
  changes: z.array(z.object({ kind: z.enum(["QUANTITY", "ADDED", "REMOVED"]), productName: z.string(), unitName: z.string(), quantityBefore: Int.nullable(), quantityAfter: Int.nullable(),
    unitPrice: Money.nullable(), lineTotalBefore: Money.nullable(), lineTotalAfter: Money.nullable(),
    priceBasis: z.enum(["AGREED", "CURRENT"]).optional() })),   // ADDED lines only
  subtotalBefore: Money.nullable(), subtotalAfter: Money, notesChanged: z.boolean(),
});
export type OrderEditPreview = z.infer<typeof OrderEditPreview>;

export const CatalogueUnit = z.object({ id: Id, unitCode: z.string(), displayName: z.string(), pieceQuantity: Int, unitPrice: Money.nullable() });
export const CatalogueItem = z.object({
  productId: Id, productCode: z.string(), name: z.string(), brand: z.string().nullable(), brandId: z.string().nullish(), categoryId: z.string().nullish(), category: z.string().nullish(), imageFileId: z.string().nullish(), priced: z.boolean(), casePieces: Int.nullable().optional(), caseLabel: z.string().nullable().optional(), units: z.array(CatalogueUnit),
  availability: z.enum(["AVAILABLE", "OUT_OF_STOCK"]).optional(), onVehiclePieces: Int.optional(), orderablePieces: Int.optional(), godownPhysicalPieces: Int.optional(), godownReservedPieces: Int.optional(),
});
export type CatalogueItem = z.infer<typeof CatalogueItem>;

export const ReservationRow = z.object({
  id: Id, orderId: Id, orderNumber: z.string(), shopName: z.string().nullable(), productId: Id, productCode: z.string(), productName: z.string(), location: z.string(),
  reservedPieces: Int, consumedPieces: Int, releasedPieces: Int, activePieces: Int, casePieces: Int.nullish(), status: z.enum(["ACTIVE", "CONSUMED", "RELEASED"]), createdAt: z.string(),
});
export const ReservationList = z.object({ items: z.array(ReservationRow), total: Int });

export const OrderFlow = z.object({ enabled: z.boolean() });
export const SaleCustomer = z.object({ id: Id, customerCode: z.string().nullable().optional(), shopName: z.string(), ownerName: z.string(), city: z.string(), phone: z.string() });

/** B2: the server's price and discount preview for Create Bill. Every figure is calculated by the server; nothing is created by asking for it. A salesman receives it without the money keys the platform hides, except these. */
export const QuoteLine = z.object({ productId: Id, packagingOptionId: Id, quantity: Int, pieces: Int, unitPrice: Money.nullable().optional(), lineTotal: Money.nullable().optional(), name: z.string(), code: z.string() });
export const QuoteDiscount = z.object({ state: z.enum(["NONE", "DEFAULT_APPLIES", "UNKNOWN"]), type: z.enum(["PERCENT", "FIXED"]).nullable().optional(), value: Money.nullable().optional(), amount: Money.nullable().optional() });   // type/value (the discount rule) are sent to staff and the customer only; a salesman receives the amount
export const OrderQuote = z.object({
  lines: z.array(QuoteLine), productCount: Int, totalPieces: Int, subtotal: Money.optional(), unpricedLines: Int, discount: QuoteDiscount, finalAmount: Money.nullable().optional(),
});
export type OrderQuote = z.infer<typeof OrderQuote>;
export const SalesDashboard = z.object({
  vehicle: z.object({ id: Id, vehicleName: z.string(), registrationNumber: z.string() }).nullable(),
  today: z.object({ sales: Int, pieces: Int, cases: Int.optional(), loosePieces: Int.optional() }), stock: z.object({ pieces: Int, products: Int, cases: Int.optional(), loosePieces: Int.optional() }),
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
  id: Id, productId: Id, productCode: z.string(), productName: z.string(), quantityPieces: Int, approvedQuantityPieces: Int, unitValue: Money, approvedValue: Money, casePieces: Int.nullish(),
  outcome: ReturnOutcome.nullable(), postedAt: When, location: z.string().nullable().optional(), note: z.string().nullable(),
});
export const ReturnDetail = ReturnRow.extend({ items: z.array(ReturnItem) });
export type ReturnDetail = z.infer<typeof ReturnDetail>;
export const EligibleItem = z.object({ productId: Id, productName: z.string(), productCode: z.string(), deliveredPieces: Int, returnedPieces: Int, unitValue: Money.nullable(), eligiblePieces: Int, casePieces: Int.nullish() });

export const ClosingStage = z.enum(["AWAITING_REVIEW", "SENT_BACK", "AWAITING_ADMIN", "CLOSED"]);
export const ClosingRow = z.object({
  id: Id, closingNumber: z.string(), closingDate: z.string(), status: z.enum(["SUBMITTED", "REVIEWED", "REJECTED"]), submittedAt: z.string(), reviewedAt: When, reviewNote: z.string().nullable(),
  notes: z.string().nullable(), vehicleId: Id, vehicleName: z.string(), registrationNumber: z.string(), salesmanId: Id, salesmanName: z.string(), reviewedByName: z.string().nullable(),
  lineCount: Int, varianceLines: Int, variancePieces: Int, pendingAdjustments: Int, stage: ClosingStage,
});
export type ClosingRow = z.infer<typeof ClosingRow>;
export const ClosingList = z.object({ items: z.array(ClosingRow), total: Int });
export const ClosingItem = z.object({
  id: Id, productId: Id, productCode: z.string(), productName: z.string(), expectedPieces: Int, actualPieces: Int, variancePieces: Int, casePieces: Int.nullish(),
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

/** D1: a creator's private working copy of an order. No prices; saving moves nothing. */
export const OrderDraftLine = z.object({ productId: Id, packagingOptionId: Id, quantity: Int, productCode: z.string(), productName: z.string(), unitCode: z.string(), unitName: z.string(), unitPieces: Int });
export const OrderDraft = z.object({
  id: Id, status: z.enum(["DRAFT", "SUBMITTED", "DISCARDED"]), rev: Int, customerId: Id.nullable(), shopName: z.string().nullable(), customerCode: z.string().nullable(), notes: z.string().nullable(),
  orderId: Id.nullable(), orderNumber: z.string().nullable(), createdAt: z.string(), updatedAt: z.string(), submittedAt: z.string().nullable(), lineCount: Int, lines: z.array(OrderDraftLine),
  /** Why a working draft cannot be submitted right now (customer inactive, route changed, product gone, feature off). The draft is kept as it is. */
  blocker: z.object({ code: z.string(), message: z.string() }).nullable().optional(),
});
export type OrderDraft = z.infer<typeof OrderDraft>;
export const OrderDraftSummary = OrderDraft.omit({ lines: true }).extend({ pieces: Int });
export type OrderDraftSummary = z.infer<typeof OrderDraftSummary>;

/** What approving a submitted order would produce (staff only; every figure is the server's). */
export const ApprovalPreview = z.object({
  subtotal: Money, discountType: z.enum(["PERCENT", "FIXED"]).nullable(), discountValue: Money.nullable(), discountAmount: Money, finalAmount: Money,
  defaultDiscountType: z.enum(["PERCENT", "FIXED"]).nullable(), defaultDiscountValue: Money.nullable(),
  stock: z.array(z.object({ productName: z.string(), orderedPieces: Int, availablePieces: Int, enough: z.boolean(), unpriced: z.boolean(), casePieces: Int.nullish() })),
});
export type ApprovalPreview = z.infer<typeof ApprovalPreview>;
