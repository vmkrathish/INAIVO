import { describe } from "../../lib/qty.ts";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useSearchParams } from "react-router-dom";
import { z } from "zod";
import { Location, MovementList } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Card, EmptyState, ErrorState, Field, PageHeader, Pager, SelectField, SkeletonRows } from "../../components/ui.tsx";
import { INV, live, movementLabel, useApprovedProducts } from "./shared.tsx";
import { locationLabel } from "../../lib/locationName.ts";

const LIMIT = 50;
const TYPES = ["INWARD_APPROVED", "VEHICLE_LOAD_OUT", "VEHICLE_LOAD_IN", "VEHICLE_UNLOAD_OUT", "VEHICLE_UNLOAD_IN", "DAMAGE_WRITE_OFF", "SHORTAGE_WRITE_OFF", "CORRECTION_ADD", "CORRECTION_REMOVE"];

/** The ledger: every change to stock, newest first. It is read-only; nothing here can be edited. */
export function MovementsPage() {
  const [params] = useSearchParams();
  const [product, setProduct] = useState(params.get("productId") ?? ""), [location, setLocation] = useState(""), [type, setType] = useState(""), [from, setFrom] = useState(""), [to, setTo] = useState(""), [offset, setOffset] = useState(0);
  const products = useApprovedProducts();
  const locs = useQuery({ queryKey: [INV, "locations"], queryFn: () => api("/inventory/locations", {}, z.array(Location)), staleTime: 60_000 });
  const bad = !!from && !!to && from > to;
  const q = useQuery({
    queryKey: [INV, "movements", product, location, type, from, to, offset], enabled: !bad,
    queryFn: () => api(`/inventory/movements?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(product ? { productId: product } : {}), ...(location ? { locationId: location } : {}), ...(type ? { type } : {}), ...(from ? { from } : {}), ...(to ? { to } : {}) })}`, {}, MovementList),
    ...live,
  });
  const reset = <T,>(set: (v: T) => void) => (v: T) => { set(v); setOffset(0); };
  const rows = q.data?.items ?? [];
  return (
    <>
      <PageHeader title="Stock Movements" subtitle="The permanent record of every change to stock. Entries are never edited or deleted: a mistake is fixed by a new, approved adjustment." />
      <Card>
        <div className="x-toolbar" style={{ alignItems: "flex-end" }}>
          <div style={{ minWidth: 200, flex: "1 1 200px" }}><SelectField label="Product" value={product} onChange={e => reset(setProduct)(e.target.value)} placeholder="All products" options={(products.data ?? []).map(p => ({ value: p.id, label: p.name }))} /></div>
          <div style={{ minWidth: 170, flex: "1 1 170px" }}><SelectField label="Location" value={location} onChange={e => reset(setLocation)(e.target.value)} placeholder="All locations" options={(locs.data ?? []).map(l => ({ value: l.id, label: locationLabel(l.name) }))} /></div>
          <div style={{ minWidth: 170, flex: "1 1 170px" }}><SelectField label="Type" value={type} onChange={e => reset(setType)(e.target.value)} placeholder="All types" options={TYPES.map(t => ({ value: t, label: movementLabel(t) }))} /></div>
          <div style={{ flex: "0 1 150px" }}><Field label="From" type="date" value={from} onChange={e => reset(setFrom)(e.target.value)} /></div>
          <div style={{ flex: "0 1 150px" }}><Field label="To" type="date" value={to} onChange={e => reset(setTo)(e.target.value)} error={bad ? "The end date is before the start date" : undefined} /></div>
        </div>
        {q.isLoading && !bad ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="repeat" title="No movements found">Try a wider date range or fewer filters.</EmptyState> : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Stock movements"><thead><tr><th>When</th><th>Movement</th><th>Product</th><th>Location</th><th className="num">Change</th><th>By</th></tr></thead><tbody>
            {rows.map(m => <tr key={m.id}><td data-label="When" className="muted">{formatDateTime(m.createdAt)}</td><td className="lead">{movementLabel(m.movementType)}</td>
              <td data-label="Product">{m.productName}<div className="muted small">{m.productCode}</div></td><td data-label="Location">{locationLabel(m.location)}</td>
              <td className="num strong" data-label="Change" style={{ color: m.quantityDeltaPieces < 0 ? "var(--danger, #b3261e)" : "var(--forest, #1f6f43)" }}>{m.quantityDeltaPieces > 0 ? "+" : "-"}{describe(Math.abs(m.quantityDeltaPieces), m.casePieces)}</td><td data-label="By">{m.createdByName}</td></tr>)}
          </tbody></table></div>)}
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </Card>
    </>
  );
}
