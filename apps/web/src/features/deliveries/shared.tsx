import { useQueryClient } from "@tanstack/react-query";
import { Badge } from "../../components/ui.tsx";
import { STATUS_LABEL, STATUS_TONE } from "./types.ts";

export const DLV = "deliveries";
export function useDeliveriesRefresh() {
  const qc = useQueryClient();
  return () => { void qc.invalidateQueries({ queryKey: [DLV] }); void qc.invalidateQueries({ queryKey: ["dispatch"] }); };
}
/** The state is always written out; review is a separate, explicit badge so it is never mistaken for "failed" or "delivered". */
export function DeliveryState({ status, review, closed, kind }: { status: string; review?: boolean; closed?: boolean; kind?: string | null }) {
  return <span style={{ display: "inline-flex", gap: 6, flexWrap: "wrap" }}>
    <Badge tone={STATUS_TONE[status] ?? ""}>{STATUS_LABEL[status] ?? status}</Badge>
    {review && <Badge tone="danger">Needs review</Badge>}
    {closed && kind === "CLOSED_UNDELIVERED" && <Badge tone="">Closed - not delivered</Badge>}
    {closed && kind === "RETURNED_AT_DOOR" && <Badge tone="">Returned at the door</Badge>}
    {closed && !kind && status === "FAILED" && <Badge tone="">Closed</Badge>}
  </span>;
}
export const newKey = () => `dlv-${crypto.randomUUID()}`;
