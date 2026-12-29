import { mixedText, mixedSplit, describe } from "../../lib/qty.ts";
import { deliveryError } from "./errors.ts";
import { useState } from "react";
import { z } from "zod";
import { usePaymentRules } from "../payments/money.tsx";
import { validUpiRef } from "../payments/types.ts";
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
type Method = "CASH" | "UPI" | "BANK_TRANSFER";
/** Rupees as whole paise, so a typed amount is compared exactly. */
const paise = (t?: string | null) => { const m = /^(\d{1,8})(?:\.(\d{1,2}))?$/.exec((t ?? "").trim()); return m ? Number(m[1]) * 100 + Number((m[2] ?? "").padEnd(2, "0")) : null; };
const rupees = (v: number) => money((v / 100).toFixed(2));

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
          <Row k="Ordered" v={mixedText(d.totalCases, d.totalLoosePieces, d.totalPieces)} /><Row k="Delivered" v={mixedText(d.deliveredCases, d.deliveredLoosePieces, d.deliveredPieces)} /><Row k="Returned at the door" v={ofItems(d, i => i.returnedQuantityPieces, d.returnedPieces)} />{(d.closedUndeliveredPieces ?? 0) > 0 && <Row k="Closed, not delivered" v={ofItems(d, i => i.closedUndeliveredQuantityPieces ?? 0, d.closedUndeliveredPieces ?? 0)} />}<Row k="Still to deliver" v={ofItems(d, i => i.outstandingPieces, d.outstandingPieces)} />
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
        {d.items.map(i => <tr key={i.id}><td>{i.name}{i.code && <div className="muted small">{i.code}</div>}</td><td className="num">{describe(i.quantityPieces, i.piecesPerCase)}</td><td className="num">{i.unitPrice ? money(i.unitPrice) : "—"}</td><td className="num">{i.lineTotal ? money(i.lineTotal) : "—"}</td><td className="num">{describe(i.deliveredQuantityPieces, i.piecesPerCase)}</td><td className="num">{describe(i.returnedQuantityPieces, i.piecesPerCase)}</td><td className="num">{describe(i.outstandingPieces, i.piecesPerCase)}</td></tr>)}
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

