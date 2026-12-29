import { describe } from "../../lib/qty.ts";
import { useState } from "react";
import { useSearchParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { EligibleItem, Location, OrderList, ReturnDetail, ReturnList, ReturnOutcome, ReturnRow } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Banner, Button, Card, EmptyState, ErrorState, errorText, Field, Modal, PageHeader, Pager, Segmented, SelectField, SkeletonRows, TextareaField, useToast } from "../../components/ui.tsx";
import { live, ORD, OUTCOME_LABEL, rupees, StateBadge, useOrdersRefresh } from "./shared.tsx";
import { locationLabel } from "../../lib/locationName.ts";

const LIMIT = 25;

/** Customers request returns for delivered orders. Office staff and the administrator decide what happens to each item. Damaged stock is administrator-only. */
export function ReturnsPage() {
  const can = useCan(), manage = can("return:manage"), request = can("return:request"), [sp, setSp] = useSearchParams();
  const [tab, setTab] = useState("OPEN"), [offset, setOffset] = useState(0), [open, setOpen] = useState<string | null>(null), [creating, setCreating] = useState(sp.has("order"));
  const status = tab === "OPEN" || tab === "ALL" ? undefined : tab;
  const q = useQuery({ queryKey: [ORD, "returns", tab, offset], queryFn: () => api(`/returns?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status ? { status } : {}) })}`, {}, ReturnList), ...live });
  const rows = (q.data?.items ?? []).filter(r => tab !== "OPEN" || r.status === "REQUESTED" || r.status === "APPROVED");
  return (
    <>
      <PageHeader title="Returns" subtitle={manage ? "Decide what happens to returned goods. Only goods you mark as good go back on sale." : "Request a return for goods you received."}
        actions={request ? <Button icon="undo" onClick={() => setCreating(true)}>Request a return</Button> : undefined} />
      <Card>
        <div className="x-toolbar"><Segmented value={tab} onChange={t => { setTab(t); setOffset(0); }} options={[{ value: "OPEN", label: "Open" }, { value: "COMPLETED", label: "Completed" }, { value: "REJECTED", label: "Rejected" }, { value: "ALL", label: "All" }]} /></div>
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="undo" title="No returns here">Nothing to show.</EmptyState> : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Returns"><thead><tr><th>Return</th>{manage && <th>Shop</th>}<th>Order</th><th className="num">Pieces</th><th>Status</th><th /></tr></thead><tbody>
            {rows.map((r: ReturnRow) => <tr key={r.id}><td className="lead">{r.returnNumber}<div className="muted small">{formatDateTime(r.requestedAt)}</div></td>{manage && <td data-label="Shop">{r.shopName}</td>}<td data-label="Order">{r.orderNumber ?? "—"}</td>
              <td className="num" data-label="Pieces">{r.pieces}</td><td data-label="Status"><StateBadge status={r.status} />{r.pendingInspection > 0 && <div className="muted small">{r.pendingInspection} to inspect</div>}</td>
              <td className="num"><Button sm variant="secondary" onClick={() => setOpen(r.id)}>{manage && (r.status === "REQUESTED" || r.pendingInspection > 0) ? "Review" : "View"}</Button></td></tr>)}
          </tbody></table></div>)}
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </Card>
      {open && <ReturnDialog id={open} onClose={() => setOpen(null)} />}
      {creating && <NewReturn presetOrder={sp.get("order") ?? ""} onClose={() => { setCreating(false); if (sp.has("order")) setSp({}); }} />}
    </>
  );
}

