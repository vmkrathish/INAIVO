import { useState } from "react";
import { Link, useParams } from "react-router-dom";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, apiBlob } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, formatDateTime } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, CardHead, ConfirmDialog, ErrorState, errorText, PageHeader, SkeletonRows, useToast } from "../../components/ui.tsx";
import { printPdfBlob, saveBlob } from "../invoices/shared.tsx";
import { DELIVERY_LABEL, Dispatch } from "./types.ts";
import { ReportView } from "./ReportView.tsx";
import { STATUS_TONE } from "./DispatchesPage.tsx";
import { CollectionDialog } from "../payments/shared.tsx";
import { money } from "../../lib/format.ts";

/** One row per bill: delivered or not, and how much was taken in cash and UPI. Money is entered once, never again. */
function BillRow({ shop, x, onMoney }: { shop: Dispatch["report"]["shops"][number]; x?: NonNullable<Dispatch["deliveries"]>[number]; onMoney: () => void }) {
  const can = useCan(), status = x?.status ?? "", delivered = status === "DELIVERED";
  const cash = Number(x?.cash ?? 0), upi = Number(x?.upi ?? 0), total = Number(x?.invoiceTotal ?? 0), waiting = Number(x?.waiting ?? 0);
  const paid = waiting > 0 ? "Money entered, waiting for office check" : cash + upi <= 0 ? "Unpaid" : cash + upi >= total ? "Paid" : "Part paid";
  const state = delivered ? "Delivered" : status === "PARTIALLY_DELIVERED" ? "Partly delivered" : status === "FAILED" ? "Not delivered" : "Not delivered yet";
  const taken = [cash > 0 && `Cash ${money(x!.cash!)}`, upi > 0 && `UPI ${money(x!.upi!)}`].filter(Boolean).join(" + ");
  return (
    <div className="x-shop-card" data-testid="bill-row">
      <div className="head"><div className="name"><input type="checkbox" checked={delivered} readOnly aria-label={`${shop.shopName} delivered`} /> <Link to={`/invoices/${shop.invoiceId}`}>{shop.invoiceNumber} · {shop.shopName}</Link></div></div>
      {x && <div className="small">{state} · {paid}{taken ? ` · ${taken}` : ""}</div>}
      <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
        {x?.deliveryId && !delivered && status !== "CANCELLED" && can("delivery:record") && <Link className="x-btn sm" to={`/deliveries/${x.deliveryId}`}>Deliver</Link>}
        {(delivered || status === "PARTIALLY_DELIVERED") && waiting <= 0 && cash + upi < total && can("payment:collect") && <Button sm variant="secondary" onClick={onMoney}>Add money</Button>}
        {waiting > 0 && can("payment:verify") && <Link className="x-btn secondary sm" to="/payments">Check in Payments</Link>}
      </div>
    </div>
  );
}

const NOTE_LABEL: Record<string, string> = { NOT_CONFIGURED: "Not sent – no messaging provider configured", NO_PHONE: "Not sent – no phone number", PENDING: "Queued", SENT: "Sent", FAILED: "Failed" };

