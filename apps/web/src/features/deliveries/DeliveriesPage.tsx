import { mixedText } from "../../lib/qty.ts";
import { useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, money } from "../../lib/format.ts";
import { Banner, Button, Card, EmptyState, ErrorState, errorText, Field, PageHeader, Pager, SkeletonRows, Tabs, useToast } from "../../components/ui.tsx";
import { DeliveryState, DLV, useDeliveriesRefresh } from "./shared.tsx";
import { deliveryError } from "./errors.ts";
import { z } from "zod";
import { DeliveryCounts, DeliveryList, OrderReminderList, PAY_STATUS_LABEL } from "./types.ts";

const RunResult = z.object({ created: z.number().int(), deliveries: z.number().int().optional(), orders: z.number().int().optional() });

const LIMIT = 25;
type Tab = "active" | "review" | "delivered" | "all";

/** Staff monitor every delivery and review the ones that used all their attempts; a salesman sees only the deliveries assigned to him. */
export function DeliveriesPage() {
  const can = useCan(), nav = useNavigate(), toast = useToast(), refresh = useDeliveriesRefresh();
  const staff = can("delivery:review");
  const [tab, setTab] = useState<Tab>("active"), [search, setSearch] = useState(""), [offset, setOffset] = useState(0);
  const counts = useQuery({ queryKey: [DLV, "counts"], queryFn: () => api("/deliveries/counts", {}, DeliveryCounts), refetchInterval: 30_000, retry: false });
  const qs = new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(tab !== "all" ? { stage: tab } : {}), ...(search.trim() ? { search: search.trim() } : {}) });
  const list = useQuery({ queryKey: [DLV, "list", qs.toString()], queryFn: () => api(`/deliveries?${qs}`, {}, DeliveryList), refetchInterval: 30_000 });
  const orderRem = useQuery({ queryKey: [DLV, "order-reminders"], queryFn: () => api("/deliveries/order-reminders", {}, OrderReminderList), enabled: staff, refetchInterval: 60_000, retry: false });
  const ackOrder = useMutation({ mutationFn: (id: string) => api(`/deliveries/order-reminders/${id}/acknowledge`, { method: "POST" }, OrderReminderList), onSuccess: () => { toast.success("Reminder acknowledged. The order is still waiting for a dispatch."); refresh(); }, onError: e => toast.error(errorText(e)) });
  const run = useMutation({ mutationFn: () => api("/deliveries/reminders/run", { method: "POST" }, RunResult), onSuccess: r => { toast.success(`Reminder check done (${r.created} new)`); refresh(); }, onError: e => toast.error(errorText(e)) });
  const c = counts.data, total = list.data?.total ?? 0;
  const searched = search.trim() !== "", moduleEmpty = !searched && (c ? c.total === 0 : tab === "all");
  const title = staff ? "Deliveries" : "My deliveries";
  return (
    <>
      <PageHeader title={title} subtitle={staff ? "Every invoice stop on a dispatch, its attempts and what still needs the office." : "The deliveries assigned to you. Record what happened at each shop."}
        actions={staff ? <Button variant="secondary" loading={run.isPending} onClick={() => run.mutate()}>Run reminder check</Button> : undefined} />
      <Tabs value={tab} onChange={t => { setTab(t); setOffset(0); }} tabs={[{ value: "active", label: `Active${c?.active ? ` (${c.active})` : ""}` }, ...(staff ? [{ value: "review" as Tab, label: `Needs review${c?.review ? ` (${c.review})` : ""}` }] : []),
        { value: "delivered", label: "Delivered" }, { value: "all", label: "All" }]} />
      {staff && (c?.review ?? 0) > 0 && <Banner tone="warn"><b>{c!.review}</b> deliver{c!.review === 1 ? "y has" : "ies have"} used every attempt. Open {c!.review === 1 ? "it" : "each"} to allow another attempt or close it.</Banner>}
      {(c?.remindersOpen ?? 0) > 0 && staff && <Banner tone="info"><b>{c!.remindersOpen}</b> pending deliver{c!.remindersOpen === 1 ? "y has" : "ies have"} a reminder waiting. Acknowledging a reminder does not complete the delivery.</Banner>}
      {staff && (orderRem.data?.total ?? 0) > 0 && (
        <Card>
          <div className="x-card-pad">
            <b>Confirmed orders waiting for a dispatch ({orderRem.data!.total})</b>
            <div className="muted small">These orders were placed on an earlier day and are not on a dispatch yet. They stop here as soon as the order is dispatched, delivered or cancelled.</div>
          </div>
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Orders waiting for a dispatch"><thead><tr><th>Order</th><th>Shop</th><th>Placed</th><th>Reminder</th><th /></tr></thead><tbody>
            {orderRem.data!.items.map(o => (
              <tr key={o.orderId}>
                <td className="lead"><span className="name">{o.orderNumber}</span></td><td data-label="Shop">{o.shopName}</td><td data-label="Placed">{formatDate(o.orderDate)}</td>
                <td data-label="Reminder">#{o.sequence} · {o.status === "ACKNOWLEDGED" ? "Acknowledged" : "Waiting for you"}</td>
                <td className="num">{o.status === "SENT" && <Button variant="secondary" sm loading={ackOrder.isPending && ackOrder.variables === o.orderId} onClick={() => ackOrder.mutate(o.orderId)}>Acknowledge</Button>}</td>
              </tr>))}
          </tbody></table></div>
        </Card>
      )}
      <Card>
        <div className="x-card-pad" style={{ display: "grid", gap: 12, gridTemplateColumns: "repeat(auto-fit, minmax(200px, 1fr))" }}>
          <Field label="Search" placeholder="Delivery, invoice, shop or dispatch" value={search} onChange={e => { setSearch(e.target.value); setOffset(0); }} />
        </div>
        {list.isLoading ? <SkeletonRows onRetry={() => list.refetch()} /> : list.isError ? <ErrorState error={deliveryError(list.error)} onRetry={() => list.refetch()} /> : total === 0 ? (
          <EmptyState icon="truck" title={searched ? "No deliveries match your search." : moduleEmpty ? "No deliveries yet." : "No deliveries match the selected filters."}>
            {searched ? "Try a different delivery number, invoice, shop or dispatch." : moduleEmpty ? "Deliveries are created when invoices are put out for delivery on a route dispatch." : tab === "review" ? "Deliveries that used all their attempts appear here." : "Try another tab to see the rest."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Deliveries"><thead><tr><th>Delivery</th><th>Shop</th><th>Dispatch</th>{staff && <th>Salesman</th>}<th className="num">Invoice</th><th>Payment</th><th className="num">Delivered</th><th>Attempts</th><th>State</th><th /></tr></thead><tbody>
            {list.data!.items.map(d => (
              <tr key={d.id} onClick={() => nav(`/deliveries/${d.id}`)} style={{ cursor: "pointer" }}>
                <td className="lead"><span className="name">{d.deliveryNumber}</span><div className="muted small">{d.invoiceNumber ?? "—"}</div></td>
                <td data-label="Shop">{d.shopName}</td><td data-label="Dispatch">{d.dispatchNumber ? <>{d.dispatchNumber}<div className="muted small">{d.dispatchDate ? formatDate(d.dispatchDate) : ""}</div></> : <span className="muted">Waiting for a dispatch</span>}</td>
                {staff && <td data-label="Salesman">{d.salesmanName ?? "—"}</td>}
                <td className="num" data-label="Invoice">{d.invoiceTotal ? money(d.invoiceTotal) : "—"}</td><td data-label="Payment">{d.paymentStatus ? (PAY_STATUS_LABEL[d.paymentStatus] ?? d.paymentStatus) : "—"}{Number(d.collectedPending ?? 0) > 0 && <div className="muted small">{money(d.collectedPending)} awaiting verification</div>}</td>
                <td className="num" data-label="Delivered">{mixedText(d.deliveredCases, d.deliveredLoosePieces, d.deliveredPieces)}<div className="muted small">of {mixedText(d.totalCases, d.totalLoosePieces, d.totalPieces)}</div></td><td data-label="Attempts">{d.attemptsUsed} of {d.attemptLimit}</td>
                <td data-label="State"><DeliveryState status={d.status} review={d.reviewRequired} closed={!!d.closedAt} /></td>
                <td className="num"><Link className="x-btn secondary sm" to={`/deliveries/${d.id}`} onClick={e => e.stopPropagation()}>Open</Link></td>
              </tr>))}
          </tbody></table></div>
        )}
        {total > LIMIT && <Pager offset={offset} limit={LIMIT} total={total} onPage={setOffset} />}
      </Card>
    </>
  );
}