function ReturnDialog({ id, onClose }: { id: string; onClose: () => void }) {
  const can = useCan(), manage = can("return:manage"), admin = can("user:manage") || can("inventory:approve"), toast = useToast(), refresh = useOrdersRefresh();
  const q = useQuery({ queryKey: [ORD, "return", id], queryFn: () => api(`/returns/${id}`, {}, ReturnDetail), ...live });
  const locs = useQuery({ queryKey: [ORD, "locations"], enabled: manage, queryFn: () => api("/inventory/locations", {}, z.array(Location)), staleTime: 60_000 });
  const [out, setOut] = useState<Record<string, ReturnOutcome | "">>({}), [loc, setLoc] = useState(""), [note, setNote] = useState(""), [err, setErr] = useState("");
  const save = useMutation({
    mutationFn: (decisions: { itemId: string; outcome: string }[]) => api(`/returns/${id}/resolve`, { method: "POST", body: JSON.stringify({ decisions, ...(loc ? { locationId: loc } : {}), note: note.trim() || undefined }) }, ReturnDetail),
    onSuccess: () => { refresh(); toast.success("Return updated."); onClose(); }, onError: e => { refresh(); setErr(errorText(e)); },
  });
  const r = q.data;
  const todo = (r?.items ?? []).filter(i => i.outcome === null || i.outcome === "PENDING_INSPECTION");
  const submit = () => {
    setErr("");
    const decisions = todo.map(i => ({ itemId: i.id, outcome: out[i.id] || "" })).filter(d => d.outcome);
    if (decisions.length === 0) return setErr("Choose what happens to at least one item.");
    if (decisions.some(d => d.outcome === "RESTOCK" || d.outcome === "DAMAGED") && !loc) return setErr("Choose the godown or vehicle the goods go to.");
    if (decisions.every(d => d.outcome === "REJECTED") && note.trim().length < 3) return setErr("Add a note explaining why the return is rejected.");
    save.mutate(decisions);
  };
  return (
    <Modal title={r ? `Return ${r.returnNumber}` : "Return"} onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Close</Button>{manage && todo.length > 0 && <Button loading={save.isPending} onClick={submit}>Save decision</Button>}</>}>
      {q.isLoading ? <SkeletonRows /> : q.isError || !r ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (
        <div style={{ display: "grid", gap: 12 }}>
          <div><StateBadge status={r.status} /> <span className="muted small">{r.shopName} · {r.orderNumber ?? "no order"} · {formatDateTime(r.requestedAt)}</span></div>
          {r.reason && <div>Reason: {r.reason}</div>}
          {r.reviewNote && <Banner tone="info">Office note: {r.reviewNote}</Banner>}
          {manage && todo.length > 0 && <Banner tone="info">Damaged goods are decided by an administrator. Office staff can mark goods as good, rejected or needing inspection.</Banner>}
          {r.items.map(i => (
            <div key={i.id} className="x-ret-item">
              <div><b>{i.productName}</b> <span className="muted small">{i.productCode}</span><div className="muted small">{describe(i.quantityPieces, i.casePieces)} · {rupees(i.unitValue)} each</div></div>
              {i.outcome && i.outcome !== "PENDING_INSPECTION" ? <span>{OUTCOME_LABEL[i.outcome]}{i.location ? ` · ${locationLabel(i.location)}` : ""}</span> : manage ? (
                <SelectField label="Decision" value={out[i.id] ?? ""} onChange={e => setOut(s => ({ ...s, [i.id]: e.target.value as ReturnOutcome }))} placeholder={i.outcome === "PENDING_INSPECTION" ? "Needs inspection" : "Choose"}
                  options={(["RESTOCK", "DAMAGED", "REJECTED", "PENDING_INSPECTION"] as const).filter(o => (o !== "DAMAGED" || admin) && !(o === "PENDING_INSPECTION" && i.outcome === "PENDING_INSPECTION")).map(o => ({ value: o, label: OUTCOME_LABEL[o] }))} />
              ) : <span className="muted">{i.outcome ? OUTCOME_LABEL[i.outcome] : "Waiting for the agency"}</span>}
            </div>))}
          {manage && todo.length > 0 && <>
            <SelectField label="Goods go to" value={loc} onChange={e => setLoc(e.target.value)} placeholder="Choose godown or vehicle" options={(locs.data ?? []).filter(l => l.active).map(l => ({ value: l.id, label: locationLabel(l.name) }))} />
            <TextareaField label="Note" value={note} maxLength={500} onChange={e => setNote(e.target.value)} />
          </>}
          {err && <small className="x-err" role="alert">{err}</small>}
        </div>)}
    </Modal>
  );
}

function NewReturn({ presetOrder, onClose }: { presetOrder: string; onClose: () => void }) {
  const toast = useToast(), refresh = useOrdersRefresh();
  const [order, setOrder] = useState(presetOrder), [reason, setReason] = useState(""), [qty, setQty] = useState<Record<string, string>>({}), [err, setErr] = useState("");
  const orders = useQuery({ queryKey: [ORD, "returnable-orders"], queryFn: () => api("/orders?limit=100", {}, OrderList), staleTime: 30_000 });
  const el = useQuery({ queryKey: [ORD, "eligible", order], enabled: !!order, queryFn: () => api(`/returns/eligible?orderId=${order}`, {}, z.array(EligibleItem)) });
  const save = useMutation({
    mutationFn: (items: { productId: string; quantityPieces: number }[]) => api("/returns", { method: "POST", body: JSON.stringify({ orderId: order, reason: reason.trim(), items }) }, ReturnDetail),
    onSuccess: r => { refresh(); toast.success(`Return ${r.returnNumber} requested`); onClose(); }, onError: e => setErr(errorText(e)),
  });
  const submit = () => {
    setErr("");
    if (!order) return setErr("Choose the order.");
    const items = (el.data ?? []).map(i => ({ productId: i.productId, quantityPieces: Number(qty[i.productId] || 0), max: i.eligiblePieces, name: i.productName })).filter(i => i.quantityPieces > 0);
    if (items.length === 0) return setErr("Enter the pieces you want to return.");
    const over = items.find(i => i.quantityPieces > i.max); if (over) return setErr(`${over.name}: you can return at most ${over.max} pieces.`);
    if (reason.trim().length < 3) return setErr("Tell us why you are returning these goods.");
    save.mutate(items.map(i => ({ productId: i.productId, quantityPieces: i.quantityPieces })));
  };
  const delivered = (orders.data?.items ?? []).filter(o => o.fulfilledPieces > 0 && o.orderType === "CUSTOMER_ORDER");
  return (
    <Modal title="Request a return" onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} onClick={submit}>Send request</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <SelectField label="Order" required value={order} onChange={e => { setOrder(e.target.value); setQty({}); }} placeholder="Choose a delivered order" options={delivered.map(o => ({ value: o.id, label: `${o.orderNumber} · ${rupees(o.grandTotal)}` }))} />
        {order && (el.isLoading ? <SkeletonRows /> : el.isError ? <ErrorState error={el.error} onRetry={() => el.refetch()} /> : (el.data ?? []).filter(i => i.eligiblePieces > 0).length === 0 ? <EmptyState icon="undo" title="Nothing to return">Everything delivered on this order has already been returned.</EmptyState> :
          (el.data ?? []).filter(i => i.eligiblePieces > 0).map(i => <Field key={i.productId} label={`${i.productName} (up to ${describe(i.eligiblePieces, i.casePieces)})`} inputMode="numeric" value={qty[i.productId] ?? ""} onChange={e => setQty(s => ({ ...s, [i.productId]: e.target.value.replace(/\D/g, "") }))} />))}
        <TextareaField label="Reason" required value={reason} maxLength={500} onChange={e => setReason(e.target.value)} />
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}
