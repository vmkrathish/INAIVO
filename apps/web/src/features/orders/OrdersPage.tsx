import { mixedText, describe } from "../../lib/qty.ts";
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
import { STATUS_LABEL as DELIVERY_LABEL } from "../deliveries/types.ts";
import { idem, live, ORD, PaymentBadge, rupees, StateBadge, useActionKey, useOrdersRefresh } from "./shared.tsx";
import { activeCount, filterParams, NO_FILTERS, OrderFilters, OrderFilterValues } from "./OrderFilters.tsx";
import { ApproveDialog, ApprovedOrderCard, BillSummary, PreparationCard, RejectDialog, RepAmounts, useOrderFlow } from "./PreparationPanel.tsx";

const LIMIT = 25;
const TYPE_LABEL: Record<string, string> = { CUSTOMER_ORDER: "Customer order", FIELD_SALE: "Field sale" };
const OPEN = ["SUBMITTED", "CONFIRMED", "INVOICED", "PARTIALLY_DELIVERED"];

/** Customer "My Orders" and staff "Orders" share one list. The server limits each role to what it may see. */
export function OrdersPage() {
  const can = useCan(), manage = can("order:manage"), rep = !manage && can("order:create"), flow = useOrderFlow(), [view, setView] = useState<"ORDERS" | "RESERVATIONS">("ORDERS");
  const [tab, setTab] = useState("OPEN"), [offset, setOffset] = useState(0), [search, setSearch] = useState(""), [filters, setFilters] = useState<OrderFilterValues>(NO_FILTERS);
  const status = tab === "OPEN" || tab === "ALL" || tab === "INVOICED_TAB" ? undefined : tab;
  const q = useQuery({ queryKey: [ORD, "list", tab, offset, search, filters], queryFn: () => api(`/orders?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status ? { status } : {}), ...(search ? { search } : {}), ...filterParams(filters), ...(tab === "INVOICED_TAB" ? { invoiceStatus: "ISSUED" } : {}) })}`, {}, OrderList), ...live });
  const rows = (q.data?.items ?? []).filter(o => tab !== "OPEN" || OPEN.includes(o.status));
  return (
    <>
      <PageHeader title={manage ? "Orders" : rep ? "Route orders" : "My orders"} subtitle={manage ? "Confirm orders to keep stock for them, then deliver. Stock leaves the godown only when you record the delivery." : rep ? "Orders for all shops, plus orders you submitted or are delivering. View only: the agency reviews and prepares them." : "Your orders and their progress."}
        actions={!manage && can("order:place") ? <LinkButton to="/create-bill" icon="cart">New order</LinkButton> : flow && can("order:create") ? <LinkButton to="/create-bill" icon="plus">Create Bill</LinkButton> : undefined} />
      {manage && <div style={{ marginBottom: 12 }}><Tabs value={view} onChange={setView} tabs={[{ value: "ORDERS", label: "Orders" }, { value: "RESERVATIONS", label: "Reserved stock" }]} /></div>}
      {view === "RESERVATIONS" && manage ? <Reservations /> : (
        <Card>
          <OrderFilters value={filters} manage={manage} rep={rep} flow={flow} onApply={f => { setFilters(f); setOffset(0); }} />
          <div className="x-toolbar"><Segmented value={tab} onChange={t => { setTab(t); setOffset(0); }} options={[{ value: "OPEN", label: "Open" }, { value: "SUBMITTED", label: manage ? "Pending approval" : "New" }, ...(manage ? [{ value: "CONFIRMED", label: "Approved" }, { value: "INVOICED_TAB", label: "Invoiced" }] : []), { value: "DELIVERED", label: "Delivered" }, { value: "CANCELLED", label: "Cancelled" }, ...(flow ? [{ value: "REJECTED", label: "Rejected" }] : []), { value: "ALL", label: "All" }]} />
            {manage && <input className="x-input" aria-label="Search orders" placeholder="Search order or shop" value={search} onChange={e => { setSearch(e.target.value); setOffset(0); }} />}</div>
          {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="cart" title="No orders here">{activeCount(filters) > 0 ? "No order matches these filters. Clear them to see everything." : !manage ? "Place your first order from the shop." : "Nothing to show."}</EmptyState> : (
            manage ? <Schedule rows={rows} /> :
            <div className="x-table-wrap"><table className="x-table cards" aria-label="Orders"><thead><tr>{rep && <th>Shop</th>}<th>Order</th><th>Type</th><th className="num">Items</th><th className="num">Total</th><th>Status</th><th>Payment</th></tr></thead><tbody>
              {rows.map((o: OrderRow) => <tr key={o.id}>{rep ? <><td className="lead" data-label="Shop"><div><Link to={`/orders/${o.id}`}><b>{o.shopName ?? "Unnamed shop"}</b></Link>{o.customerCode && <div className="muted small">{o.customerCode}</div>}{o.routeName && <div className="muted small">{o.routeName}</div>}</div></td>
                <td data-label="Order"><div><Link to={`/orders/${o.id}`}>{o.orderNumber}</Link><div className="muted small">{formatDateTime(o.orderDate)}</div></div></td></>
                : <td className="lead"><Link to={`/orders/${o.id}`}>{o.orderNumber}</Link><div className="muted small">{formatDateTime(o.orderDate)}</div></td>}
                <td data-label="Type">{TYPE_LABEL[o.orderType]}</td><td className="num" data-label="Items">{o.lineCount} · {mixedText(o.cases, o.loosePieces, o.pieces)}<div className="muted small">{o.deliveryProgress ? o.deliveryProgress.deliveredPieces : o.fulfilledPieces} of {o.pieces} pcs delivered</div>{o.deliveryProgress && <div className="muted small" data-testid="order-delivery-state">{DELIVERY_LABEL[o.deliveryProgress.status] ?? o.deliveryProgress.status}</div>}</td><td className="num" data-label="Total"><OrderAmount o={o} /></td><td data-label="Status"><StateBadge status={o.status} /></td><td data-label="Payment"><PaymentBadge status={o.paymentStatus} /></td></tr>)}
            </tbody></table></div>)}
          {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
        </Card>)}
    </>
  );
}

/** The order total as the server works it out: the payable amount first, then the gross and the discount when there is one. */
function OrderAmount({ o, big }: { o: OrderRow; big?: boolean }) {
  const payable = o.payableAmount ?? o.finalAmount ?? o.grandTotal, gross = o.grossAmount ?? o.grandTotal, off = Number(o.discountAmount ?? 0);
  const percent = "discountType" in o && o.discountType === "PERCENT" ? ` (${Number((o as { discountValue?: unknown }).discountValue)}%)` : "";
  const roundOff = off > 0 ? Number(payable) - (Number(gross) - off) : 0;
  return (
    <div>
      <b style={big ? { fontSize: 22 } : undefined}>{rupees(payable)}</b>
      {off > 0 && <><div className="muted small">Gross {rupees(gross)}</div><div className="muted small">Discount{percent} − {rupees(o.discountAmount)}</div>
        {Math.abs(roundOff) >= 0.005 && <div className="muted small">Round off {roundOff < 0 ? "−" : "+"} {rupees(Math.abs(roundOff).toFixed(2))}</div>}</>}
    </div>
  );
}

/** The agency's Order Schedule: who ordered what, the amounts, who approved it and the invoice. Every figure is the server's. */
function Schedule({ rows }: { rows: OrderRow[] }) {
  return (
    <div className="x-table-wrap"><table className="x-table cards" aria-label="Orders"><thead><tr><th>Order</th><th>Shop</th><th>Products</th><th className="num">Amount</th><th>Approval</th><th>Invoice</th></tr></thead><tbody>
      {rows.map(o => { const items = o.itemSummary ?? [];
        return (
          <tr key={o.id}>
            <td className="lead"><Link to={`/orders/${o.id}`}>{o.orderNumber}</Link><div className="muted small">{formatDateTime(o.orderDate)}</div><div className="muted small">{TYPE_LABEL[o.orderType]}</div>{(o.origin || o.createdByName) && <div className="muted small" data-testid="row-source">{sourceText(o)}</div>}</td>
            <td data-label="Shop">{o.shopName}{o.customerPhone && <div className="small"><a href={`tel:${o.customerPhone}`}>{o.customerPhone}</a></div>}{o.routeName && <div className="muted small">{o.routeName}</div>}</td>
            <td data-label="Products">{items.slice(0, 3).map((t, n) => <div key={n} className="small">{t}</div>)}{items.length > 3 && <div className="muted small">+{items.length - 3} more</div>}
              <div className="muted small">{o.lineCount} · {mixedText(o.cases, o.loosePieces, o.pieces)} · {o.deliveryProgress ? o.deliveryProgress.deliveredPieces : o.fulfilledPieces} of {o.pieces} pcs delivered</div></td>
            <td className="num" data-label="Amount"><OrderAmount o={o} /></td>
            <td data-label="Approval"><StateBadge status={o.status} />{o.confirmedByName && <div className="muted small">{o.confirmedByName}{o.confirmedAt ? ` · ${formatDateTime(o.confirmedAt)}` : ""}</div>}</td>
            <td data-label="Invoice">{o.invoiceNumber ? <><div>{o.invoiceNumber}</div>{o.paymentStatus && <PaymentBadge status={o.paymentStatus} />}</> : <span className="muted small">Not invoiced</span>}</td>
          </tr>); })}
    </tbody></table></div>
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
            <td className="num" data-label="Reserved">{describe(r.reservedPieces, r.casePieces)}</td><td className="num" data-label="Delivered">{describe(r.consumedPieces, r.casePieces)}</td><td className="num" data-label="Released">{describe(r.releasedPieces, r.casePieces)}</td><td data-label="Status"><StateBadge status={r.status} /></td></tr>)}
        </tbody></table></div>)}
    </Card>
  );
}