/** A header figure, cases first. The case split comes from the lines, each by its own case size; the total is the server's. */
function ofItems(d: DeliveryDetail, pick: (i: DeliveryDetail["items"][number]) => number, total: number) {
  const s = mixedSplit(d.items.map(i => [pick(i), i.piecesPerCase] as const));
  return s.total === total ? mixedText(s.cases, s.loose, total) : mixedText(0, 0, total);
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
  // Money: only the person who may collect it, only for a full delivery, and only if nothing was entered before.
  const can = useCan(), rules = usePaymentRules(), col = d.collection;
  const collects = outcome === "DELIVERED" && can("payment:collect") && !!col && (paise(col.pendingTotal) ?? 0) <= 0;
  const [amount, setAmount] = useState(""), [method, setMethod] = useState<Method>("CASH"), [ref, setRef] = useState(""), [asking, setAsking] = useState(false);
  const paid = paise(amount || "0") ?? -1, amountBad = collects && paid < 0;
  const needRef = method === "UPI" && rules.upiReference;
  const refMissing = collects && paid > 0 && needRef && !validUpiRef(ref);
  const pos = (col?.position ?? null) as null | { thisBillDue?: string; olderDue?: string; awaitingOffice?: string; credit?: string };
  const split = () => {
    const owed = paise(col?.customerOutstanding) ?? 0, billDue = paise(pos?.thisBillDue ?? col?.invoiceRemaining) ?? 0, thisDue = !pos && owed < billDue ? owed : billDue;
    const older = pos ? paise(pos.olderDue) ?? 0 : Math.max(owed - thisDue, 0), a = Math.min(paid, thisDue), b = Math.min(paid - a, older), extra = paid - a - b;
    return [`${rupees(a)} to this bill`, b > 0 && `${rupees(b)} to old bills`, extra > 0 && `${rupees(extra)} extra: kept as credit for the next bill`].filter(Boolean).join(" · ");
  };
  const position = pos ? [(paise(pos.olderDue) ?? 0) > 0 && `Old bills pending ${rupees(paise(pos.olderDue)!)}`, (paise(pos.awaitingOffice) ?? 0) > 0 && `${rupees(paise(pos.awaitingOffice)!)} already waiting for the office`, (paise(pos.credit) ?? 0) > 0 && `Shop has ${rupees(paise(pos.credit)!)} credit`].filter(Boolean).join(" · ") : "";
  const complete = useMutation({
    mutationFn: () => api(`/deliveries/${d.id}/complete`, { method: "POST", headers: { "Idempotency-Key": key }, body: JSON.stringify({ amount: (Math.max(paid, 0) / 100).toFixed(2),
      method: paid > 0 ? method : undefined, reference: paid > 0 && (method === "BANK_TRANSFER" || needRef) && ref.trim() ? ref.trim() : undefined }) }, z.unknown()),
    onSuccess: () => { toast.success(paid > 0 ? (rules.officeVerifies ? `Delivery recorded. ${rupees(paid)} sent to the office to verify.` : `Delivery recorded. ${rupees(paid)} received.`) : "Delivery recorded."); onDone(); }, onError: e => toast.error(errorText(e)),
  });
  const submit = () => { if (!collects) return save.mutate(); if (paid > 0 && !asking) return setAsking(true); complete.mutate(); };
  const save = useMutation({
    mutationFn: () => api(`/deliveries/${d.id}/attempts`, { method: "POST", headers: { "Idempotency-Key": key }, body: JSON.stringify({ outcome, reason: reason.trim() || undefined,
      lines: outcome === "PARTIAL" ? lines.map(i => ({ itemId: i.id, delivered: num(qty[i.id]?.delivered), returned: num(qty[i.id]?.returned) })).filter(l => l.delivered + l.returned > 0) : [] }) }, DeliveryDetail),
    onSuccess: () => { toast.success("Outcome recorded."); onDone(); }, onError: e => toast.error(errorText(e)),
  });
  return (
    <Modal title="Record delivery outcome" onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Close</Button>{collects && asking && <Button variant="secondary" onClick={() => setAsking(false)}>Change</Button>}<Button loading={save.isPending || complete.isPending} disabled={needReason || bad || gated || amountBad || refMissing || (outcome === "PARTIAL" && !any)} onClick={submit}>{collects ? (asking && paid > 0 ? "Yes, save" : "Delivered Successfully") : "Record outcome"}</Button></>}>
      <div style={{ display: "grid", gap: 14 }}>
        <SelectField label="What happened?" value={outcome} onChange={e => setOutcome(e.target.value as Outcome)} options={[{ value: "DELIVERED", label: "Delivered in full" }, { value: "PARTIAL", label: "Partly delivered" }, { value: "FAILED", label: "Not delivered" }]} />
        {outcome === "DELIVERED" && !gated && <p className="muted small" style={{ margin: 0 }}>All {d.outstandingPieces} remaining pieces are marked delivered.</p>}
        {gated && <Banner tone="warn">{released === 0 ? "The office has not released any of this order's stock yet, so nothing can be recorded as delivered. Record a failed attempt, or ask the office to fulfil the order." : `The office has released only ${released} of ${d.outstandingPieces} pieces. Record this as partly delivered, up to what was released.`}</Banner>}
        {outcome === "PARTIAL" && <div style={{ display: "grid", gap: 10 }}>
          <p className="muted small" style={{ margin: 0 }}>Enter the pieces delivered and, if goods came back, the pieces returned. Anything left over stays outstanding for another attempt.</p>
          {lines.map(i => <div key={i.id} style={{ display: "grid", gap: 8, gridTemplateColumns: "1fr 110px 110px", alignItems: "end" }}>
            <div><b>{i.name}</b><div className="muted small">{describe(i.outstandingPieces, i.piecesPerCase)} outstanding{cap(i) < i.outstandingPieces ? ` · ${cap(i)} released by the office` : ""}</div></div>
            <Field label="Delivered" inputMode="numeric" value={qty[i.id]?.delivered ?? ""} onChange={e => setQty(p => ({ ...p, [i.id]: { delivered: e.target.value, returned: p[i.id]?.returned ?? "" } }))} />
            <Field label="Returned" inputMode="numeric" value={qty[i.id]?.returned ?? ""} onChange={e => setQty(p => ({ ...p, [i.id]: { returned: e.target.value, delivered: p[i.id]?.delivered ?? "" } }))} />
          </div>)}
          {bad && <Banner tone="danger">A line has more than the quantity still to deliver, or more delivered than the office released.</Banner>}
        </div>}
        {collects && !gated && col && <div style={{ display: "grid", gap: 10 }}>
          <b>Money collected</b>
          <p className="muted small" style={{ margin: 0 }}>Invoice {money(col.invoiceTotal)} · this customer owes {money(col.customerOutstanding)}. Enter 0 if nothing was paid.</p>
          {position && <p className="small" style={{ margin: 0, fontWeight: 600 }}>{position}</p>}
          <Field label="Amount Collected (₹)" prefix="₹" inputMode="decimal" placeholder="0" value={amount} onChange={e => { setAmount(e.target.value.replace(/[^0-9.]/g, "").slice(0, 11)); setAsking(false); }} error={amountBad ? "Enter the amount as rupees with at most 2 decimals, or 0" : undefined} />
          {paid > 0 && <>
            <p className="small" style={{ margin: 0, fontWeight: 600 }} data-testid="split">{split()}</p>
            <SelectField label="Method" value={method} onChange={e => { setMethod(e.target.value as Method); setAsking(false); }} options={[{ value: "CASH", label: "Cash" }, { value: "UPI", label: "UPI" }, { value: "BANK_TRANSFER", label: "Bank" }]} />
            {method === "BANK_TRANSFER" && <Field label="Bank reference (optional)" value={ref} onChange={e => setRef(e.target.value)} maxLength={40} />}
            {needRef && <Field label="UPI transaction ID" value={ref} onChange={e => setRef(e.target.value)} maxLength={40} help="6 to 40 letters or digits" />}
            <p className="muted small" style={{ margin: 0 }}>{rules.officeVerifies ? "This is recorded for the office to verify. The customer's balance changes once the office verifies it." : "This reduces the customer's balance at once."}</p>
          </>}
          {asking && paid > 0 && <p role="alert" style={{ margin: 0, fontWeight: 700 }}>Check before saving: {rupees(paid)} by {PAY_METHOD_LABEL[method]} from {d.shopName}. You can enter this only once.</p>}
        </div>}
        {outcome !== "DELIVERED" && <Field label="Reason" value={reason} onChange={e => setReason(e.target.value)} maxLength={500} placeholder={outcome === "FAILED" ? "e.g. shop closed, customer refused" : "e.g. customer took less"} error={needReason && reason ? "Enter at least 3 characters" : undefined} />}
      </div>
    </Modal>
  );
}
