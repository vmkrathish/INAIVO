import { useState } from "react";
import { Link, useParams } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { VehicleHistory } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, formatDateTime } from "../../lib/format.ts";
import { Card, CardHead, EmptyState, ErrorState, Field, PageHeader, SkeletonRows, StatusBadge } from "../../components/ui.tsx";
import { INV, live } from "./shared.tsx";

type Line = VehicleHistory["days"][number]["loads"][number]["items"][number];
const count = (n: number | null) => (n === null ? "Not available" : `${n.toLocaleString("en-IN")} pcs`);
const qty = (l: Line) => {
  if (!l.perCase || l.perCase < 2) return `${l.pieces} pcs`;
  const cases = Math.floor(l.pieces / l.perCase), loose = l.pieces % l.perCase;
  return [cases ? `${cases} case${cases === 1 ? "" : "s"}` : "", loose || !cases ? `${loose} pcs` : ""].filter(Boolean).join(" + ");
};
const Lines = ({ items }: { items: Line[] }) => <ul style={{ margin: "6px 0", paddingLeft: 18 }}>{items.map((l, i) => <li key={i}>{l.name}{l.complimentary ? " (complimentary)" : ""}: <b>{qty(l)}</b></li>)}</ul>;

/** Day-by-day history of one vehicle. Quantities only: no prices or amounts. The server decides who may read it. */
export function VehicleHistoryPage() {
  const { id = "" } = useParams(), can = useCan(), [day, setDay] = useState("");
  const q = useQuery({ queryKey: [INV, "history", id, day], queryFn: () => api(`/inventory/vehicles/${id}/history${day ? `?from=${day}&to=${day}` : ""}`, {}, VehicleHistory), ...live });
  const d = q.data;
  return (
    <>
      <PageHeader title="Vehicle history" subtitle={d ? `${d.vehicle.vehicleName} · ${d.vehicle.registrationNumber}` : "Loading, sales and returns, day by day"} />
      <div style={{ marginBottom: 14, maxWidth: 260 }}><Field label="Date (empty: last 31 days)" type="date" value={day} onChange={e => setDay(e.target.value)} /></div>
      {q.isLoading ? <Card><SkeletonRows onRetry={() => q.refetch()} /></Card> : q.isError ? <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card> : !d ? null : (
        <div className="x-stack">
          <p><b>{d.salesmen.length ? `Assigned now: ${d.salesmen.map(s => s.name).join(", ")}` : "No salesman assigned now"}</b></p>
          {d.days.length === 0 && <Card><EmptyState icon="truck" title="No activity">Nothing was loaded, sold or returned on this vehicle in these days.</EmptyState></Card>}
          {d.days.map(x => { const s = x.summary; return (
            <Card key={x.date}>
              <CardHead title={formatDate(x.date)} />
              <dl style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))", gap: 10 }}>
                {([["Opening stock", s.openingPieces], ["Loaded", s.loadedPieces], ["Sold from vehicle", s.soldPieces], ["Billed on dispatch", s.dispatchBilledPieces], ["Complimentary", s.complimentaryPieces], ["Unloaded", s.unloadedPieces], ["Closing stock", s.closingPieces]] as const)
                  .map(([k, v]) => <div key={k}><dt className="muted small">{k}</dt><dd style={{ margin: 0, fontWeight: 600 }}>{count(v)}</dd></div>)}
              </dl>
              {s.closingPieces === null && <p className="muted small">Sold and closing stock are not available: some dispatch bills of this day are not recorded in the vehicle stock.</p>}
              {x.loads.map(l => (
                <details key={l.id}><summary><b>{l.direction === "UNLOAD" ? "Unloading" : "Loading"} {l.number}</b> · {formatDateTime(l.at)} <StatusBadge status={l.status} /></summary>
                  <p className="muted small">Created by {l.createdBy}{l.approvedBy ? ` · Approved by ${l.approvedBy}` : ""}</p><Lines items={l.items} /></details>))}
              {x.bills.map(b => (
                <details key={b.invoiceId}><summary><b>{b.shop}</b> · Bill {b.invoiceNumber} · {b.dispatchNumber} <StatusBadge status={b.status} /></summary>
                  <p className="muted small">Salesman {b.salesman ?? "—"}{b.orderNumber ? ` · Order ${b.orderNumber}` : ""}</p><Lines items={b.items} />
                  <p>{can("invoice:read") && <Link to={`/invoices/${b.invoiceId}`}>View bill</Link>} {can("order:read") && b.orderId && <Link to={`/orders/${b.orderId}`}>Open order</Link>}</p></details>))}
              {x.orders.map(o => (
                <details key={o.orderId}><summary><b>{o.shop}</b> · Order {o.orderNumber} · {formatDateTime(o.at)} <StatusBadge status={o.status} /></summary>
                  <p className="muted small">Salesman {o.salesman ?? "—"}</p><Lines items={o.items} />
                  <p>{can("order:read") && <Link to={`/orders/${o.orderId}`}>Open order</Link>} {can("invoice:read") && o.invoices.map(i => <Link key={i.invoiceId} to={`/invoices/${i.invoiceId}`}>View bill {i.invoiceNumber}</Link>)}</p></details>))}
            </Card>); })}
        </div>)}
    </>
  );
}