/** Where the order is, in plain steps. Staff also see who did each step and when; everyone else sees only the steps. Every fact is the server's. */
function OrderProgress({ o, manage }: { o: OrderDetail; manage: boolean }) {
  const approved = !!o.confirmedAt || ["CONFIRMED", "INVOICED", "PARTIALLY_DELIVERED", "DELIVERED"].includes(o.status);
  const invoiced = o.invoice?.status === "ISSUED" || ["INVOICED", "PARTIALLY_DELIVERED", "DELIVERED"].includes(o.status);
  const delivered = o.status === "DELIVERED";
  const steps: [string, boolean, string | null][] = o.status === "REJECTED" ? [["Submitted", true, null], ["Rejected", true, manage && o.rejectedByName ? `by ${o.rejectedByName}${o.rejectedAt ? ` · ${formatDateTime(o.rejectedAt)}` : ""}` : null]]
    : o.status === "CANCELLED" ? [["Submitted", true, null], ["Cancelled", true, null]]
    : [["Submitted", true, null], ["Approved", approved, manage && approved && o.confirmedByName ? `by ${o.confirmedByName}${o.confirmedAt ? ` · ${formatDateTime(o.confirmedAt)}` : ""}` : null], ["Invoice issued", invoiced, null], ["Delivered", delivered, null]];
  return (
    <ol aria-label="Order progress" style={{ display: "flex", gap: 14, flexWrap: "wrap", listStyle: "none", margin: 0, padding: "0 16px 12px" }}>
      {steps.map(([label, on, who]) => <li key={label} data-done={on ? "1" : "0"} style={{ opacity: on ? 1 : 0.5 }}><b>{on ? "✓ " : "○ "}{label}</b>{who && <div className="muted small">{who}</div>}</li>)}
    </ol>
  );
}

