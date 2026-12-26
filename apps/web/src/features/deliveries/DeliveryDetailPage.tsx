import { deliveryError } from "./errors.ts";
import { useState } from "react";
import { Link, useParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, formatDateTime, money } from "../../lib/format.ts";
import { Banner, Button, Card, CardHead, ConfirmDialog, ErrorState, errorText, Field, Modal, PageHeader, SelectField, SkeletonRows, useToast } from "../../components/ui.tsx";
import { DeliveryState, DLV, newKey, useDeliveriesRefresh } from "./shared.tsx";
import { COLLECTION_STATUS_LABEL, DeliveryDetail, EVENT_LABEL, PAY_METHOD_LABEL, PAY_STATUS_LABEL, OUTCOME_LABEL, REMINDER_LABEL } from "./types.ts";

type Dlg = "record" | "retry" | "close" | null;
type Outcome = "DELIVERED" | "PARTIAL" | "FAILED";

export function DeliveryDetailPage() {
  const { id = "" } = useParams(), can = useCan(), toast = useToast(), refresh = useDeliveriesRefresh();
  const [dlg, setDlg] = useState<Dlg>(null);
  const q = useQuery({ queryKey: [DLV, "detail", id], queryFn: () => api(`/deliveries/${id}`, {}, DeliveryDetail), refetchInterval: 30_000 });
  const review = useMutation({
    mutationFn: (v: { decision: "RETRY" | "CLOSE"; note: string }) => api(`/deliveries/${id}/review`, { method: "POST", body: JSON.stringify(v) }, DeliveryDetail),
    onSuccess: (_d, v) => { toast.success(v.decision === "RETRY" ? "Another attempt allowed." : "Delivery closed."); setDlg(null); refresh(); }, onError: e => toast.error(errorText(e)),
  });
  const ack = useMutation({ mutationFn: () => api(`/deliveries/${id}/reminders/acknowledge`, { method: "POST" }, DeliveryDetail), onSuccess: () => { toast.success("Reminder acknowledged. The delivery is still pending."); refresh(); }, onError: e => toast.error(errorText(e)) });
  if (q.isLoading) return <SkeletonRows />;
  if (q.isError || !q.data) return <ErrorState error={deliveryError(q.error)} onRetry={() => q.refetch()} />;
  const d = q.data, open = !d.closedAt && !["DELIVERED", "CANCELLED"].includes(d.status);
  const onDispatch = !!d.dispatchInvoiceId && d.status !== "CANCELLED";
  const canRecord = can("delivery:record") && open && !d.reviewRequired && d.attemptsUsed < d.attemptLimit && d.outstandingPieces > 0 && onDispatch;
  const staff = can("delivery:review"), openReminder = d.reminders.some(r => r.status === "SENT");
  return (
    <>
      <PageHeader title={<>{d.deliveryNumber} <DeliveryState status={d.status} review={d.reviewRequired} closed={!!d.closedAt} kind={d.closureKind} /></>} subtitle={`${d.shopName} · ${d.invoiceNumber ?? "no invoice"} · attempt ${Math.min(d.attemptsUsed + (open ? 1 : 0), d.attemptLimit)} of ${d.attemptLimit}`}
        crumbs={[{ to: "/deliveries", label: "Deliveries" }, { label: d.deliveryNumber }]}
        actions={<>
          {canRecord && <Button icon="check" onClick={() => setDlg("record")}>Record outcome</Button>}
          {staff && d.reviewRequired && <Button onClick={() => setDlg("retry")}>Allow another attempt</Button>}
          {staff && d.reviewRequired && <Button variant="danger-outline" onClick={() => setDlg("close")}>Close delivery</Button>}
          {staff && openReminder && <Button variant="secondary" loading={ack.isPending} onClick={() => ack.mutate()}>Acknowledge reminder</Button>}
        </>} />
      {d.reviewRequired && <Banner tone="danger"><b>All {d.attemptLimit} attempts were used.</b> The office must allow another attempt or close this delivery. Nothing more can be recorded until then.</Banner>}
      {open && !d.reviewRequired && !onDispatch && <Banner tone="info">This delivery is waiting for its next dispatch. It can be attempted again once the office puts the invoice on a dispatch.</Banner>}
      {d.closureKind === "CLOSED_UNDELIVERED" && <Banner tone="info"><b>Closed by the office as not delivered:</b> {d.reviewNote}. {d.closedUndeliveredPieces} pcs were never delivered. Nothing is recorded as returned; the goods stay with the agency.</Banner>}
      {open && d.fulfilmentBlocked && <Banner tone="warn"><b>The office has not released this order's stock yet.</b> Delivered quantities can be recorded only after the order is fulfilled. You can still record a failed attempt.</Banner>}
      {d.status === "CANCELLED" && <Banner tone="info">Cancelled. The record is kept for history.</Banner>}
      {d.previousDeliveryId && <Banner tone="info">This is a new delivery for what was not delivered earlier. The earlier record, <Link to={`/deliveries/${d.previousDeliveryId}`}>{d.previousDeliveryNumber ?? "see it"}</Link>, was closed and is kept unchanged.</Banner>}
      {d.nextDeliveryId && <Banner tone="info">A new delivery was created after this one was closed. <Link to={`/deliveries/${d.nextDeliveryId}`}>Open the new delivery</Link>. This record stays as it was.</Banner>}
      <div className="x-grid-2" style={{ display: "grid", gap: 16, gridTemplateColumns: "repeat(auto-fit, minmax(300px, 1fr))" }}>
        <Card><CardHead title="Delivery" /><dl className="x-dl" style={{ margin: 0, padding: 16, display: "grid", gap: 8 }}>
          <Row k="Shop" v={d.shopName} /><Row k="Address" v={d.address ?? "—"} /><Row k="Phone" v={d.phone ?? "—"} />
          <Row k="Invoice" v={d.invoiceId && can("invoice:read") ? <Link to={`/invoices/${d.invoiceId}`}>{d.invoiceNumber}</Link> : d.invoiceNumber ?? "—"} />{d.invoiceDate && <Row k="Invoice date" v={formatDate(d.invoiceDate)} />}
          <Row k="Dispatch" v={d.dispatchId && can("dispatch:read") ? <Link to={`/dispatches/${d.dispatchId}`}>{d.dispatchNumber}</Link> : d.dispatchNumber ?? "Waiting for a dispatch"} />
          <Row k="Vehicle" v={d.registrationNumber ?? "—"} /><Row k="Salesman" v={d.salesmanName ?? "—"} />
        </dl></Card>
        <Card><CardHead title="Progress" /><dl className="x-dl" style={{ margin: 0, padding: 16, display: "grid", gap: 8 }}>
          <Row k="Ordered" v={`${d.totalPieces} pcs`} /><Row k="Delivered" v={`${d.deliveredPieces} pcs`} /><Row k="Returned at the door" v={`${d.returnedPieces} pcs`} />{(d.closedUndeliveredPieces ?? 0) > 0 && <Row k="Closed, not delivered" v={`${d.closedUndeliveredPieces} pcs`} />}<Row k="Still to deliver" v={`${d.outstandingPieces} pcs`} />
          <Row k="Attempts" v={`${d.attemptsUsed} of ${d.attemptLimit}`} />
          {staff && <Row k="Reminders" v={d.reminders.length === 0 ? "None yet" : d.reminders.map(r => `#${r.sequence} ${REMINDER_LABEL[r.status] ?? r.status}`).join(" · ")} />}
        </dl></Card>
      </div>
      {d.collection && <Card><CardHead title="Money" sub="Payment is tracked separately from delivery" /><dl className="x-dl" aria-label="Money" style={{ margin: 0, padding: 16, display: "grid", gap: 8, gridTemplateColumns: "minmax(0, 1fr)" }}>
        <Row k="Invoice amount (this bill)" v={money(d.collection.invoiceTotal)} /><Row k="Paid and verified" v={money(d.collection.paidTotal)} />
        {Number(d.collection.pendingTotal) > 0 && <Row k="Collected, awaiting verification" v={money(d.collection.pendingTotal)} />}
        <Row k="Payment status" v={PAY_STATUS_LABEL[d.collection.paymentStatus] ?? d.collection.paymentStatus} />
        <Row k="Pending on this bill" v={money(d.collection.invoiceRemaining)} />
        <Row k="Previous outstanding" v={money(Math.max(Number(d.collection.customerOutstanding) - Number(d.collection.invoiceRemaining), 0).toFixed(2))} />
        {Number(d.collection.position?.awaitingOffice ?? d.collection.pendingTotal) > 0 && <Row k="Collected, waiting for office" v={`- ${money(d.collection.position?.awaitingOffice ?? d.collection.pendingTotal)}`} />}
        <Row k="Total to collect" v={<strong>{money(Math.max(Number(d.collection.customerOutstanding) - Number(d.collection.position?.awaitingOffice ?? d.collection.pendingTotal), 0).toFixed(2))}</strong>} />
      </dl>
      {d.collection.payments.length > 0 && <div style={{ padding: "0 16px 16px" }}><div className="muted small" style={{ marginBottom: 6 }}>Collections</div><ul style={{ margin: 0, paddingLeft: 18 }}>{d.collection.payments.map(p => <li key={p.id}>{money(p.amount)} · {PAY_METHOD_LABEL[p.method] ?? p.method} · {COLLECTION_STATUS_LABEL[p.status] ?? p.status}{p.reference ? ` · ref ${p.reference}` : ""}{p.collectedByName ? ` · ${p.collectedByName}` : ""}</li>)}</ul></div>}
      </Card>}
      <Card><CardHead title="Items" /><div className="x-table-wrap"><table className="x-table" aria-label="Items"><thead><tr><th>Product</th><th className="num">Ordered</th><th className="num">Unit price</th><th className="num">Line total</th><th className="num">Delivered</th><th className="num">Returned</th><th className="num">Outstanding</th></tr></thead><tbody>
        {d.items.map(i => <tr key={i.id}><td>{i.name}{i.code && <div className="muted small">{i.code}</div>}</td><td className="num">{i.quantityPieces}</td><td className="num">{i.unitPrice ? money(i.unitPrice) : "—"}</td><td className="num">{i.lineTotal ? money(i.lineTotal) : "—"}</td><td className="num">{i.deliveredQuantityPieces}</td><td className="num">{i.returnedQuantityPieces}</td><td className="num">{i.outstandingPieces}</td></tr>)}
      </tbody></table></div></Card>
      <Card><CardHead title="Attempt history" sub="Earlier attempts are never changed" />
        {d.attempts.length === 0 ? <div className="x-card-pad muted">No attempt recorded yet.</div> : <div className="x-card-pad" style={{ display: "grid", gap: 10 }}>
          {d.attempts.map(a => <div key={a.id} className="x-shop-card" data-testid="attempt"><div className="head"><div className="name">Attempt {a.attemptNo} · {OUTCOME_LABEL[a.outcome]}</div><span className="muted small">{formatDateTime(a.recordedAt)}</span></div>
            <div className="small">{a.recordedByName ?? ""}{a.dispatchNumber ? ` · ${a.dispatchNumber}` : ""}{a.reason ? ` · ${a.reason}` : ""}</div>
            {a.lines.length > 0 && <div className="muted small">{a.lines.map(l => `${d.items.find(i => i.id === l.itemId)?.name ?? "Item"}: ${l.deliveredPieces} delivered${l.returnedPieces ? `, ${l.returnedPieces} returned` : ""}`).join(" · ")}</div>}</div>)}
        </div>}</Card>
      {staff && <Card><CardHead title="History" /><ul className="x-card-pad" style={{ margin: 0, paddingLeft: 30 }}>{d.events.map((e, i) => <li key={i}>{EVENT_LABEL[e.event] ?? e.event} · {formatDateTime(e.createdAt)}{e.byName ? ` · ${e.byName}` : ""}{e.note ? ` · ${e.note}` : ""}</li>)}</ul></Card>}
      {dlg === "record" && <RecordDialog d={d} onClose={() => setDlg(null)} onDone={() => { setDlg(null); refresh(); }} />}
      {dlg === "retry" && <ConfirmDialog title="Allow another attempt" confirmLabel="Allow another attempt" reason={{ label: "Note for the record", min: 3 }} busy={review.isPending} onClose={() => setDlg(null)} onConfirm={n => review.mutate({ decision: "RETRY", note: n ?? "" })}>The salesman can try once more. Put the invoice on a dispatch to continue.</ConfirmDialog>}
      {dlg === "close" && <ConfirmDialog title="Close delivery" danger confirmLabel="Close delivery" reason={{ label: "Why is it being closed?", min: 3 }} busy={review.isPending} onClose={() => setDlg(null)} onConfirm={n => review.mutate({ decision: "CLOSE", note: n ?? "" })}>Whatever was not delivered is closed as not delivered. It is not recorded as returned. The invoice and its history are kept.</ConfirmDialog>}
    </>
  );
}

function Row({ k, v }: { k: string; v: React.ReactNode }) {
  return <div style={{ display: "flex", justifyContent: "space-between", gap: 12 }}><dt className="muted">{k}</dt><dd style={{ margin: 0, textAlign: "right" }}>{v}</dd></div>;
}

/** Delivered takes everything outstanding; partly delivered needs a quantity per line and a reason; not delivered needs only a reason. */
function RecordDialog({ d, onClose, onDone }: { d: DeliveryDetail; onClose: () => void; onDone: () => void }) {
  const toast = useToast(), [outcome, setOutcome] = useState<Outcome>("DELIVERED"), [reason, setReason] = useState(""), [key] = useState(newKey);
  const [qty, setQty] = useState<Record<string, { delivered: string; returned: string }>>({});
  const lines = d.items.filter(i => i.outstandingPieces > 0);
  const num = (s?: string) => (s && /^\d+$/.test(s) ? Number(s) : 0);
  const cap = (i: DeliveryDetail["items"][number]) => Math.min(i.outstandingPieces, i.deliverablePieces ?? i.outstandingPieces);
  const released = lines.reduce((n, i) => n + cap(i), 0), allReleased = lines.every(i => cap(i) === i.outstandingPieces);
  const bad = outcome === "PARTIAL" && lines.some(i => num(qty[i.id]?.delivered) + num(qty[i.id]?.returned) > i.outstandingPieces || num(qty[i.id]?.delivered) > cap(i));
  const gated = (outcome === "DELIVERED" && !allReleased) || (outcome === "PARTIAL" && released === 0);
  const any = lines.some(i => num(qty[i.id]?.delivered) > 0);
  const needReason = outcome !== "DELIVERED" && reason.trim().length < 3;
  const save = useMutation({
    mutationFn: () => api(`/deliveries/${d.id}/attempts`, { method: "POST", headers: { "Idempotency-Key": key }, body: JSON.stringify({ outcome, reason: reason.trim() || undefined,
      lines: outcome === "PARTIAL" ? lines.map(i => ({ itemId: i.id, delivered: num(qty[i.id]?.delivered), returned: num(qty[i.id]?.returned) })).filter(l => l.delivered + l.returned > 0) : [] }) }, DeliveryDetail),
    onSuccess: () => { toast.success("Outcome recorded."); onDone(); }, onError: e => toast.error(errorText(e)),
  });
  return (
    <Modal title="Record delivery outcome" onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Close</Button><Button loading={save.isPending} disabled={needReason || bad || gated || (outcome === "PARTIAL" && !any)} onClick={() => save.mutate()}>Record outcome</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>
        <SelectField label="What happened?" value={outcome} onChange={e => setOutcome(e.target.value as Outcome)} options={[{ value: "DELIVERED", label: "Delivered in full" }, { value: "PARTIAL", label: "Partly delivered" }, { value: "FAILED", label: "Not delivered" }]} />
        {outcome === "DELIVERED" && !gated && <p className="muted small" style={{ margin: 0 }}>All {d.outstandingPieces} remaining pieces are marked delivered.</p>}
        {gated && <Banner tone="warn">{released === 0 ? "The office has not released any of this order's stock yet, so nothing can be recorded as delivered. Record a failed attempt, or ask the office to fulfil the order." : `The office has released only ${released} of ${d.outstandingPieces} pieces. Record this as partly delivered, up to what was released.`}</Banner>}
        {outcome === "PARTIAL" && <div style={{ display: "grid", gap: 10 }}>
          <p className="muted small" style={{ margin: 0 }}>Enter the pieces delivered and, if goods came back, the pieces returned. Anything left over stays outstanding for another attempt.</p>
          {lines.map(i => <div key={i.id} style={{ display: "grid", gap: 8, gridTemplateColumns: "1fr 110px 110px", alignItems: "end" }}>
            <div><b>{i.name}</b><div className="muted small">{i.outstandingPieces} pcs outstanding{cap(i) < i.outstandingPieces ? ` · ${cap(i)} released by the office` : ""}</div></div>
            <Field label="Delivered" inputMode="numeric" value={qty[i.id]?.delivered ?? ""} onChange={e => setQty(p => ({ ...p, [i.id]: { delivered: e.target.value, returned: p[i.id]?.returned ?? "" } }))} />
            <Field label="Returned" inputMode="numeric" value={qty[i.id]?.returned ?? ""} onChange={e => setQty(p => ({ ...p, [i.id]: { returned: e.target.value, delivered: p[i.id]?.delivered ?? "" } }))} />
          </div>)}
          {bad && <Banner tone="danger">A line has more than the quantity still to deliver, or more delivered than the office released.</Banner>}
        </div>}
        {outcome !== "DELIVERED" && <Field label="Reason" value={reason} onChange={e => setReason(e.target.value)} maxLength={500} placeholder={outcome === "FAILED" ? "e.g. shop closed, customer refused" : "e.g. customer took less"} error={needReason && reason ? "Enter at least 3 characters" : undefined} />}
      </div>
    </Modal>
  );
}
