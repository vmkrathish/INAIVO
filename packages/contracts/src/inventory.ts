import { z } from "zod";

/** Quantities are whole pieces on the wire. Cases + loose pieces are derived on the server from the product's own case size. */
const Id = z.string().uuid();
const Int = z.number().int();
const When = z.string().nullable();

export const StockStatus = z.enum(["IN_STOCK", "LOW", "OUT_OF_STOCK"]);
export type StockStatus = z.infer<typeof StockStatus>;
export const DecisionStatus = z.enum(["PENDING", "APPROVED", "REJECTED"]);

export const StockRow = z.object({
  productId: Id, productCode: z.string(), productName: z.string(), brand: z.string().nullable(), imageFileId: Id.nullable().optional(), categoryId: Id.nullable().optional(), category: z.string().nullable().optional(), locationId: Id, location: z.string(),
  piecesPerCase: Int.nullable(), cases: Int, loosePieces: Int, totalPieces: Int, status: StockStatus, lowStockAt: Int, lowStockCustom: z.boolean().optional(), lastMovementAt: When,
  pendingInwardPieces: Int, pendingOutPieces: Int, reservedPieces: Int, damagedPieces: Int, availablePieces: Int,
  loadedPieces: Int, soldPieces: Int, returnedPieces: Int, openingPieces: Int, remainingPieces: Int,
});
export type StockRow = z.infer<typeof StockRow>;
export const StockSummary = z.object({ products: Int, outOfStock: Int, low: Int, totalPieces: Int, totalCases: Int.optional(), totalLoosePieces: Int.optional(), lowStockDefaultCases: Int.optional() });
export const StockCategory = z.object({ id: Id.nullable(), name: z.string(), products: Int, totalPieces: Int, low: Int, outOfStock: Int });
export const StockList = z.object({ items: z.array(StockRow), total: Int, summary: StockSummary, categories: z.array(StockCategory).default([]) });
export type StockList = z.infer<typeof StockList>;
export const ProductStock = z.object({ godown: z.array(StockRow), vehicles: z.array(StockRow) });

export const Location = z.object({ id: Id, name: z.string(), locationType: z.enum(["GODOWN", "VEHICLE"]), active: z.boolean(), vehicleId: Id.nullable() });
export const Supplier = z.object({ id: Id, name: z.string(), phone: z.string().nullable(), gstin: z.string().nullable() });

export const InwardRow = z.object({
  id: Id, inwardNumber: z.string(), status: DecisionStatus, inwardDate: z.string(), supplierInvoiceNumber: z.string().nullable(), supplier: z.string().nullable(),
  submittedBy: Id, submittedByName: z.string(), approvedAt: When, itemCount: Int, totalPieces: Int, cases: Int.optional(), loosePieces: Int.optional(),
});
export const InwardList = z.object({ items: z.array(InwardRow), total: Int });
export const QtyLine = z.object({ productId: Id, productCode: z.string(), productName: z.string(), piecesPerCase: Int.nullable(), cases: Int, loosePieces: Int, totalPieces: Int });
export const InwardItem = QtyLine.extend({ unitCost: z.string() });
export const Inward = z.object({
  id: Id, inwardNumber: z.string(), status: DecisionStatus, inwardDate: z.string(), notes: z.string().nullable(), supplierInvoiceNumber: z.string().nullable(), documentFileId: Id.nullable(),
  supplierId: Id.nullable(), supplier: z.string().nullable(), godownId: Id, godown: z.string(), submittedBy: Id, submittedByName: z.string(), approvedBy: Id.nullable(),
  approvedByName: z.string().nullable(), approvedAt: When, decisionNote: z.string().nullable(), items: z.array(InwardItem),
});
export type Inward = z.infer<typeof Inward>;

export const VehicleSalesman = z.object({ id: Id, name: z.string() });
export const Vehicle = z.object({
  id: Id, registrationNumber: z.string(), vehicleName: z.string(), active: z.boolean(), locationId: Id.nullable(), salesmanId: Id.nullable(), salesmanName: z.string().nullable(),
  salesmen: z.array(VehicleSalesman).optional(),   // absent from a server that allows one salesman per vehicle
  totalPieces: Int, productCount: Int, cases: Int.optional(), loosePieces: Int.optional(),
});
export type Vehicle = z.infer<typeof Vehicle>;

export const LoadRow = z.object({
  id: Id, loadNumber: z.string().nullable(), direction: z.enum(["LOAD", "UNLOAD"]), status: DecisionStatus, loadDate: z.string(), vehicleName: z.string(), registrationNumber: z.string(),
  salesmanName: z.string(), createdByName: z.string(), createdBy: Id, approvedAt: When, itemCount: Int, totalPieces: Int, cases: Int.optional(), loosePieces: Int.optional(),
});
export const LoadList = z.object({ items: z.array(LoadRow), total: Int });
export const Load = z.object({
  id: Id, loadNumber: z.string().nullable(), direction: z.enum(["LOAD", "UNLOAD"]), status: DecisionStatus, loadDate: z.string(), notes: z.string().nullable(), vehicleId: Id, vehicleName: z.string(),
  registrationNumber: z.string(), salesmanId: Id, salesmanName: z.string(), godownId: Id.nullable(), godown: z.string().nullable(), createdBy: Id, createdByName: z.string(),
  approvedBy: Id.nullable(), approvedByName: z.string().nullable(), approvedAt: When, rejectionReason: z.string().nullable(), items: z.array(QtyLine),
});
export type Load = z.infer<typeof Load>;