const SOURCE: Record<string, string> = { CUSTOMER: "Customer order", OFFICE: "Office order", SALESMAN: "Salesman order" };
const sourceText = (o: { origin?: string | null; createdByName?: string | null }) => [o.origin ? SOURCE[o.origin] ?? o.origin : null, o.createdByName ? `placed by ${o.createdByName}` : null].filter(Boolean).join(" · ");

export function OrderDetailPage() {
  const { id = "" } = useParams(), can = useCan(), manage = can("order:manage"), toast = useToast(), refresh = useOrdersRefresh(), nav = useNavigate();
  const [cancelling, setCancelling] = useState(false), [fulfilling, setFulfilling] = useState(false), [rejecting, setRejecting] = useState(false), [approving, setApproving] = useState(false), flow = useOrderFlow();
  const q = useQuery({ queryKey: [ORD, "detail", id], queryFn: () => api(`/orders/${id}`, {}, OrderDetail), ...live });
  const act = (path: string, body: unknown, ok: string) => api(`/orders/${id}/${path}`, { method: "POST", body: JSON.stringify(body) }, OrderDetail).then(r => { refresh(); toast.success(ok); return r; });
  const cancel = useMutation({ mutationFn: (reason?: string) => act("cancel", { reason }, "Order cancelled. Any kept stock was released."), onSuccess: () => setCancelling(false), onError: e => { refresh(); setCancelling(false); toast.error(errorText(e)); } });
  if (q.isLoading) return <SkeletonRows onRetry={() => q.refetch()} />;
  if (q.isError || !q.data) return <ErrorState error={q.error} onRetry={() => q.refetch()} />;
  const o = q.data, open = ["CONFIRMED", "INVOICED", "PARTIALLY_DELIVERED"].includes(o.status), mine = !manage, rep = mine && can("order:create");
  const canCancel = can("order:cancel") && (manage ? ["SUBMITTED", "CONFIRMED"].includes(o.status) : o.status === "SUBMITTED" && o.orderType === "CUSTOMER_ORDER");   // a salesman never cancels (the server refuses it too)
  const delivered = o.fulfilledPieces > 0;
  const invoiced = !!o.invoice && ["DRAFT", "CANCELLED"].every(s => s !== o.invoice?.status);   // goods are handed over only against an issued invoice
  const prep = !o.lockedAt && flow && manage && o.orderType === "CUSTOMER_ORDER" && ["CONFIRMED", "INVOICED"].includes(o.status) && o.fulfilledPieces === 0;
  const orderLinked = !!o.preparationStatus;   // an order in the preparation flow bills through its preparation, not through the generic invoice button
  return (
    <>
      <PageHeader title={o.orderNumber} crumbs={[{ to: "/orders", label: can("order:place") ? "My orders" : manage ? "Orders" : "Route orders" }, { label: o.orderNumber }]} subtitle={<>{o.shopName}{o.customerPhone ? ` · ${o.customerPhone}` : ""}{o.routeName ? ` · ${o.routeName}` : ""} · {TYPE_LABEL[o.orderType]} · {formatDateTime(o.orderDate)}</>}
        actions={<span style={{ display: "inline-flex", gap: 8, flexWrap: "wrap" }}>
          {manage && o.editable && <LinkButton variant="secondary" to={`/orders/${o.id}/edit`} icon="file">Edit order</LinkButton>}
          {manage && o.status === "SUBMITTED" && <Button icon="check" onClick={() => setApproving(true)}>Approve order</Button>}
          {manage && open && <Button icon="truck" disabled={!invoiced} title={invoiced ? undefined : "Issue the invoice first"} onClick={() => setFulfilling(true)}>Record delivery</Button>}
          {manage && !orderLinked && !flow && ["CONFIRMED", "PARTIALLY_DELIVERED", "DELIVERED"].includes(o.status) && !o.invoice && <LinkButton variant="secondary" to={`/invoices/new?orderId=${o.id}`} icon="file">Create invoice</LinkButton>}
          {mine && delivered && o.orderType === "CUSTOMER_ORDER" && can("return:request") && <Button variant="secondary" icon="undo" onClick={() => nav(`/returns?order=${o.id}`)}>Request return</Button>}
          {flow && manage && o.status === "SUBMITTED" && o.orderType === "CUSTOMER_ORDER" && <Button variant="danger-outline" onClick={() => setRejecting(true)}>Reject order</Button>}
          {canCancel && <Button variant="danger-outline" onClick={() => setCancelling(true)}>Cancel order</Button>}
        </span>} />
      <div style={{ display: "grid", gap: 16 }}>
        <Card>
          <div style={{ padding: 16, display: "flex", gap: 12, flexWrap: "wrap", alignItems: "center" }}>
            <StateBadge status={o.status} />{o.sourceLocation && <Badge>{o.orderType === "FIELD_SALE" ? "Sold from" : "Kept at"} {o.sourceLocation}</Badge>}{o.invoice && <Link to={`/invoices/${o.invoice.id}`}><Badge tone="info">Invoice {o.invoice.invoiceNumber}</Badge></Link>}{o.deliveryProgress && (can("delivery:read") ? <Link to={`/deliveries/${o.deliveryProgress.deliveryId}`}>{deliveryBadge(o)}</Link> : deliveryBadge(o))}{o.orderType === "CUSTOMER_ORDER" && o.paymentStatus && <span data-testid="payment-status" className="muted small">Payment: <PaymentBadge status={o.paymentStatus} /></span>}
            {!rep && <div style={{ marginLeft: "auto", textAlign: "right" }} data-testid="order-total"><span className="muted small">{Number(o.discountAmount ?? 0) > 0 ? "Payable" : "Total"}</span><OrderAmount o={o} big /></div>}
          </div>
          <OrderProgress o={o} manage={manage} />
          {manage && open && !invoiced && <div style={{ padding: "0 16px 16px" }} className="muted small">Issue the invoice first to record delivery.</div>}
          {manage && (o.origin || o.createdByName) && <div style={{ padding: "0 16px 16px" }} className="muted small" data-testid="order-source">{sourceText(o)}</div>}
          {o.replacesOrderNumber && <div style={{ padding: "0 16px 16px" }} className="muted small">Replaces {o.replacesOrderNumber}</div>}
          {o.replacedByOrderNumber && <div style={{ padding: "0 16px 16px" }} className="muted small">Replaced by {o.replacedByOrderNumber}</div>}
          {manage && o.status === "SUBMITTED" && o.pendingDiscountRequest && <div style={{ padding: "0 16px 16px" }}><Banner tone="warn">A {o.pendingDiscountRequest.discountType === "PERCENT" ? `${Number(o.pendingDiscountRequest.discountValue)}%` : rupees(o.pendingDiscountRequest.discountValue)} discount is waiting for the administrator, who applies it by approving the order.</Banner></div>}
          {manage && o.staffNote && <div style={{ padding: "0 16px 16px" }} className="muted small">Internal note: {o.staffNote}</div>}
          {o.cancelReason && <div style={{ padding: "0 16px 16px" }}><Banner tone="danger">Cancelled: {o.cancelReason}</Banner></div>}
          {o.status === "REJECTED" && <div style={{ padding: "0 16px 16px" }}><Banner tone="danger">Rejected{o.rejectionReason ? `: ${o.rejectionReason}` : "."}</Banner></div>}
          {manage && o.internal?.internalRejectionNote && <div style={{ padding: "0 16px 16px" }} className="muted small">Internal note: {o.internal.internalRejectionNote}</div>}
          {o.notes && <div style={{ padding: "0 16px 16px" }} className="muted">Note: {o.notes}</div>}
        </Card>
        {manage && o.lockedAt && o.status !== "CANCELLED" && <ApprovedOrderCard o={o} />}
        <Card>
          <CardHead title="Items" />
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Order items"><thead><tr><th>Product</th><th>Unit</th><th className="num">Quantity</th>{o.preparationStatus === "PREPARED" && <th className="num">Prepared</th>}<th className="num">{o.deliveryProgress ? "Released" : "Delivered"}</th>{manage && <th className="num">Kept</th>}<th className="num">Price</th><th className="num">Total</th></tr></thead><tbody>
            {o.items.map(i => <tr key={i.id}><td className="lead">{i.productName}<div className="muted small">{i.productCode}</div></td><td data-label="Unit">{i.orderedQuantity} × {i.unitName}{i.unitPieces && i.unitPieces > 1 ? <div className="muted small">{i.unitPieces} Qty / {i.unitName}</div> : null}</td><td className="num" data-label="Quantity">{describe(i.quantityPieces, i.casePieces)}</td>{o.preparationStatus === "PREPARED" && <td className="num" data-label="Prepared">{describe(i.preparedPieces ?? i.quantityPieces, i.casePieces)}</td>}<td className="num" data-label="Delivered">{describe(i.fulfilledPieces, i.casePieces)}</td>
              {manage && <td className="num" data-label="Kept">{i.reservationStatus === "ACTIVE" ? Math.max((i.reservedPieces ?? 0) - (i.consumedPieces ?? 0) - (i.releasedPieces ?? 0), 0) : "—"}</td>}<td className="num" data-label="Price">{i.unitPrice == null ? "To be confirmed" : rupees(i.unitPrice)}</td><td className="num strong" data-label="Total">{i.lineTotal == null ? "—" : rupees(i.lineTotal)}</td></tr>)}
          </tbody></table></div>
        </Card>
        {rep && <RepAmounts o={o} />}
        {prep && <PreparationCard key={`${o.id}:${o.billingRev ?? 0}:${o.preparationStatus ?? "none"}:${o.discountConfirmed ? 1 : 0}:${o.invoice?.id ?? ""}`} o={o} />}
        {!prep && <BillSummary o={o} />}
        {!!o.editHistory?.length && <Card><CardHead title="Edit history" sub="Changes made before approval. Removed lines are kept here." />
          <ul className="x-list" style={{ padding: 16 }}>{o.editHistory.map(h => <li key={h.at}><b>{new Date(h.at).toLocaleString("en-IN")}{h.by ? ` · ${h.by}` : ""}</b>
            {h.entries.map(e => <div key={e} className="small">{e}</div>)}{h.entries.length === 0 && <div className="small muted">Notes only.</div>}</li>)}</ul></Card>}
        {o.fulfilments.length > 0 && <Card><CardHead title="Deliveries" /><ul className="x-list">{o.fulfilments.map(f => <li key={f.id}>{formatDateTime(f.createdAt)} · {f.pieces} pieces from {f.sourceLocation ?? f.sourceType.toLowerCase()} · {f.createdByName}</li>)}</ul></Card>}
        {manage && o.reservationEvents.length > 0 && <Card><CardHead title="Stock kept for this order" /><ul className="x-list">{o.reservationEvents.map(e => <li key={e.id}>{formatDateTime(e.createdAt)} · {e.event === "RESERVED" ? "Kept" : e.event === "RELEASED" ? "Released" : "Delivered"} {e.pieces} × {e.productName} · {e.createdByName}</li>)}</ul></Card>}
      </div>
      {cancelling && <ConfirmDialog title="Cancel this order?" confirmLabel="Cancel order" danger busy={cancel.isPending} reason={manage ? { label: "Reason", min: 3 } : undefined} onClose={() => setCancelling(false)} onConfirm={r => cancel.mutate(r)}><span>{o.orderNumber}: nothing has been delivered and any kept stock goes back on sale.</span></ConfirmDialog>}
      {fulfilling && <FulfilDialog order={o} onClose={() => setFulfilling(false)} />}
      {rejecting && <RejectDialog order={o} onClose={() => setRejecting(false)} />}
      {approving && <ApproveDialog order={o} onClose={() => setApproving(false)} />}
    </>
  );
}

