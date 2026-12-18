import { useState } from "react";
import { Link } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { DiscountDecisionResult, DiscountRequestRow, OrderFlow } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, EmptyState, ErrorState, errorText, PageHeader, Segmented, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { live, ORD, rupees, useOrdersRefresh } from "./shared.tsx";

type Tab = "PENDING" | "APPROVED" | "REJECTED" | "SUPERSEDED";
const TABS: { value: Tab; label: string }[] = [{ value: "PENDING", label: "Waiting" }, { value: "APPROVED", label: "Approved" }, { value: "REJECTED", label: "Rejected" }, { value: "SUPERSEDED", label: "Closed" }];
const TONE: Record<string, "" | "success" | "warn" | "danger" | "info"> = { PENDING: "warn", APPROVED: "success", REJECTED: "danger", SUPERSEDED: "" };
const LABEL: Record<string, string> = { PENDING: "Waiting", APPROVED: "Approved", REJECTED: "Rejected", SUPERSEDED: "Closed" };

/** One request. Only a waiting request has controls; rejecting needs a reason. Nothing is calculated here: the amount is the server's. */
function RequestCard({ r }: { r: DiscountRequestRow }) {
  const toast = useToast(), refresh = useOrdersRefresh();
  const [note, setNote] = useState(""), [err, setErr] = useState("");
  const decide = useMutation({
    mutationFn: (approve: boolean) => api(`/orders/discount-requests/${r.id}/decide`, { method: "POST", body: JSON.stringify({ approve, ...(note.trim() ? { note: note.trim() } : {}) }) }, DiscountDecisionResult),
    onSuccess: (d) => { refresh(); setErr(""); if (d.result === "STALE") toast.error("The order changed after this request, so it was closed. Ask for the discount again."); else toast.success(d.result === "APPROVED" ? "Discount approved." : "Discount request rejected."); },
    onError: e => { refresh(); setErr(errorText(e)); },
  });
  const what = r.discountType === "PERCENT" ? `${Number(r.discountValue)}%` : "Fixed amount";
  return (
    <Card>
      <div style={{ padding: 16, display: "grid", gap: 8 }} data-testid={`request-${r.id}`}>
        <div style={{ display: "flex", gap: 10, flexWrap: "wrap", alignItems: "center" }}>
          <Link to={`/orders/${r.orderId}`}><b>{r.orderNumber}</b></Link><Badge tone={TONE[r.status] ?? ""}>{LABEL[r.status] ?? r.status}</Badge>
          <span className="muted small" style={{ marginLeft: "auto" }}>{formatDateTime(r.createdAt)}</span>
        </div>
        <div>{what} · <b>{rupees(r.requestedAmount)}</b> off the bill{r.requestedByName ? <span className="muted"> · asked by {r.requestedByName}</span> : null}</div>
        {r.reason && <div className="muted">“{r.reason}”</div>}
        {r.status !== "PENDING" && (r.decisionNote || r.decidedAt) && <div className="muted small">{r.decisionNote ? `Note: ${r.decisionNote}` : "No note."}{r.decidedAt ? ` · ${formatDateTime(r.decidedAt)}` : ""}{r.status === "APPROVED" && r.appliedAmount != null ? ` · applied ${rupees(r.appliedAmount)}` : ""}</div>}
        {r.status === "PENDING" && (<>
          <TextareaField label="Note (required to reject)" value={note} maxLength={300} onChange={e => setNote(e.target.value)} />
          <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
            <Button icon="check" loading={decide.isPending} onClick={() => decide.mutate(true)}>Approve discount</Button>
            <Button variant="danger-outline" disabled={decide.isPending || note.trim().length < 3} onClick={() => decide.mutate(false)}>Reject discount</Button>
          </div>
          {err && <small className="x-err" role="alert">{err}</small>}
        </>)}
      </div>
    </Card>
  );
}

/** Administrator queue of office discount requests (the same API the order screen uses). The route is guarded by discount:approve; the server enforces it again. */
export function DiscountRequestsPage() {
  const [tab, setTab] = useState<Tab>("PENDING");
  const flow = useQuery({ queryKey: [ORD, "flow"], queryFn: () => api("/orders/flow", {}, OrderFlow), staleTime: 60_000 });
  const on = flow.data?.enabled === true;
  const q = useQuery({ queryKey: [ORD, "discount-requests", tab], queryFn: () => api(`/orders/discount-requests?status=${tab}`, {}, z.array(DiscountRequestRow)), enabled: on, ...live });
  const rows = q.data ?? [];
  return (
    <>
      <PageHeader title="Discount Requests" subtitle="Office staff ask for a discount on an order. Nothing changes on the bill until you decide." />
      {flow.isLoading ? <SkeletonRows onRetry={() => flow.refetch()} /> : flow.isError ? <ErrorState error={flow.error} onRetry={() => flow.refetch()} /> : !on ? (
        <EmptyState icon="tag" title="Not switched on yet">Order preparation is off, so there are no discount requests to review.</EmptyState>
      ) : (
        <div style={{ display: "grid", gap: 12 }}>
          <div className="x-toolbar"><Segmented value={tab} onChange={setTab} options={TABS} /></div>
          {tab === "PENDING" && rows.length > 0 && <Banner tone="info">{rows.length} waiting for your decision.</Banner>}
          {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} />
            : rows.length === 0 ? <EmptyState icon="tag" title={tab === "PENDING" ? "Nothing is waiting" : "Nothing here"}>{tab === "PENDING" ? "New requests from office staff appear here." : "Requests with this outcome appear here."}</EmptyState>
            : rows.map(r => <RequestCard key={`${r.id}:${r.status}`} r={r} />)}
        </div>)}
    </>
  );
}
