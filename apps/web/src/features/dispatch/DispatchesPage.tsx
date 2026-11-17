import { useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate } from "../../lib/format.ts";
import { Badge, Button, Card, EmptyState, ErrorState, Field, PageHeader, Pager, SelectField, SkeletonRows } from "../../components/ui.tsx";
import { rs } from "../invoices/shared.tsx";
import { DELIVERY_LABEL, DispatchList } from "./types.ts";

const LIMIT = 25;
export const STATUS_TONE: Record<string, string> = { OUT_FOR_DELIVERY: "info", COMPLETED: "success", CANCELLED: "danger" };

export function DispatchesPage() {
  const can = useCan(), nav = useNavigate();
  const [status, setStatus] = useState(""), [search, setSearch] = useState(""), [from, setFrom] = useState(""), [to, setTo] = useState(""), [offset, setOffset] = useState(0);
  const qs = new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status ? { status } : {}), ...(search.trim() ? { search: search.trim() } : {}), ...(from ? { dateFrom: from } : {}), ...(to ? { dateTo: to } : {}) }).toString();
  const q = useQuery({ queryKey: ["dispatch", "list", qs], queryFn: () => api(`/dispatches?${qs}`, {}, DispatchList), refetchInterval: 30_000 });
  return (
    <>
      <PageHeader title="Route dispatches" subtitle="Consolidated route-sales sheets and the invoices they carry." actions={can("dispatch:manage") ? <Link className="x-btn" to="/dispatches/new">Merge Bills &amp; Prepare Route Dispatch</Link> : undefined} />
      <Card>
        <div className="x-card-pad" style={{ display: "grid", gap: 12, gridTemplateColumns: "repeat(auto-fit, minmax(170px, 1fr))" }}>
          <Field label="Search" placeholder="Dispatch no., vehicle, shop or invoice" value={search} onChange={e => { setSearch(e.target.value); setOffset(0); }} />
          <SelectField label="Status" value={status} onChange={e => { setStatus(e.target.value); setOffset(0); }} placeholder="All statuses" options={[{ value: "OUT_FOR_DELIVERY", label: "Out for delivery" }, { value: "COMPLETED", label: "Delivered" }, { value: "CANCELLED", label: "Cancelled" }]} />
          <Field label="From" type="date" value={from} onChange={e => { setFrom(e.target.value); setOffset(0); }} /><Field label="To" type="date" value={to} onChange={e => { setTo(e.target.value); setOffset(0); }} />
        </div>
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (q.data?.items ?? []).length === 0 ? (
          <EmptyState icon="truck" title="No dispatches">Prepared dispatches appear here.</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Dispatches"><thead><tr><th>Dispatch</th><th>Date</th><th>Routes</th><th>Vehicle / salesman</th><th className="num">Invoices</th><th className="num">Invoiced</th><th>Status</th><th /></tr></thead><tbody>
            {q.data!.items.map(d => (
              <tr key={d.id} onClick={() => nav(`/dispatches/${d.id}`)} style={{ cursor: "pointer" }}>
                <td className="lead"><span className="name">{d.dispatchNumber}</span></td><td data-label="Date">{formatDate(d.dispatchDate)}</td><td data-label="Routes">{d.routeNames || "—"}</td>
                <td data-label="Vehicle">{d.registrationNumber} · {d.vehicleName}<br /><span className="muted small">{d.salesmanName ?? "No salesman"}</span></td>
                <td className="num" data-label="Invoices">{d.invoiceCount}</td><td className="num" data-label="Invoiced">{rs(d.invoiceTotal)}</td>
                <td data-label="Status"><Badge tone={STATUS_TONE[d.status] as "success"}>{DELIVERY_LABEL[d.status]}</Badge></td>
                <td className="num"><Link className="x-btn secondary sm" to={`/dispatches/${d.id}`} onClick={e => e.stopPropagation()}>Open</Link></td>
              </tr>))}
          </tbody></table></div>
        )}
        {q.data && q.data.total > LIMIT && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </Card>
    </>
  );
}