export const AdjustmentKind = z.enum(["DAMAGE", "SHORTAGE", "CORRECTION_ADD", "CORRECTION_REMOVE"]);
export const Adjustment = z.object({
  id: Id, adjustmentNumber: z.string(), kind: AdjustmentKind, quantityPieces: Int, cases: Int, loosePieces: Int, reason: z.string(), status: DecisionStatus, requestedAt: z.string(),
  reviewedAt: When, reviewNote: z.string().nullable(), locationId: Id, location: z.string(), productId: Id, productCode: z.string(), productName: z.string(),
  requestedByName: z.string(), requestedBy: Id, reviewedByName: z.string().nullable(),
});
export type Adjustment = z.infer<typeof Adjustment>;
export const AdjustmentList = z.object({ items: z.array(Adjustment), total: Int });

export const Movement = z.object({
  id: Id, createdAt: z.string(), movementType: z.string(), quantityDeltaPieces: Int, referenceType: z.string(), referenceId: Id.nullable(), notes: z.string().nullable(), productId: Id,
  productName: z.string(), productCode: z.string(), locationId: Id, location: z.string(), locationType: z.string(), createdByName: z.string(), casePieces: Int.nullish(),
});
export const MovementList = z.object({ items: z.array(Movement), total: Int });

export const Reconciliation = z.object({
  checked: Int, ok: z.boolean(), mismatches: z.array(z.object({ productId: Id, locationId: Id, balancePieces: Int, ledgerPieces: Int })),
});
export const ProductReportRow = z.object({
  productId: Id, productCode: z.string(), productName: z.string(), godownPieces: Int, vehiclePieces: Int, totalPieces: Int, cases: Int, loosePieces: Int, casePieces: Int.nullish(),
  inwardPieces: Int, damagedPieces: Int, shortagePieces: Int,
});
export const SalesmanReportRow = z.object({
  vehicleId: Id, vehicleName: z.string(), registrationNumber: z.string(), salesmanId: Id.nullable(), salesmanName: z.string().nullable(), locationId: Id,
  heldPieces: Int, loadedPieces: Int, unloadedPieces: Int, soldPieces: Int, returnedPieces: Int, damagedPieces: Int, heldCases: Int.optional(), heldLoose: Int.optional(), loadedCases: Int.optional(), loadedLoose: Int.optional(), unloadedCases: Int.optional(), unloadedLoose: Int.optional(), soldCases: Int.optional(), soldLoose: Int.optional(), returnedCases: Int.optional(), returnedLoose: Int.optional(), damagedCases: Int.optional(), damagedLoose: Int.optional(),
});

export const MyStock = z.object({
  vehicles: z.array(z.object({ id: Id, vehicleName: z.string(), registrationNumber: z.string() })).optional(),
  vehicle: z.object({ id: Id, vehicleName: z.string(), registrationNumber: z.string(), locationId: Id }).nullable(),
  items: z.array(StockRow), summary: StockSummary,
  recent: z.array(z.object({ createdAt: z.string(), movementType: z.string(), quantityDeltaPieces: Int, productName: z.string(), casePieces: Int.nullish() })),
  flow: z.array(z.object({ productId: Id, productCode: z.string(), productName: z.string(), piecesPerCase: Int.nullable().optional(), loaded: Int, unloaded: Int, sold: Int, returned: Int,
    damaged: Int, adjusted: Int, currentPieces: Int, availablePieces: Int })),
});
export type MyStock = z.infer<typeof MyStock>;

const HistoryLine = z.object({ name: z.string(), pieces: Int, perCase: Int.nullish(), complimentary: z.boolean().optional() });
const Pieces = Int.nullable();   // null = not available, which is not the same as zero
export const VehicleHistory = z.object({
  vehicle: z.object({ id: Id, vehicleName: z.string(), registrationNumber: z.string() }),
  salesmen: z.array(VehicleSalesman),
  days: z.array(z.object({
    date: z.string(),
    summary: z.object({ openingPieces: Pieces, loadedPieces: Pieces, unloadedPieces: Pieces, soldPieces: Pieces, closingPieces: Pieces, dispatchBilledPieces: Pieces, complimentaryPieces: Pieces }),
    loads: z.array(z.object({ id: Id, number: z.string().nullable(), direction: z.string(), status: z.string(), at: z.string(), createdBy: z.string().nullable(), approvedBy: z.string().nullable(), items: z.array(HistoryLine) })),
    bills: z.array(z.object({ invoiceId: Id, invoiceNumber: z.string().nullable(), orderId: Id.nullable(), orderNumber: z.string().nullable(), shop: z.string(), dispatchId: Id, dispatchNumber: z.string(), status: z.string(), salesman: z.string().nullable(), items: z.array(HistoryLine) })),
    orders: z.array(z.object({ orderId: Id, orderNumber: z.string(), shop: z.string(), status: z.string(), at: z.string(), salesman: z.string().nullable(), invoices: z.array(z.object({ invoiceId: Id, invoiceNumber: z.string() })), items: z.array(HistoryLine) })),
  })),
});
export type VehicleHistory = z.infer<typeof VehicleHistory>;

export const Availability = z.object({ productId: Id, status: z.enum(["AVAILABLE", "OUT_OF_STOCK"]) });

/** The words people use for each ledger movement. */
export const MOVEMENT_LABEL: Record<string, string> = {
  INWARD_APPROVED: "Stock inward", VEHICLE_LOAD_OUT: "Loaded onto vehicle (out of godown)", VEHICLE_LOAD_IN: "Loaded onto vehicle", VEHICLE_UNLOAD_OUT: "Unloaded from vehicle",
  VEHICLE_UNLOAD_IN: "Unloaded into godown", DAMAGE_WRITE_OFF: "Damaged", SHORTAGE_WRITE_OFF: "Shortage", CORRECTION_ADD: "Correction (added)", CORRECTION_REMOVE: "Correction (removed)",
};
