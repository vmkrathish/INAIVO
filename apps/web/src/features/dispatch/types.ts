import { z } from "zod";

const Q = z.object({ cases: z.number().int(), loose: z.number().int(), pieces: z.number().int() });
const Id = z.string();
export const DItem = z.object({ productId: Id, name: z.string(), brand: z.string().nullish(), code: z.string().nullish(), piecesPerCase: z.number().int().nullish(), complementary: z.boolean(), cases: z.number().int(), loose: z.number().int(), pieces: z.number().int() });
export const DShop = z.object({
  sequence: z.number().int(), invoiceId: Id, invoiceNumber: z.string().nullable(), invoiceDate: z.string(), customerId: Id, shopName: z.string(), ownerName: z.string().nullish(), phone: z.string().nullish(), customerCode: z.string(),
  routeId: Id.nullish(), routeName: z.string().nullish(), routeCode: z.string().nullish(), total: z.string(), paid: z.string(), due: z.string(), paymentStatus: z.enum(["PAID", "PARTIALLY_PAID", "UNPAID"]),
  items: z.array(DItem), complementaryItems: z.array(DItem), deliveryStatus: z.string().nullish(), delivery: z.object({ id: Id, deliveryNumber: z.string(), status: z.string(), attemptsUsed: z.number().int(), attemptLimit: z.number().int(), reviewRequired: z.boolean() }).nullish(), paidAtDispatch: z.string().nullish(), balanceAtDispatch: z.string().nullish(),
  previousDue: z.string().nullish(), shopToCollect: z.string().nullish(), previousBills: z.array(z.object({ invoiceNumber: z.string().nullish(), due: z.string() }).passthrough()).nullish(),
});
export const DProduct = z.object({ productId: Id, name: z.string(), code: z.string().nullish(), brand: z.string().nullish(), imageFileId: z.string().nullish(), piecesPerCase: z.number().int().nullish(), ordered: Q, complementary: Q, total: Q });
export const DTotals = z.object({ invoiceCount: z.number().int(), shopCount: z.number().int(), invoiceTotal: z.string(), paid: z.string(), due: z.string(), paidCount: z.number().int(), partiallyPaidCount: z.number().int(), unpaidCount: z.number().int(),
  orderedPieces: z.number().int(), complementaryPieces: z.number().int(), totalPieces: z.number().int(), complementaryValue: z.string(), previousDue: z.string().nullish(), toCollect: z.string().nullish() });
export const DBrand = z.object({ brand: z.string().nullable(), productCount: z.number().int(), orderedPieces: z.number().int(), complementaryPieces: z.number().int(), totalPieces: z.number().int(), cases: z.number().int(), loose: z.number().int() });
export const Report = z.object({ products: z.array(DProduct), brands: z.array(DBrand).optional(), shops: z.array(DShop), totals: DTotals });
export type Report = z.infer<typeof Report>;
export type DShop = z.infer<typeof DShop>;

export const Eligible = z.object({
  items: z.array(z.object({ invoiceId: Id, invoiceNumber: z.string().nullable(), invoiceDate: z.string(), customerId: Id, shopName: z.string(), customerCode: z.string(), routeName: z.string().nullish(), routeCode: z.string().nullish(),
    total: z.string(), paid: z.string(), due: z.string(), paymentStatus: z.enum(["PAID", "PARTIALLY_PAID", "UNPAID"]),
    products: z.array(z.object({ name: z.string(), complementary: z.boolean(), cases: z.number().int(), loose: z.number().int(), pieces: z.number().int() })) })),
  total: z.number().int(), filterRequired: z.boolean(),
});
export const VehicleOption = z.object({ id: Id, registrationNumber: z.string(), vehicleName: z.string(), salesmanId: Id.nullish(), salesmanName: z.string().nullish(), salesmen: z.array(z.object({ id: Id, name: z.string() })).optional() });
export const DispatchRow = z.object({ id: Id, dispatchNumber: z.string(), dispatchDate: z.string(), status: z.enum(["OUT_FOR_DELIVERY", "COMPLETED", "CANCELLED"]), registrationNumber: z.string(), vehicleName: z.string(), salesmanName: z.string().nullish(),
  invoiceCount: z.number().int(), invoiceTotal: z.string(), routeNames: z.string() });
export const DispatchList = z.object({ items: z.array(DispatchRow), total: z.number().int() });
export const Dispatch = DispatchRow.extend({
  deliveries: z.array(z.object({ invoiceId: Id, deliveryId: Id.nullish(), status: z.string().nullish(), cash: z.string().nullish(), upi: z.string().nullish(), waiting: z.string().nullish(), invoiceTotal: z.string().nullish() }).passthrough()).optional(),
  notes: z.string().nullish(), cancelReason: z.string().nullish(), report: Report, warnings: z.array(z.string()),
  routes: z.array(z.object({ id: Id, routeName: z.string(), routeCode: z.string().nullish() })),
  events: z.array(z.object({ event: z.string(), note: z.string().nullish(), createdAt: z.string(), byName: z.string().nullish() })),
  notifications: z.array(z.object({ id: Id, shopName: z.string(), channel: z.string(), recipientPhone: z.string().nullish(), message: z.string(), status: z.string(), sentAt: z.string().nullish() })),
});
export type Dispatch = z.infer<typeof Dispatch>;

export const qtyLabel = (cases: number, loose: number, pieces?: number): string => {
  const parts = [cases ? `${cases} ${cases === 1 ? "case" : "cases"}` : "", loose ? `${loose} ${loose === 1 ? "piece" : "pieces"}` : ""].filter(Boolean).join(" + ") || "0";
  return pieces !== undefined && cases ? `${parts} (${pieces} pcs)` : parts;
};
export const PAY_LABEL: Record<string, string> = { PAID: "Paid", PARTIALLY_PAID: "Partially paid", UNPAID: "Unpaid" };
export const PAY_TONE: Record<string, string> = { PAID: "success", PARTIALLY_PAID: "warn", UNPAID: "danger" };
export const DELIVERY_LABEL: Record<string, string> = { OUT_FOR_DELIVERY: "Out for delivery", COMPLETED: "Delivered", DELIVERED: "Delivered", CANCELLED: "Cancelled", RELEASED: "Released" };
