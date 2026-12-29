import { describe } from "../../lib/qty.ts";
import { createPortal } from "react-dom";
import { useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { discountError } from "../../lib/discount";
import { DiscountInput } from "./DiscountInput";
import { ApprovalPreview, DiscountDecisionResult, OrderDetail, OrderFlow } from "@inaivo/contracts";
import { useCan } from "../../lib/permissions.ts";
import { api } from "../../lib/api.ts";
import { Badge, Banner, Button, Card, CardHead, ConfirmDialog, errorText, Field, Modal, Segmented, TextareaField, useToast } from "../../components/ui.tsx";
import { idem, ORD, rupees, useActionKey, useOrdersRefresh } from "./shared.tsx";

/** True only while the agency has switched order preparation on (a server setting). Screens show their P1 controls only then; the server enforces it again. */
export function useOrderFlow(): boolean {
  const q = useQuery({ queryKey: [ORD, "flow"], queryFn: () => api("/orders/flow", {}, OrderFlow), staleTime: 60_000 });
  return q.data?.enabled === true;
}

const send = (id: string, method: "POST" | "PUT", path: string, body: unknown, headers?: Record<string, string>) =>
  api(`/orders/${id}/${path}`, { method, ...(headers ? { headers } : {}), body: JSON.stringify(body) }, OrderDetail);

/** The customer-facing bill: shown to everyone who can read the order (the server decides which orders that is). Every figure is the server's; nothing is calculated here. */
export function BillSummary({ o }: { o: OrderDetail }) {
  if (o.preparationStatus !== "PREPARED" || o.preparedSubtotal == null) return null;
  const confirmed = o.discountAmount != null && o.finalAmount != null;
  const off = o.discountType === "PERCENT" ? `${Number(o.discountValue)}% off` : o.discountType === "FIXED" ? "Fixed amount" : "No discount";
  return (
    <Card>
      <CardHead title="Bill" sub={confirmed ? "Prepared quantities and the agreed discount." : "Prepared quantities. The discount is being finalised."} />
      <div style={{ padding: 16, display: "grid", gap: 6 }}>
        <div style={{ display: "flex", justifyContent: "space-between" }}><span>Prepared goods</span><b>{rupees(o.preparedSubtotal)}</b></div>
        {confirmed && <div style={{ display: "flex", justifyContent: "space-between" }}><span>Discount · {off}</span><b>− {rupees(o.discountAmount)}</b></div>}
        {confirmed && <div style={{ display: "flex", justifyContent: "space-between", fontSize: "1.1em" }}><span>Final amount</span><b>{rupees(o.finalAmount)}</b></div>}
      </div>
    </Card>
  );
}

/** A salesman's read-only view of his own order's amounts: subtotal, the discount amount the agency approved and the final payable amount, all worked out by the server (the discount rule itself is never sent to him).
 *  Until the office has prepared the order the final figure is the server's current total, labelled an estimate. */
export function RepAmounts({ o }: { o: OrderDetail }) {
  if (o.subtotal == null && o.finalAmount == null) return null;
  const prepared = o.preparationStatus === "PREPARED";
  return (
    <Card>
      <CardHead title="Order amounts" sub={prepared ? "Worked out by the agency's system. Read-only." : "Worked out by the agency's system. The agency confirms the final amount when it prepares the order."} />
      <div style={{ padding: 16, display: "grid", gap: 6 }} data-testid="rep-amounts">
        {o.subtotal != null && <div style={{ display: "flex", justifyContent: "space-between" }}><span>Subtotal</span><b data-testid="rep-subtotal">{rupees(o.subtotal)}</b></div>}
        <div style={{ display: "flex", justifyContent: "space-between" }}><span>Discount</span><b data-testid="rep-discount">{o.discountAmount != null && Number(o.discountAmount) > 0 ? `− ${rupees(o.discountAmount)}` : "None"}</b></div>
        {o.finalAmount != null && <div style={{ display: "flex", justifyContent: "space-between", fontSize: "1.1em" }}><span>{prepared ? "Final amount" : "Estimated final amount"}</span><b data-testid="rep-final">{rupees(o.finalAmount)}</b></div>}
      </div>
    </Card>
  );
}

type Mode = "NONE" | "DEFAULT" | "PERCENT" | "FIXED";

/** Approval: review stock, choose the one overall discount, approve. With order preparation off it stays a plain approval. Amounts and stock come from the server's preview. */
export function ApproveDialog({ order, onClose }: { order: OrderDetail; onClose: () => void }) {
  const toast = useToast(), refresh = useOrdersRefresh(), flow = useOrderFlow() && order.orderType === "CUSTOMER_ORDER", isAdmin = useCan()("discount:approve");
  const def = order.defaultDiscountType ?? null;
  const asked = order.pendingDiscountRequest ?? null;   // office staff's proposal: the administrator starts from it
  const was = order.replacedDiscount ?? null;           // a replacement starts from the discount the replaced order had (none stays none)
  const [note, setNote] = useState(""), [err, setErr] = useState(""), [mode, setMode] = useState<Mode>(asked ? asked.discountType : was?.type ? was.type : def && !(was && isAdmin) ? "DEFAULT" : "NONE"), [value, setValue] = useState(asked ? String(asked.discountValue) : was?.type ? String(was.value) : ""), [reason, setReason] = useState(asked?.reason ?? "");
  const typed = mode === "PERCENT" || mode === "FIXED";
  const fetchPreview = (m: Mode, v: string) => api(`/orders/${order.id}/approval-preview?${new URLSearchParams({ type: m, ...(v ? { value: v } : {}) })}`, {}, ApprovalPreview);
  // the order itself (gross bill and stock), whatever is typed in the discount field
  const base = useQuery({ queryKey: [ORD, "approval-preview", order.id, "NONE", ""], enabled: flow, retry: false, queryFn: () => fetchPreview("NONE", "") });
  const gross = base.data ? Number(base.data.subtotal) : undefined;
  const invalid = typed ? discountError(mode as "PERCENT" | "FIXED", value, gross, rupees) : null, ready = !invalid;
  const preview = useQuery({ queryKey: [ORD, "approval-preview", order.id, mode, typed ? value.trim() : ""], enabled: flow && ready, retry: false, queryFn: () => fetchPreview(mode, typed ? value.trim() : "") });
  const p = ready ? preview.data : undefined, short = base.data?.stock.filter(s => !s.enough) ?? [];
  // the payable amount is rounded to a whole rupee by the server; the difference is shown so the lines add up
  const roundOff = p ? Math.round((Number(p.finalAmount) - (Number(p.subtotal) - Number(p.discountAmount))) * 100) / 100 : 0;
  const request = typed && !isAdmin;
  const save = useMutation({
    mutationFn: () => send(order.id, "POST", "confirm", { ...(note.trim() ? { note: note.trim() } : {}), ...(flow ? { discount: { mode, ...(typed ? { value: value.trim(), ...(reason.trim() ? { reason: reason.trim() } : {}) } : {}) } } : {}) }),
    onSuccess: () => { refresh(); toast.success(!request ? "Order approved. Stock is now kept for it." : "Discount sent to the administrator. The order stays waiting for approval."); onClose(); }, onError: e => { refresh(); setErr(errorText(e)); },
  });
  const options = [...(!def || isAdmin ? [{ value: "NONE" as Mode, label: "No discount" }] : []), ...(def ? [{ value: "DEFAULT" as Mode, label: "Customer default" }] : []), { value: "PERCENT" as Mode, label: "Percent (%)" }, { value: "FIXED" as Mode, label: "Fixed amount (₹)" }];
  // attached to the page body: inside the animated route a "fixed" dialog is positioned against the page, which hid its title and its buttons
  return createPortal(
    <Modal title="Approve this order" onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Not yet</Button><Button icon="check" loading={save.isPending} disabled={flow && (!ready || !p || short.length > 0)} onClick={() => save.mutate()}>Approve order</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <Banner tone="info">{order.orderNumber}: approving keeps stock for the ordered quantities and moves the order to Confirmed. It records who approved it and when.</Banner>
        {flow && (<>
          {base.data && <ul className="x-list" aria-label="Stock check">{base.data.stock.map(s => <li key={s.productName}><span>{s.productName}: {describe(s.orderedPieces, s.casePieces)} ordered, {describe(s.availablePieces, s.casePieces)} available</span>{!s.enough && <b className="x-err"> · not enough</b>}</li>)}</ul>}
          <b>Overall bill discount</b>
          {was && !asked && <small className="muted">The replaced order {order.replacesOrderNumber} had {was.type ? (was.type === "PERCENT" ? `a ${Number(was.value)}% discount` : `a discount of ${rupees(was.value ?? "0")}`) : "no discount"}.</small>}
          <Segmented className="x-seg--solid" value={mode} onChange={v => { if (v !== mode) { setMode(v); setValue(""); setErr(""); } }} options={options} />
          {typed && <DiscountInput kind={mode as "PERCENT" | "FIXED"} value={value} gross={gross} error={invalid} onChange={v => { setValue(v); setErr(""); }} />}
          {typed && <TextareaField label="Reason" help="Never shown to customers or salesmen" value={reason} maxLength={300} onChange={e => setReason(e.target.value)} />}
          {request && <Banner tone="warn">This discount needs the administrator's approval. The invoice can be issued after the administrator decides.</Banner>}
          {(preview.isError || base.isError) && <small className="x-err" role="alert">{errorText(preview.error ?? base.error)}</small>}
        </>)}
        <TextareaField label="Note" help="Staff only" value={note} maxLength={300} onChange={e => setNote(e.target.value)} />
        {flow && base.data && <table className="x-bill-sum" data-testid="approval-amounts" aria-label="Bill summary"><tbody>
          <tr><th scope="row">Gross bill amount</th><td>{rupees(base.data.subtotal)}</td></tr>
          <tr className="off"><th scope="row">Discount{p?.discountType === "PERCENT" ? ` (${Number(p.discountValue)}%)` : ""}</th><td>{p ? `− ${rupees(p.discountAmount)}` : "—"}</td></tr>
          {roundOff !== 0 && <tr><th scope="row">Round off</th><td>{roundOff > 0 ? "+" : "−"} {rupees(Math.abs(roundOff))}</td></tr>}
          <tr className="total"><th scope="row">{request ? "Final payable if approved" : "Final payable amount"}</th><td>{p ? rupees(p.finalAmount) : "—"}</td></tr>
        </tbody></table>}
        {flow && short.length > 0 && <small className="x-err" role="alert">There is not enough stock. Reject the order, or add stock first.</small>}
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>, document.body);
}

export function RejectDialog({ order, onClose }: { order: OrderDetail; onClose: () => void }) {
  const toast = useToast(), refresh = useOrdersRefresh();
  const [reason, setReason] = useState(""), [note, setNote] = useState(""), [err, setErr] = useState("");
  const save = useMutation({
    mutationFn: () => send(order.id, "POST", "reject", { reason: reason.trim(), ...(note.trim() ? { internalNote: note.trim() } : {}) }),
    onSuccess: () => { refresh(); toast.success("Order rejected."); onClose(); }, onError: e => { refresh(); setErr(errorText(e)); },
  });
  return (
    <Modal title="Reject this order" onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Keep order</Button>
      <Button variant="danger-outline" loading={save.isPending} onClick={() => reason.trim().length < 3 ? setErr("Give the reason (at least 3 characters).") : save.mutate()}>Reject order</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <Banner tone="info">{order.orderNumber}: the person who placed it will see the reason. Nothing is reserved for a rejected order.</Banner>
        <TextareaField label="Reason (shown to the person who placed the order)" required value={reason} maxLength={300} onChange={e => setReason(e.target.value)} />
        <TextareaField label="Internal note (staff only, optional)" value={note} maxLength={500} onChange={e => setNote(e.target.value)} />
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}

/** Staff: prepare the quantities, enter ONE overall bill discount, confirm it, generate the invoice. Mounted with a key on the order's revision, so it always starts from the server's state. */
export function PreparationCard({ o }: { o: OrderDetail }) {
  const toast = useToast(), refresh = useOrdersRefresh(), invKey = useActionKey();
  const rev = o.billingRev ?? 0, status = o.preparationStatus ?? null;
  const [editing, setEditing] = useState(false), [err, setErr] = useState("");
  const [qty, setQty] = useState<Record<string, string>>(() => Object.fromEntries(o.items.map(i => [i.id, String(i.preparedPieces ?? i.quantityPieces)])));
  const can = useCan(), isAdmin = can("discount:approve");
  const pending = o.pendingDiscountRequest ?? null, lastDecision = o.lastDiscountDecision ?? null;
  const [rtype, setRtype] = useState<"PERCENT" | "FIXED">("PERCENT"), [rval, setRval] = useState(""), [rreason, setRreason] = useState(""), [dnote, setDnote] = useState("");
  const draft = o.internal;
  const [dtype, setDtype] = useState<"NONE" | "PERCENT" | "FIXED">(o.discountType ?? draft?.draftDiscountType ?? "NONE");
  const [dval, setDval] = useState(String(o.discountValue ?? draft?.draftDiscountValue ?? "")), [dreason, setDreason] = useState(draft?.discountReason ?? "");
  const done = (msg: string) => (r: OrderDetail) => { refresh(); toast.success(msg); setErr(""); setEditing(false); return r; };
  const fail = (e: unknown) => { refresh(); setErr(errorText(e)); };
  const start = useMutation({ mutationFn: () => send(o.id, "POST", "preparation/start", {}), onSuccess: done("Preparation started. Every line starts at the ordered quantity."), onError: fail });
  const lines = () => o.items.map(i => ({ orderItemId: i.id, preparedPieces: Number(qty[i.id] || 0) }));
  const save = useMutation({ mutationFn: () => send(o.id, "PUT", "preparation", { expectedRev: rev, lines: lines() }), onSuccess: done("Quantities saved. Confirm them to adjust the kept stock."), onError: fail });
  /** Saves first (a no-op when nothing changed), then confirms at the revision the save returned. */
  const confirmQty = useMutation({
    mutationFn: async () => { const s = await send(o.id, "PUT", "preparation", { expectedRev: rev, lines: lines() }); return send(o.id, "POST", "preparation/confirm", { expectedRev: s.billingRev ?? rev }); },
    onSuccess: done("Quantities confirmed. Stock kept for this order now matches them."), onError: fail,
  });
  const discount = useMutation({
    mutationFn: () => send(o.id, "PUT", "discount", { expectedRev: rev, type: dtype, value: dtype === "NONE" ? "0" : dval || "0", reason: dreason.trim() || undefined, confirm: true }),
    onSuccess: done("Discount confirmed."), onError: fail,
  });
  const applyDefault = useMutation({ mutationFn: () => send(o.id, "POST", "discount/apply-default", { expectedRev: rev }), onSuccess: done("The customer's default discount was applied."), onError: fail });
  const noDiscount = useMutation({ mutationFn: () => send(o.id, "PUT", "discount", { expectedRev: rev, type: "NONE", value: "0", confirm: true }), onSuccess: done("Confirmed: no discount."), onError: fail });
  const requestDiscount = useMutation({
    mutationFn: () => send(o.id, "POST", "discount/request", { expectedRev: rev, type: rtype, value: rval, ...(rreason.trim() ? { reason: rreason.trim() } : {}) }),
    onSuccess: done("Discount request sent to the administrator."), onError: fail,
  });
  const decide = useMutation({
    mutationFn: (approve: boolean) => api(`/orders/discount-requests/${pending?.id}/decide`, { method: "POST", body: JSON.stringify({ approve, ...(dnote.trim() ? { note: dnote.trim() } : {}) }) }, DiscountDecisionResult),
    onSuccess: r => { refresh(); setErr(""); if (r.result === "STALE") toast.error("The order changed after this request, so it was closed. Ask for the discount again."); else toast.success(r.result === "APPROVED" ? "Discount approved." : "Discount request rejected."); },
    onError: fail,
  });
  const issue = useMutation({ mutationFn: () => send(o.id, "POST", "issue-invoice", { expectedRev: rev }, idem(invKey.get())), onSuccess: r => { invKey.reset(); return done("Invoice issued.")(r); }, onError: fail });
  const sync = useMutation({ mutationFn: () => send(o.id, "POST", "sync-invoice", { expectedRev: rev }), onSuccess: done("Invoice draft synchronised with the order."), onError: fail });
  const busy = start.isPending || save.isPending || confirmQty.isPending || discount.isPending || issue.isPending || sync.isPending || applyDefault.isPending || noDiscount.isPending || requestDiscount.isPending || decide.isPending;
  const total = o.items.reduce((n, i) => n + Number(qty[i.id] || 0), 0);
  const over = o.items.find(i => Number(qty[i.id] || 0) > i.quantityPieces);

  if (status === null) {
    return (
      <Card><CardHead title="Order preparation" sub="Check what can really be supplied, set the quantities, add one overall discount, then generate the invoice." />
        <div style={{ padding: 16, display: "grid", gap: 8 }}><Button icon="check" loading={start.isPending} onClick={() => start.mutate()}>Start preparation</Button>{err && <small className="x-err" role="alert">{err}</small>}</div></Card>
    );
  }
  const inputs = status === "IN_PREPARATION" || editing;
  return (
    <Card>
      <CardHead title="Order preparation" sub={inputs ? "Set the prepared quantity for each line (never more than ordered), then confirm." : "Quantities confirmed."} />
      <div style={{ padding: "0 16px 16px", display: "grid", gap: 12 }}>
        <div className="x-table-wrap"><table className="x-table cards" aria-label="Prepared quantities"><thead><tr><th>Product</th><th className="num">Ordered</th><th className="num">Prepared</th></tr></thead><tbody>
          {o.items.map(i => <tr key={i.id}><td className="lead">{i.productName}<div className="muted small">{i.orderedQuantity} × {i.unitName}</div></td><td className="num" data-label="Ordered">{describe(i.quantityPieces, i.casePieces)}</td>
            <td className="num" data-label="Prepared">{inputs ? <input className="x-input" aria-label={`Prepared pieces of ${i.productName}`} inputMode="numeric" style={{ width: 90, textAlign: "right" }} value={qty[i.id] ?? ""}
              onChange={e => setQty(s => ({ ...s, [i.id]: e.target.value.replace(/\D/g, "") }))} /> : <b>{describe(i.preparedPieces ?? i.quantityPieces, i.casePieces)}</b>}</td></tr>)}
        </tbody></table></div>
        {inputs && <div style={{ display: "flex", gap: 8, flexWrap: "wrap", alignItems: "center" }}>
          <Button variant="secondary" loading={save.isPending} disabled={busy || !!over || total < 1} onClick={() => save.mutate()}>Save quantities</Button>
          <Button icon="check" loading={confirmQty.isPending} disabled={busy || !!over || total < 1} onClick={() => confirmQty.mutate()}>Confirm quantities</Button>
          {over && <small className="x-err" role="alert">{over.productName}: at most {over.quantityPieces} pieces were ordered.</small>}
          {!over && total < 1 && <small className="x-err" role="alert">Prepare at least one piece, or reject or cancel the order.</small>}
        </div>}
        {status === "PREPARED" && !editing && o.invoice?.status !== "ISSUED" && <div><Button variant="secondary" disabled={busy} onClick={() => setEditing(true)}>Change quantities</Button></div>}

        {status === "PREPARED" && !editing && (
          <div style={{ display: "grid", gap: 10, borderTop: "1px solid var(--x-border, #e5e7eb)", paddingTop: 12 }}>
            <b>Overall bill discount</b>
            {o.discountConfirmed && !isAdmin && <Banner tone="success">Discount confirmed{draft?.confirmedByName ? ` by ${draft.confirmedByName}` : ""}. Only an administrator can change it.</Banner>}
            {pending && (
              <div style={{ display: "grid", gap: 8 }}>
                <Banner tone="info">Discount request{pending.requestedByName ? ` from ${pending.requestedByName}` : ""}: {pending.discountType === "PERCENT" ? `${Number(pending.discountValue)}%` : "fixed"} · {rupees(pending.requestedAmount)}{pending.reason ? ` · “${pending.reason}”` : ""}.
                  {isAdmin ? " Nothing is applied to the bill until you decide." : " Waiting for the administrator. Nothing is applied to the bill until it is approved."}</Banner>
                {isAdmin && <>
                  <TextareaField label="Note (required to reject)" value={dnote} maxLength={300} onChange={e => setDnote(e.target.value)} />
                  <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
                    <Button icon="check" loading={decide.isPending} disabled={busy} onClick={() => decide.mutate(true)}>Approve discount</Button>
                    <Button variant="danger-outline" disabled={busy || dnote.trim().length < 3} onClick={() => decide.mutate(false)}>Reject discount</Button>
                  </div></>}
              </div>)}
            {!pending && lastDecision?.status === "REJECTED" && !o.discountConfirmed && <Banner tone="warn">The last discount request was rejected{lastDecision.decisionNote ? `: ${lastDecision.decisionNote}` : "."}</Banner>}
            {!pending && isAdmin && (<>
              <span className="muted small">One discount for the whole bill. Percentage or a fixed rupee amount. The server calculates it from the prepared goods.</span>
              <Segmented value={dtype} onChange={v => setDtype(v)} options={[{ value: "NONE", label: "No discount" }, { value: "PERCENT", label: "Percent (%)" }, { value: "FIXED", label: "Fixed amount (₹)" }]} />
              {dtype !== "NONE" && <Field label={dtype === "PERCENT" ? "Discount percent" : "Discount amount (₹)"} inputMode="decimal" value={dval} onChange={e => setDval(e.target.value.replace(/[^\d.]/g, ""))} />}
              {dtype !== "NONE" && <TextareaField label="Reason (internal: never shown to customers or salesmen)" value={dreason} maxLength={300} onChange={e => setDreason(e.target.value)} />}
              {!o.discountConfirmed && <Banner tone="info">Confirm the discount (or “no discount”) to continue. Changing the quantities later clears this confirmation.</Banner>}
              <div><Button variant={o.discountConfirmed ? "secondary" : "primary"} loading={discount.isPending} disabled={busy || (dtype !== "NONE" && !dval)} onClick={() => discount.mutate()}>{o.discountConfirmed ? "Update discount" : "Confirm discount"}</Button></div>
              {o.discountConfirmed && draft && <span className="muted small">Confirmed by {draft.confirmedByName ?? "—"}{draft.discountReason ? ` · Reason: ${draft.discountReason}` : ""}</span>}
            </>)}
            {!pending && !isAdmin && !o.discountConfirmed && (<>
              <span className="muted small">Office staff cannot set a discount. Apply the customer's standing discount, or ask the administrator to approve a different one.</span>
              {o.defaultDiscountType
                ? <div><Button loading={applyDefault.isPending} disabled={busy} onClick={() => applyDefault.mutate()}>Apply the customer's default discount ({o.defaultDiscountType === "PERCENT" ? `${Number(o.defaultDiscountValue)}%` : rupees(o.defaultDiscountValue)})</Button></div>
                : <div><Button loading={noDiscount.isPending} disabled={busy} onClick={() => noDiscount.mutate()}>Confirm: no discount</Button></div>}
              <b>Need a different discount?</b>
              <Segmented value={rtype} onChange={v => setRtype(v)} options={[{ value: "PERCENT", label: "Percent (%)" }, { value: "FIXED", label: "Fixed amount (₹)" }]} />
              <Field label={rtype === "PERCENT" ? "Requested percent" : "Requested amount (₹)"} inputMode="decimal" value={rval} onChange={e => setRval(e.target.value.replace(/[^\d.]/g, ""))} />
              <TextareaField label="Why (the administrator sees this)" value={rreason} maxLength={300} onChange={e => setRreason(e.target.value)} />
              <div><Button variant="secondary" loading={requestDiscount.isPending} disabled={busy || !rval || Number(rval) <= 0} onClick={() => requestDiscount.mutate()}>Request discount approval</Button></div>
            </>)}
          </div>)}

        {status === "PREPARED" && !editing && o.discountConfirmed && !o.invoice && !pending && (
          <div><Button icon="file" loading={issue.isPending} disabled={busy} onClick={() => issue.mutate()}>Issue invoice</Button>
            <div className="muted small" style={{ marginTop: 4 }}>Creates the invoice from the prepared quantities and the approved discount and issues it in one step. An issued invoice cannot be edited.</div></div>)}
        {o.invoice && o.invoice.status === "ISSUED" && <span><Badge tone="success">Invoice issued</Badge> <Link to={`/invoices/${o.invoice.id}`}>{o.invoice.invoiceNumber}</Link></span>}
        {o.invoice && o.invoice.status === "DRAFT" && (o.invoiceMismatch
          ? <Banner tone="warn">The invoice draft no longer matches this order ({o.invoiceMismatch}). <Button sm variant="secondary" loading={sync.isPending} disabled={busy || !o.discountConfirmed} onClick={() => sync.mutate()}>Synchronise invoice</Button>{!o.discountConfirmed && " Confirm the quantities and the discount first."}</Banner>
          : <span><Badge tone="info">Invoice draft</Badge> <Link to={`/invoices/${o.invoice.id}`}>Open the draft to review and issue it</Link></span>)}
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Card>
  );
}

/** E1: an approved order is read-only. What is left: issue its invoice, or (before any invoice) cancel it and place a corrected copy. */
export function ApprovedOrderCard({ o }: { o: OrderDetail }) {
  const toast = useToast(), refresh = useOrdersRefresh(), key = useActionKey(), nav = useNavigate();
  const [replacing, setReplacing] = useState(false), [err, setErr] = useState("");
  const fail = (e: unknown) => { refresh(); setReplacing(false); setErr(errorText(e)); };
  const issue = useMutation({ mutationFn: () => send(o.id, "POST", "issue-invoice", { expectedRev: o.billingRev ?? 0 }, idem(key.get())), onSuccess: () => { key.reset(); refresh(); toast.success("Invoice issued."); }, onError: fail });
  const replace = useMutation({ mutationFn: (reason: string) => send(o.id, "POST", "replace", { reason }), onSuccess: n => { refresh(); toast.success(`Order cancelled. ${n.orderNumber} is waiting for approval.`); nav(`/orders/${n.id}`); }, onError: fail });
  const open = o.status === "CONFIRMED" && o.fulfilledPieces === 0;
  return (
    <Card>
      <CardHead title="Approved order" sub="Products, quantities, discount and totals are locked. To correct something, cancel it and place a replacement." />
      <div style={{ padding: 16, display: "flex", gap: 8, flexWrap: "wrap", alignItems: "center" }}>
        {!o.invoice && ["CONFIRMED", "PARTIALLY_DELIVERED", "DELIVERED"].includes(o.status) && <Button icon="file" loading={issue.isPending} onClick={() => issue.mutate()}>Issue invoice</Button>}
        {o.invoice && <Link to={`/invoices/${o.invoice.id}`}><Badge tone="success">{o.invoice.status === "ISSUED" ? `Invoice ${o.invoice.invoiceNumber}` : "Invoice draft"}</Badge></Link>}
        {open && !o.invoice && <Button variant="secondary" onClick={() => setReplacing(true)}>Cancel and replace</Button>}
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
      {replacing && <ConfirmDialog title="Cancel and replace this order?" confirmLabel="Cancel and replace" danger busy={replace.isPending} reason={{ label: "Reason", min: 3 }} onClose={() => setReplacing(false)} onConfirm={r => replace.mutate(r ?? "")}>
        <span>{o.orderNumber} is cancelled and its kept stock released. A copy is created waiting for approval, where you can correct it.</span></ConfirmDialog>}
    </Card>
  );
}
