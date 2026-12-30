import { z } from "zod";

const Id = z.string();
export const DStatus = z.enum(["PENDING", "SCHEDULED", "OUT_FOR_DELIVERY", "DELIVERED", "PARTIALLY_DELIVERED", "FAILED", "CANCELLED"]);

export const DeliveryRow = z.object({
  id: Id, deliveryNumber: z.string(), status: DStatus, attemptsUsed: z.number().int(), attemptLimit: z.number().int(), reviewRequired: z.boolean(), reviewNote: z.string().nullish(),
  createdAt: z.string(), closedAt: z.string().nullish(), deliveredAt: z.string().nullish(), invoiceId: Id.nullish(), invoiceNumber: z.string().nullish(), invoiceSource: z.string().nullish(), orderId: Id.nullish(),
  customerId: Id, shopName: z.string(), ownerName: z.string().nullish(), phone: z.string().nullish(), address: z.string().nullish(),
  dispatchId: Id.nullish(), dispatchInvoiceId: Id.nullish(), dispatchNumber: z.string().nullish(), dispatchDate: z.string().nullish(), vehicleId: Id.nullish(), registrationNumber: z.string().nullish(),
  salesmanId: Id.nullish(), salesmanName: z.string().nullish(), totalPieces: z.number().int(), deliveredPieces: z.number().int(), totalCases: z.number().int().optional(), totalLoosePieces: z.number().int().optional(), deliveredCases: z.number().int().optional(), deliveredLoosePieces: z.number().int().optional(), returnedPieces: z.number().int(), outstandingPieces: z.number().int(), closedUndeliveredPieces: z.number().int().optional(), closureKind: z.string().nullish(), fulfilmentBlocked: z.boolean().optional(), orderStatus: z.string().nullish(),
  previousDeliveryId: Id.nullish(), previousDeliveryNumber: z.string().nullish(), nextDeliveryId: Id.nullish(),
  reminderStatus: z.string().nullish(), reminderCount: z.number().int().nullish(),
  invoiceDate: z.string().nullish(), invoiceTotal: z.string().nullish(), paymentStatus: z.string().nullish(), collectedPending: z.string().nullish(), paidTotal: z.string().nullish(),
});
export type DeliveryRow = z.infer<typeof DeliveryRow>;
export const DeliveryList = z.object({ items: z.array(DeliveryRow), total: z.number().int() });
export const DeliveryCounts = z.object({ active: z.number().int(), review: z.number().int(), delivered: z.number().int(), total: z.number().int(), remindersOpen: z.number().int() });

export const DItemRow = z.object({ id: Id, productId: Id, name: z.string(), code: z.string().nullish(), quantityPieces: z.number().int(), deliveredQuantityPieces: z.number().int(), returnedQuantityPieces: z.number().int(),
  piecesPerCase: z.number().int().nullish(), outstandingPieces: z.number().int(), closedUndeliveredQuantityPieces: z.number().int().optional(), deliverablePieces: z.number().int().nullish(), unitPrice: z.string().nullish(), lineTotal: z.string().nullish() });
export const Attempt = z.object({ id: Id, attemptNo: z.number().int(), outcome: z.enum(["DELIVERED", "PARTIAL", "FAILED"]), reason: z.string().nullish(), recordedAt: z.string(), dispatchNumber: z.string().nullish(),
  recordedByName: z.string().nullish(), lines: z.array(z.object({ itemId: Id, deliveredPieces: z.number().int(), returnedPieces: z.number().int(), stockPosted: z.boolean() })) });
export const DEvent = z.object({ event: z.string(), fromStatus: z.string().nullish(), toStatus: z.string().nullish(), note: z.string().nullish(), createdAt: z.string(), byName: z.string().nullish() });
export const Reminder = z.object({ sequence: z.number().int(), reminderType: z.string(), status: z.string(), sentAt: z.string().nullish(), acknowledgedAt: z.string().nullish(), acknowledgedByName: z.string().nullish() });
export const Collection = z.object({ invoiceTotal: z.string(), paidTotal: z.string(), pendingTotal: z.string(), invoiceRemaining: z.string(), paymentStatus: z.string(), customerOutstanding: z.string(), position: z.object({ awaitingOffice: z.string() }).passthrough().optional(),
  payments: z.array(z.object({ id: Id, amount: z.string(), method: z.string(), status: z.string(), reference: z.string().nullish(), collectedByName: z.string().nullish(), recordedAt: z.string().nullish() })) });
export type Collection = z.infer<typeof Collection>;
export const PAY_STATUS_LABEL: Record<string, string> = { PAID: "Paid", PARTIALLY_PAID: "Partly paid", UNPAID: "Unpaid" };
export const PAY_METHOD_LABEL: Record<string, string> = { CASH: "Cash", UPI: "UPI", BANK_TRANSFER: "Bank transfer" };
export const COLLECTION_STATUS_LABEL: Record<string, string> = { PENDING: "Awaiting verification", CONFIRMED: "Verified", REJECTED: "Rejected", REVERSED: "Reversed" };
export const DeliveryDetail = DeliveryRow.extend({ collection: Collection.nullish(), items: z.array(DItemRow), attempts: z.array(Attempt), events: z.array(DEvent), reminders: z.array(Reminder) });
export type DeliveryDetail = z.infer<typeof DeliveryDetail>;

export const OrderReminder = z.object({ orderId: Id, orderNumber: z.string(), orderStatus: z.string(), orderDate: z.string(), shopName: z.string(), sequence: z.number().int(), status: z.string(), sentAt: z.string().nullish(), acknowledgedAt: z.string().nullish() });
export const OrderReminderList = z.object({ items: z.array(OrderReminder), total: z.number().int() });
export type OrderReminder = z.infer<typeof OrderReminder>;

export const STATUS_LABEL: Record<string, string> = { PENDING: "Pending", SCHEDULED: "Scheduled", OUT_FOR_DELIVERY: "Out for delivery", DELIVERED: "Delivered", PARTIALLY_DELIVERED: "Partly delivered", FAILED: "Failed attempt", CANCELLED: "Cancelled" };
export const STATUS_TONE: Record<string, "" | "success" | "warn" | "danger" | "info"> = { PENDING: "warn", SCHEDULED: "info", OUT_FOR_DELIVERY: "info", DELIVERED: "success", PARTIALLY_DELIVERED: "warn", FAILED: "danger", CANCELLED: "" };
export const OUTCOME_LABEL: Record<string, string> = { DELIVERED: "Delivered in full", PARTIAL: "Partly delivered", FAILED: "Not delivered" };
export const EVENT_LABEL: Record<string, string> = { CREATED: "Created", ASSIGNED: "Assigned to the dispatch", REASSIGNED: "Put on a new dispatch", ATTEMPT: "Attempt recorded", REVIEW_REQUIRED: "Needs office review",
  REVIEW_RETRY: "Review: another attempt allowed", REVIEW_CLOSED: "Review: closed", DISPATCH_RELEASED: "Taken off the dispatch", CANCELLED: "Cancelled", REMINDER_ACK: "Reminder acknowledged", REDELIVERY_CREATED: "New delivery after the earlier one was closed" };
export const REMINDER_LABEL: Record<string, string> = { SENT: "Reminder sent", ACKNOWLEDGED: "Acknowledged", STOPPED: "Stopped", SCHEDULED: "Scheduled" };
