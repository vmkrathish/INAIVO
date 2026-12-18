import { useRef } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { Badge } from "../../components/ui.tsx";
import { money } from "../../lib/format.ts";

/** One cache root for orders, sales, returns and closings. Any change here also refreshes inventory (reservations and deductions change stock numbers everywhere). */
export const ORD = "orders";
export const live = { refetchInterval: 30_000, refetchOnWindowFocus: true, staleTime: 5_000 } as const;

export function useOrdersRefresh() {
  const qc = useQueryClient();
  return () => { for (const k of [ORD, "inventory", "approvals", "dashboard", "products"]) qc.invalidateQueries({ queryKey: [k] }); };
}

/** A fresh key per intended action, reused on retries of that same action so the server can never repeat it. */
export const newKey = () => (typeof crypto !== "undefined" && "randomUUID" in crypto ? crypto.randomUUID() : `${Date.now()}-${Math.random().toString(16).slice(2)}-${Math.random().toString(16).slice(2)}`);
export function useActionKey() {
  const ref = useRef<string | null>(null);
  return { get: () => (ref.current ??= newKey()), reset: () => { ref.current = null; } };
}
export const idem = (key: string) => ({ "Idempotency-Key": key });

/** Display only: a 4-decimal unit price (4.1667) is rounded half-up to paise for display, never truncated. Exact amounts come from the server. */
export function rupees(v: string | number | null | undefined): string {
  if (v === null || v === undefined) return "—";
  const m = /^(-?)(\d+)(?:\.(\d+))?$/.exec(String(v).trim());
  if (!m) return money(String(v));
  const frac = (m[3] ?? "").padEnd(3, "0");
  let paise = BigInt(m[2]!) * 100n + BigInt(frac.slice(0, 2));
  if (frac[2]! >= "5") paise += 1n;
  const s = paise.toString().padStart(3, "0");
  return money(`${m[1]}${s.slice(0, -2)}.${s.slice(-2)}`);
}

const TONE: Record<string, ["" | "success" | "warn" | "danger" | "info", string]> = {
  SUBMITTED: ["warn", "Waiting for the agency"], CONFIRMED: ["info", "Confirmed"], INVOICED: ["info", "Invoiced"], PARTIALLY_DELIVERED: ["warn", "Partly delivered"], DELIVERED: ["success", "Delivered"], CANCELLED: ["danger", "Cancelled"],
  REQUESTED: ["warn", "Requested"], APPROVED: ["info", "Approved"], REJECTED: ["danger", "Rejected"], COMPLETED: ["success", "Completed"],
  AWAITING_REVIEW: ["warn", "Waiting for the office"], SENT_BACK: ["danger", "Sent back"], AWAITING_ADMIN: ["info", "Waiting for administrator"], CLOSED: ["success", "Closed"],
  ACTIVE: ["info", "Reserved"], CONSUMED: ["success", "Delivered"], RELEASED: ["", "Released"],
};
/** The four separate progress states of an order. Payment is derived by the server from the invoice and the ledger's CONFIRMED allocations; it is never folded into the order status. */
const PAYMENT: Record<string, ["" | "success" | "warn" | "danger" | "info", string]> = {
  NOT_INVOICED: ["", "Not invoiced"], UNPAID: ["warn", "Unpaid"], PARTIALLY_PAID: ["info", "Partly paid"], PAID: ["success", "Paid"], PENDING_VERIFICATION: ["info", "Payment awaiting verification"],
};
export const PaymentBadge = ({ status }: { status?: string | null }) => { if (!status) return null; const [tone, label] = PAYMENT[status] ?? ["", status]; return <Badge tone={tone}>{label}</Badge>; };
export const StateBadge = ({ status }: { status: string }) => { const [tone, label] = TONE[status] ?? ["", status]; return <Badge tone={tone}>{label}</Badge>; };
export const OUTCOME_LABEL: Record<string, string> = { RESTOCK: "Good: back in stock", DAMAGED: "Damaged: not for sale", REJECTED: "Rejected", PENDING_INSPECTION: "Needs inspection" };
