import { useQuery, useQueryClient } from "@tanstack/react-query";
import { z } from "zod";
import { api } from "../../lib/api.ts";
import { Badge } from "../../components/ui.tsx";

/** True once the server's database has migration 0059 (alternate phone, district, state, edit while pending, return for correction). Until then those are hidden, never sent. */
export function useCustomerRequestDetails(): boolean {
  const q = useQuery({ queryKey: ["capabilities", "customer-requests"], queryFn: () => api("/capabilities", {}, z.object({ customerRequestDetails: z.boolean().optional() }).passthrough()), staleTime: 60_000 });
  return q.data?.customerRequestDetails === true;
}

/** One cache root for both request kinds. Any change also refreshes counts, stock and the dashboards. */
export const REQ = "requests";
export function useRequestsRefresh() {
  const qc = useQueryClient();
  return () => { for (const k of [REQ, "request-counts", "inventory", "orders", "dashboard", "users"]) qc.invalidateQueries({ queryKey: [k] }); };
}
export const live = { refetchInterval: 30_000, refetchOnWindowFocus: true, staleTime: 5_000 } as const;

const TONE: Record<string, ["" | "success" | "warn" | "danger" | "info", string]> = {
  DRAFT: ["", "Draft"], SUBMITTED: ["warn", "Waiting for review"], APPROVED: ["info", "Approved"], REJECTED: ["danger", "Rejected"], CANCELLED: ["", "Cancelled"], FULFILLED: ["success", "Billed"],
  PENDING: ["warn", "Pending approval"], RETURNED: ["info", "Returned for correction"],
};
export const RequestBadge = ({ status }: { status: string }) => { const [tone, label] = TONE[status] ?? ["", status]; return <Badge tone={tone}>{label}</Badge>; };

export const EVENT_LABEL: Record<string, string> = {
  CREATED: "Draft created", EDITED: "Edited", RETURNED: "Returned for correction", RESUBMITTED: "Corrected and sent again", SUBMITTED: "Submitted for review", APPROVED: "Approved", REJECTED: "Rejected", CANCELLED: "Cancelled", FULFILLED: "Billed and stock deducted",
};
export const eventLabel = (e: string) => EVENT_LABEL[e] ?? e.replace(/_/g, " ").toLowerCase().replace(/^\w/, c => c.toUpperCase());
