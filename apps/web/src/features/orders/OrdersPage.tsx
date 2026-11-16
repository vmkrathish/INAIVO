import { useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { OrderDetail, OrderList, OrderRow, ReservationList } from "@inaivo/contracts";
import { Vehicle } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Badge, Banner, LinkButton, Button, Card, CardHead, ConfirmDialog, EmptyState, ErrorState, errorText, Field, Modal, PageHeader, Pager, Segmented, SelectField, SkeletonRows, Tabs, useToast } from "../../components/ui.tsx";
import { idem, live, ORD, rupees, StateBadge, useActionKey, useOrdersRefresh } from "./shared.tsx";

const LIMIT = 25;
const TYPE_LABEL: Record<string, string> = { CUSTOMER_ORDER: "Customer order", FIELD_SALE: "Field sale" };
const OPEN = ["SUBMITTED", "CONFIRMED", "INVOICED", "PARTIALLY_DELIVERED"];

/** Customer "My Orders" and staff "Orders" share one list. The server limits each role to what it may see. */
export function OrdersPage() {
  const can = useCan(), manage = can("order:manage"), [view, setView] = useState<"ORDERS" | "RESERVATIONS">("ORDERS");
  const [tab, setTab] = useState("OPEN"), [offset, setOffset] = useState(0), [search, setSearch] = useState("");
  const status = tab === "OPEN" || tab === "ALL" ? undefined : tab;
  const q = useQuery({ queryKey: [ORD, "list", tab, offset, search], queryFn: () => api(`/orders?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status ? { status } : {}), ...(search ? { search } : {}) })}`, {}, OrderList), ...live });
  const rows = (q.data?.items ?? []).filter(o => tab !== "OPEN" || OPEN.includes(o.status));
  return (
    <>
      <PageHeader title={manage ? "Orders" : "My orders"} subtitle={manage ? "Confirm orders to keep stock for them, then deliver. Stock leaves the godown only when you record the delivery." : "Your orders and their progress."}
        actions={!manage && can("order:place") ? <LinkButton to="/shop" icon="cart">New order</LinkButton> : undefined} />
      {manage && <div style={{ marginBottom: 12 }}><Tabs value={view} onChange={setView} tabs={[{ value: "ORDERS", label: "Orders" }, { value: "RESERVATIONS", label: "Reserved stock" }]} /></div>}
      {view === "RESERVATIONS" && manage ? <Reservations /> : (
        <Card>
          <div className="x-toolbar"><Segmented value={tab} onChange={t => { setTab(t); setOffset(0); }} options={[{ value: "OPEN", label: "Open" }, { value: "SUBMITTED", label: "New" }, { value: "DELIVERED", label: "Delivered" }, { value: "CANCELLED", label: "Cancelled" }, { value: "ALL", label: "All" }]} />
            {manage && <input className="x-input" aria-label="Search orders" placeholder="Search order or shop" value={search} onChange={e => { setSearch(e.target.value); setOffset(0); }} />}</div>
          {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="cart" title="No orders here">{!manage ? "Place your first order from the shop." : "Nothing to show."}</EmptyState> : (
            <div className="x-table-wrap"><table className="x-table cards" aria-label="Orders"><thead><tr><th>Order</th>{manage && <th>Shop</th>}<th>Type</th><th className="num">Items</th><th className="num">Total</th><th>Status</th></tr></thead><tbody>
              {rows.map((o: OrderRow) => <tr key={o.id}><td className="lead"><Link to={`/orders/${o.id}`}>{o.orderNumber}</Link><div className="muted small">{formatDateTime(o.orderDate)}</div></td>{manage && <td data-label="Shop">{o.shopName}</td>}
                <td data-label="Type">{TYPE_LABEL[o.orderType]}</td><td className="num" data-label="Items">{o.lineCount} · {o.fulfilledPieces}/{o.pieces} pcs</td><td className="num strong" data-label="Total">{rupees(o.grandTotal)}</td><td data-label="Status"><StateBadge status={o.status} /></td></tr>)}
            </tbody></table></div>)}
          {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
        </Card>)}
    </>
  );
}

function Reservations() {
  const [status, setStatus] = useState("ACTIVE");
  const q = useQuery({ queryKey: [ORD, "reservations", status], queryFn: () => api(`/orders/reservations?${new URLSearchParams(status === "ALL" ? {} : { status })}`, {}, ReservationList), ...live });
  const rows = q.data?.items ?? [];
  return (
    <Card>
      <CardHead title="Reserved stock" sub="Stock kept for confirmed orders. It is still in the godown and leaves only on delivery." />
      <div className="x-toolbar"><Segmented value={status} onChange={setStatus} options={[{ value: "ACTIVE", label: "Reserved now" }, { value: "CONSUMED", label: "Delivered" }, { value: "RELEASED", label: "Released" }, { value: "ALL", label: "All" }]} /></div>
      {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="warehouse" title="No reservations">Confirmed orders appear here.</EmptyState> : (
        <div className="x-table-wrap"><table className="x-table cards" aria-label="Reservations"><thead><tr><th>Order</th><th>Product</th><th>Location</th><th className="num">Reserved</th><th className="num">Delivered</th><th className="num">Released</th><th>Status</th></tr></thead><tbody>
          {rows.map(r => <tr key={r.id}><td className="lead"><Link to={`/orders/${r.orderId}`}>{r.orderNumber}</Link><div className="muted small">{r.shopName}</div></td><td data-label="Product">{r.productName}</td><td data-label="Location">{r.location}</td>
            <td className="num" data-label="Reserved">{r.reservedPieces}</td><td className="num" data-label="Delivered">{r.consumedPieces}</td><td className="num" data-label="Released">{r.releasedPieces}</td><td data-label="Status"><StateBadge status={r.status} /></td></tr>)}
        </tbody></table></div>)}
    </Card>
  );
}

export function OrderDetailPage() {
  const { id = "" } = useParams(), can = useCan(), manage = can("order:manage"), toast = useToast(), refresh = useOrdersRefresh(), nav = useNavigate();
  const [cancelling, setCancelling] = useState(false), [fulfilling, setFulfilling] = useState(false);
  const q = useQuery({ queryKey: [ORD, "detail", id], queryFn: () => api(`/orders/${id}`, {}, OrderDetail), ...live });
  const act = (path: string, body: unknown, ok: string) => api(`/orders/${id}/${path}`, { method: "POST", body: JSON.stringify(body) }, OrderDetail).then(r => { refresh(); toast.success(ok); return r; });
  const confirm = useMutation({ mutationFn: () => act("confirm", {}, "Order confirmed. Stock is now kept for it."), onError: e => { refresh(); toast.error(errorText(e)); } });
  const cancel = useMutation({ mutationFn: (reason?: string) => act("cancel", { reason }, "Order cancelled. Any kept stock was released."), onSuccess: () => setCancelling(false), onError: e => { refresh(); setCancelling(false); toast.error(errorText(e)); } });
  if (q.isLoading) return <SkeletonRows onRetry={() => q.refetch()} />;
  if (q.isError || !q.data) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const o = q.data, open = ["CONFIRMED", "INVOICED", "PARTIALLY_DELIVERED"].includes(o.status), mine = !manage;
  const canCancel = manage ? ["SUBMITTED", "CONFIRMED"].includes(o.status) : o.status === "SUBMITTED" && o.orderType === "CUSTOMER_ORDER";
  const delivered = o.fulfilledPieces > 0;
  return (
    <>
      <PageHeader title={o.orderNumber} crumbs={[{ to: "/orders", label: can("order:place") ? "My orders" : "Orders" }, { label: o.orderNumber }]} subtitle={<>{o.shopName} · {TYPE_LABEL[o.orderType]} · {formatDateTime(o.orderDate)}</>}
        actions={<span style={{ display: "inline-flex", gap: 8, flexWrap: "wrap" }}>
          {manage && o.status === "SUBMITTED" && <Button icon="check" loading={confirm.isPending} onClick={() => confirm.mutate()}>Confirm and keep stock</Button>}
          {manage && open && <Button icon="truck" onClick={() => setFulfilling(true)}>Record delivery</Button>}
          {manage && ["CONFIRMED", "PARTIALLY_DELIVERED", "DELIVERED"].includes(o.status) && !o.invoice && <LinkButton variant="secondary" to={`/invoices/new?orderId=${o.id}`} icon="file">Create invoice</LinkButton>}
          {mine && delivered && o.orderType === "CUSTOMER_ORDER" && can("return:request") && <Button variant="secondary" icon="undo" onClick={() => nav(`/returns?order=${o.id}`)}>Request return</Button>}
          {canCancel && <Button variant="danger-outline" onClick={() => setCancelling(true)}>Cancel order</Button>}
        </span>} />
      <div style={{ display: "grid", gap: 16 }}>
        <Card>
          <div style={{ padding: 16, display: "flex", gap: 12, flexWrap: "wrap", alignItems: "center" }}>
            <StateBadge status={o.status} />{o.sourceLocation && <Badge>{o.orderType === "FIELD_SALE" ? "Sold from" : "Kept at"} {o.sourceLocation}</Badge>}{o.invoice && <Link to={`/invoices/${o.invoice.id}`}><Badge tone="info">Invoice {o.invoice.invoiceNumber}</Badge></Link>}
            <span style={{ marginLeft: "auto" }}>Total <b>{rupees(o.grandTotal)}</b></span>
          </div>
          {o.cancelReason && <div style={{ padding: "0 16px 16px" }}><Banner tone="danger">Cancelled: {o.cancelReason}</Banner></div>}
          {o.notes && <div style={{ padding: "0 16px 16px" }} className="muted">Note: {o.notes}</div>}
        </Card>
        <Card>
          <CardHead title="Items" />
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Order items"><thead><tr><th>Product</th><th>Unit</th><th className="num">Pieces</th><th className="num">Delivered</th>{manage && <th className="num">Kept</th>}<th className="num">Price</th><th className="num">Total</th></tr></thead><tbody>
            {o.items.map(i => <tr key={i.id}><td className="lead">{i.productName}<div className="muted small">{i.productCode}</div></td><td data-label="Unit">{i.orderedQuantity} × {i.unitName}{i.unitPieces && i.unitPieces > 1 ? <div className="muted small">{i.unitPieces} Qty / {i.unitName}</div> : null}</td><td className="num" data-label="Pieces">{i.quantityPieces}</td><td className="num" data-label="Delivered">{i.fulfilledPieces}</td>
              {manage && <td className="num" data-label="Kept">{i.reservationStatus === "ACTIVE" ? Math.max((i.reservedPieces ?? 0) - (i.consumedPieces ?? 0) - (i.releasedPieces ?? 0), 0) : "—"}</td>}<td className="num" data-label="Price">{i.unitPrice == null ? "To be confirmed" : rupees(i.unitPrice)}</td><td className="num strong" data-label="Total">{i.lineTotal == null ? "—" : rupees(i.lineTotal)}</td></tr>)}
          </tbody></table></div>
        </Card>
        {o.fulfilments.length > 0 && <Card><CardHead title="Deliveries" /><ul className="x-list">{o.fulfilments.map(f => <li key={f.id}>{formatDateTime(f.createdAt)} · {f.pieces} pieces from {f.sourceLocation ?? f.sourceType.toLowerCase()} · {f.createdByName}</li>)}</ul></Card>}
        {manage && o.reservationEvents.length > 0 && <Card><CardHead title="Stock kept for this order" /><ul className="x-list">{o.reservationEvents.map(e => <li key={e.id}>{formatDateTime(e.createdAt)} · {e.event === "RESERVED" ? "Kept" : e.event === "RELEASED" ? "Released" : "Delivered"} {e.pieces} × {e.productName} · {e.createdByName}</li>)}</ul></Card>}
      </div>
      {cancelling && <ConfirmDialog title="Cancel this order?" confirmLabel="Cancel order" danger busy={cancel.isPending} reason={manage ? { label: "Reason", min: 3 } : undefined} onClose={() => setCancelling(false)} onConfirm={r => cancel.mutate(r)}><span>{o.orderNumber}: nothing has been delivered and any kept stock goes back on sale.</span></ConfirmDialog>}
      {fulfilling && <FulfilDialog order={o} onClose={() => setFulfilling(false)} />}
    </>
  );
}

function FulfilDialog({ order, onClose }: { order: OrderDetail; onClose: () => void }) {
  const toast = useToast(), refresh = useOrdersRefresh(), key = useActionKey();
  const [source, setSource] = useState<"GODOWN" | "VEHICLE">("GODOWN"), [vehicle, setVehicle] = useState(""), [err, setErr] = useState("");
  const todo = order.items.filter(i => i.quantityPieces - i.fulfilledPieces > 0);
  const [qty, setQty] = useState<Record<string, string>>(() => Object.fromEntries(todo.map(i => [i.id, String(i.quantityPieces - i.fulfilledPieces)])));
  const vq = useQuery({ queryKey: [ORD, "vehicles"], enabled: source === "VEHICLE", queryFn: () => api("/inventory/vehicles", {}, z.array(Vehicle)), staleTime: 30_000 });
  const save = useMutation({
    mutationFn: () => api(`/orders/${order.id}/fulfil`, { method: "POST", headers: idem(key.get()), body: JSON.stringify({ source, ...(source === "VEHICLE" ? { vehicleId: vehicle } : {}),
      lines: todo.map(i => ({ orderItemId: i.id, pieces: Number(qty[i.id] || 0) })).filter(l => l.pieces > 0) }) }, OrderDetail),
    onSuccess: () => { key.reset(); refresh(); toast.success("Delivery recorded. Stock deducted once."); onClose(); }, onError: e => { refresh(); setErr(errorText(e)); },
  });
  const submit = () => {
    setErr("");
    if (source === "VEHICLE" && !vehicle) return setErr("Choose the vehicle.");
    for (const i of todo) { const n = Number(qty[i.id] || 0), max = i.quantityPieces - i.fulfilledPieces; if (n > max) return setErr(`${i.productName}: at most ${max} pieces are left to deliver.`); }
    if (!todo.some(i => Number(qty[i.id] || 0) > 0)) return setErr("Enter how many pieces were delivered.");
    save.mutate();
  };
  return (
    <Modal title="Record delivery" onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} onClick={submit}>Record delivery</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <Banner tone="info">Stock leaves exactly once, when you record the delivery. Delivering part of an order is fine.</Banner>
        <SelectField label="Deliver from" value={source} onChange={e => { setSource(e.target.value as "GODOWN" | "VEHICLE"); key.reset(); }} options={[{ value: "GODOWN", label: "Godown (reserved stock)" }, { value: "VEHICLE", label: "A vehicle" }]} />
        {source === "VEHICLE" && <SelectField label="Vehicle" required value={vehicle} onChange={e => { setVehicle(e.target.value); key.reset(); }} placeholder="Choose a vehicle" options={(vq.data ?? []).filter(v => v.active).map(v => ({ value: v.id, label: `${v.vehicleName} · ${v.registrationNumber} · ${v.totalPieces} pcs` }))} />}
        {todo.map(i => <Field key={i.id} label={`${i.productName} (${i.quantityPieces - i.fulfilledPieces} pieces left)`} inputMode="numeric" value={qty[i.id] ?? ""} onChange={e => { key.reset(); setQty(s => ({ ...s, [i.id]: e.target.value.replace(/\D/g, "") })); }} />)}
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}
