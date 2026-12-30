import { z } from "zod";

const Id = z.string();
export const PAY_STATUS = z.enum(["PENDING", "CONFIRMED", "REJECTED", "REVERSED", "CANCELLED", "FAILED"]);
export const STAGE = z.enum(["NOT_SUBMITTED", "AWAITING_VERIFICATION", "FLAGGED", "CONFIRMED", "REJECTED", "REVERSED", "CANCELLED", "FAILED"]);

/** One payment as the signed-in role may see it. A customer never receives the staff-only fields, a salesman never receives the verifier. */
export const PaymentRow = z.object({
  id: Id, paymentReference: z.string(), status: PAY_STATUS, stage: STAGE.optional(), method: z.string(), amount: z.string(), reference: z.string().nullish(),
  receivedAt: z.string(), submittedAt: z.string().nullish(), customerId: Id, shopName: z.string(), ownerName: z.string().nullish(), invoiceId: Id.nullish(), invoiceNumber: z.string().nullish(),
  collectorId: Id.nullish(), collectorName: z.string().nullish(), collectorRole: z.string().nullish(), verifierName: z.string().nullish(), verifiedAt: z.string().nullish(),
  rejectedAt: z.string().nullish(), rejectedByName: z.string().nullish(), reviewNote: z.string().nullish(), flagReason: z.string().nullish(), flaggedAt: z.string().nullish(),
  reversedAt: z.string().nullish(), reversedByName: z.string().nullish(), openReversalId: Id.nullish(), openReversalReason: z.string().nullish(),
});
export type PaymentRow = z.infer<typeof PaymentRow>;

export const PaymentList = z.object({ items: z.array(PaymentRow), total: z.number().int() });
export const Allocation = z.object({ invoiceId: Id, invoiceNumber: z.string().nullish(), amount: z.string() });
export const PayEvent = z.object({ event: z.string(), note: z.string().nullish(), createdAt: z.string(), actorName: z.string().nullish() });
export const Reversal = z.object({ id: Id, status: z.enum(["REQUESTED", "EXECUTED", "DECLINED"]), reason: z.string(), requestedAt: z.string(), decidedAt: z.string().nullish(), decisionNote: z.string().nullish(),
  requestedByName: z.string().nullish(), decidedByName: z.string().nullish() });
export const PaymentDetail = PaymentRow.extend({ allocations: z.array(Allocation), events: z.array(PayEvent).optional(), reversals: z.array(Reversal).optional() });
export type PaymentDetail = z.infer<typeof PaymentDetail>;

export const PaymentCounts = z.object({ awaitingVerification: z.number().int(), notSubmitted: z.number().int(), flagged: z.number().int(), openReversalRequests: z.number().int() });
export const ReversalRow = z.object({ id: Id, paymentId: Id, status: z.enum(["REQUESTED", "EXECUTED", "DECLINED"]), reason: z.string(), requestedAt: z.string(), decidedAt: z.string().nullish(),
  decisionNote: z.string().nullish(), requestedByName: z.string().nullish(), decidedByName: z.string().nullish(), paymentReference: z.string(), amount: z.string(), method: z.string(),
  paymentStatus: PAY_STATUS, shopName: z.string(), invoiceNumber: z.string().nullish() });
export const ReversalList = z.object({ items: z.array(ReversalRow), total: z.number().int() });

export const METHOD_LABEL: Record<string, string> = { RETURN_CREDIT: "Return credit", CASH: "Cash", UPI: "UPI", BANK_TRANSFER: "Bank transfer", OTHER: "Other" };
/** What every screen shows for a payment: the stage when there is one (a pending collection is "Awaiting verification", "Not submitted" or "Flagged"), else the status. */
export const STATE_LABEL: Record<string, string> = { NOT_SUBMITTED: "Pending · not submitted", AWAITING_VERIFICATION: "Pending verification", FLAGGED: "Flagged", PENDING: "Pending", CONFIRMED: "Confirmed",
  REJECTED: "Rejected", REVERSED: "Reversed", CANCELLED: "Cancelled", FAILED: "Failed" };
export const STATE_TONE: Record<string, "" | "success" | "warn" | "danger" | "info"> = { NOT_SUBMITTED: "warn", AWAITING_VERIFICATION: "info", FLAGGED: "danger", PENDING: "warn", CONFIRMED: "success", REJECTED: "danger", REVERSED: "danger", CANCELLED: "", FAILED: "danger" };
export const EVENT_LABEL: Record<string, string> = { RECORDED: "Recorded", SUBMITTED: "Submitted for verification", VERIFIED: "Verified", REJECTED: "Rejected", FLAGGED: "Sent back to the salesman",
  REFERENCE_UPDATED: "Reference updated", REVERSAL_REQUESTED: "Reversal requested", REVERSAL_DECLINED: "Reversal declined", REVERSED: "Reversed", CANCELLED: "Cancelled by the salesman" };
/** Same rule as the database: a UPI transaction reference is 6-40 letters, digits or . _ @ / - and starts with a letter or digit. */
export const validUpiRef = (v: string) => /^[A-Za-z0-9][A-Za-z0-9._@/-]{5,39}$/.test(v.trim());