function FulfilDialog({ order, onClose }: { order: OrderDetail; onClose: () => void }) {
  const toast = useToast(), refresh = useOrdersRefresh(), key = useActionKey();
  const [source, setSource] = useState<"GODOWN" | "VEHICLE">("GODOWN"), [vehicle, setVehicle] = useState(""), [err, setErr] = useState("");
  const target = (i: OrderDetail["items"][number]) => i.preparedPieces ?? i.quantityPieces;   // delivery follows the prepared quantity once the order is prepared
  const todo = order.items.filter(i => target(i) - i.fulfilledPieces > 0);
  const [qty, setQty] = useState<Record<string, string>>(() => Object.fromEntries(todo.map(i => [i.id, String(target(i) - i.fulfilledPieces)])));
  const vq = useQuery({ queryKey: [ORD, "vehicles"], enabled: source === "VEHICLE", queryFn: () => api("/inventory/vehicles", {}, z.array(Vehicle)), staleTime: 30_000 });
  const save = useMutation({
    mutationFn: () => api(`/orders/${order.id}/fulfil`, { method: "POST", headers: idem(key.get()), body: JSON.stringify({ source, ...(source === "VEHICLE" ? { vehicleId: vehicle } : {}),
      lines: todo.map(i => ({ orderItemId: i.id, pieces: Number(qty[i.id] || 0) })).filter(l => l.pieces > 0) }) }, OrderDetail),
    onSuccess: () => { key.reset(); refresh(); toast.success("Delivery recorded. Stock deducted once."); onClose(); }, onError: e => { refresh(); setErr(errorText(e)); },
  });
  const submit = () => {
    setErr("");
    if (source === "VEHICLE" && !vehicle) return setErr("Choose the vehicle.");
    for (const i of todo) { const n = Number(qty[i.id] || 0), max = target(i) - i.fulfilledPieces; if (n > max) return setErr(`${i.productName}: at most ${max} pieces are left to deliver.`); }
    if (!todo.some(i => Number(qty[i.id] || 0) > 0)) return setErr("Enter how many pieces were delivered.");
    save.mutate();
  };
  return (
    <Modal title="Record delivery" onClose={onClose} wide footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} onClick={submit}>Record delivery</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <Banner tone="info">Stock leaves exactly once, when you record the delivery. Delivering part of an order is fine.</Banner>
        <SelectField label="Deliver from" value={source} onChange={e => { setSource(e.target.value as "GODOWN" | "VEHICLE"); key.reset(); }} options={[{ value: "GODOWN", label: "Godown (reserved stock)" }, { value: "VEHICLE", label: "A vehicle" }]} />
        {source === "VEHICLE" && <SelectField label="Vehicle" required value={vehicle} onChange={e => { setVehicle(e.target.value); key.reset(); }} placeholder="Choose a vehicle" options={(vq.data ?? []).filter(v => v.active).map(v => ({ value: v.id, label: `${v.vehicleName} · ${v.registrationNumber} · ${v.totalPieces} pcs` }))} />}
        {todo.map(i => <Field key={i.id} label={`${i.productName} (${describe(target(i) - i.fulfilledPieces, i.casePieces)} left)`} inputMode="numeric" value={qty[i.id] ?? ""} onChange={e => { key.reset(); setQty(s => ({ ...s, [i.id]: e.target.value.replace(/\D/g, "") })); }} />)}
        {err && <small className="x-err" role="alert">{err}</small>}
      </div>
    </Modal>
  );
}

/** What reached the door (delivery records), next to the order status, which only says the office released the stock. */
function deliveryBadge(o: OrderDetail) {
  const d = o.deliveryProgress!;
  return <Badge tone={d.deliveredPieces >= o.pieces ? "success" : d.status === "OUT_FOR_DELIVERY" ? "info" : "warn"}>Delivery {d.deliveryNumber}: {DELIVERY_LABEL[d.status] ?? d.status} · {d.deliveredPieces}/{o.pieces} pcs delivered{o.fulfilledPieces !== d.deliveredPieces ? ` · ${o.fulfilledPieces} released from stock` : ""}</Badge>;
}