export function DispatchDetailPage() {
  const { id = "" } = useParams(), can = useCan(), toast = useToast(), qc = useQueryClient();
  const [cancelling, setCancelling] = useState(false), [completing, setCompleting] = useState(false);
  const q = useQuery({ queryKey: ["dispatch", "one", id], queryFn: () => api(`/dispatches/${id}`, {}, Dispatch) });
  const done = (d: Dispatch) => { qc.setQueryData(["dispatch", "one", id], d); void qc.invalidateQueries({ queryKey: ["dispatch"] }); setCancelling(false); setCompleting(false); };
  const complete = useMutation({ mutationFn: () => api(`/dispatches/${id}/complete`, { method: "POST" }, Dispatch), onSuccess: d => { done(d); toast.success("Dispatch completed"); }, onError: e => toast.error(errorText(e)) });
  const cancel = useMutation({ mutationFn: (reason: string) => api(`/dispatches/${id}/cancel`, { method: "POST", body: JSON.stringify({ reason }) }, Dispatch), onSuccess: d => { done(d); toast.success("Dispatch cancelled; the invoices can be dispatched again"); }, onError: e => toast.error(errorText(e)) });
  const sheet = async (mode: "print" | "download") => {
    const blob = await apiBlob(`/dispatches/${id}/sheet${mode === "download" ? "?download=true" : ""}`);
    if (!blob) { toast.error("The sheet could not be prepared. Please try again."); return; }
    if (mode === "download") saveBlob(blob, `${q.data?.dispatchNumber ?? "dispatch"}.pdf`); else await printPdfBlob(blob);
  };
  const [moneyFor, setMoneyFor] = useState<string | null>(null);
  if (q.isLoading) return <SkeletonRows onRetry={() => q.refetch()} />;
  if (q.isError || !q.data) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const d = q.data, live = d.status === "OUT_FOR_DELIVERY";
  return (
    <>
      <PageHeader title={`Dispatch ${d.dispatchNumber}`} crumbs={[{ to: "/dispatches", label: "Route dispatches" }, { label: d.dispatchNumber }]}
        subtitle={<><Badge tone={STATUS_TONE[d.status] as "success"}>{DELIVERY_LABEL[d.status]}</Badge> · {formatDate(d.dispatchDate)} · {d.registrationNumber} ({d.vehicleName}) · Salesman {d.salesmanName ?? "—"}</>}
        actions={<span style={{ display: "inline-flex", gap: 8, flexWrap: "wrap" }}>
          <Button variant="secondary" onClick={() => void sheet("print")}>Print sheet</Button><Button variant="secondary" onClick={() => void sheet("download")}>Download PDF</Button>
          {live && can("dispatch:manage") && <Button onClick={() => setCompleting(true)}>Complete dispatch</Button>}
          {live && can("dispatch:cancel") && <Button variant="danger" onClick={() => setCancelling(true)}>Cancel dispatch</Button>}</span>} />
      {d.status === "CANCELLED" && <Banner tone="warn">Cancelled: {d.cancelReason}. The invoices were released and can be dispatched again.</Banner>}
      {d.warnings.map(w => <Banner key={w} tone="warn">{w}</Banner>)}
      <Card><CardHead title="Routes" /><div className="x-card-pad">{d.routes.map(r => r.routeName).join(", ") || "No route recorded on the invoices"}{d.notes ? <div className="muted small" style={{ marginTop: 6 }}>Note: {d.notes}</div> : null}</div></Card>
      <ReportView report={d.report} />
      {d.deliveries && <Card><CardHead title="Bills in this dispatch" sub="Deliver each bill and enter the money received" />
        <div className="x-card-pad" style={{ display: "grid", gap: 10 }}>{d.report.shops.map(s => <BillRow key={s.invoiceId} shop={s} x={d.deliveries!.find(v => v.invoiceId === s.invoiceId)} onMoney={() => setMoneyFor(s.invoiceId)} />)}</div></Card>}
      {moneyFor && <CollectionDialog invoiceId={moneyFor} onClose={() => setMoneyFor(null)} onDone={() => { setMoneyFor(null); void q.refetch(); }} />}
      <Card><CardHead title="Original invoices" sub="Each stays a separate legal document" />
        <div className="x-card-pad" style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>{d.report.shops.map(s => <Link key={s.invoiceId} className="x-btn secondary sm" to={`/invoices/${s.invoiceId}`}>{s.invoiceNumber} · {s.shopName} · {DELIVERY_LABEL[s.deliveryStatus ?? ""] ?? s.deliveryStatus}</Link>)}
          {can("delivery:read") && d.report.shops.filter(s => s.delivery).map(s => <Link key={`dl-${s.invoiceId}`} className="x-btn sm" to={`/deliveries/${s.delivery!.id}`}>{s.delivery!.deliveryNumber} · {s.shopName} · attempts {s.delivery!.attemptsUsed}/{s.delivery!.attemptLimit}{s.delivery!.reviewRequired ? " · needs review" : ""}</Link>)}</div></Card>
      {can("dispatch:manage") && (
        <Card><CardHead title="Customer notifications" sub="One personal message per shop; nobody receives another shop's details" />
          <div className="x-card-pad" style={{ display: "grid", gap: 10 }}>
            {d.notifications.some(n => n.status === "NOT_CONFIGURED") && <Banner tone="warn">No SMS / WhatsApp provider is configured, so these messages are saved and ready but have not been sent.</Banner>}
            {d.notifications.map(n => (
              <div key={n.id} className="x-shop-card" data-testid="notification"><div className="head"><div className="name">{n.shopName}</div><Badge tone={n.status === "SENT" ? "success" : n.status === "FAILED" ? "danger" : "warn"}>{NOTE_LABEL[n.status] ?? n.status}</Badge></div>
                <div className="small" style={{ overflowWrap: "anywhere" }}>{n.message}</div><div className="muted small">{n.recipientPhone ?? "No phone number"}</div></div>))}
          </div></Card>)}
      <Card><CardHead title="History" /><ul className="x-card-pad" style={{ margin: 0, paddingLeft: 30 }}>{d.events.map((e, i) => <li key={i}>{DELIVERY_LABEL[e.event] ?? e.event.charAt(0) + e.event.slice(1).toLowerCase()} · {formatDateTime(e.createdAt)}{e.byName ? ` · ${e.byName}` : ""}{e.note ? ` · ${e.note}` : ""}</li>)}</ul></Card>
      {completing && <ConfirmDialog title="Complete dispatch" confirmLabel="Complete dispatch" busy={complete.isPending} onClose={() => setCompleting(false)} onConfirm={() => complete.mutate()}>Every stop needs a delivery outcome first. Stops that were only partly delivered or failed stay open for another attempt. This does not change the invoices, payments or stock.</ConfirmDialog>}
      {cancelling && <ConfirmDialog title="Cancel dispatch" danger confirmLabel="Cancel dispatch" reason={{ label: "Reason for cancelling", min: 3 }} busy={cancel.isPending} onClose={() => setCancelling(false)} onConfirm={r => cancel.mutate(r ?? "")}>The invoices are released and can be dispatched again. Notifications already recorded stay in the history.</ConfirmDialog>}
    </>
  );
}
