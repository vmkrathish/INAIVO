import { useState } from "react";
import { useMutation, useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { ProductStock, StockList, StockStatus } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Button, Card, EmptyState, errorText, ErrorState, Field, Modal, PageHeader, SearchBox, Segmented, SkeletonRows, StatCard, useToast } from "../../components/ui.tsx";
import { describe as describeQty, piecesText, thresholdPieces } from "../../lib/qty.ts";
import { INV, live, Qty, StockBadge, useDebounced, useInventoryRefresh } from "./shared.tsx";

type Filter = "ALL" | StockStatus;

export function GodownStockPage() {
  const can = useCan(), write = can("inventory:write");
  const [search, setSearch] = useState(""), q = useDebounced(search), [status, setStatus] = useState<Filter>("ALL"), [category, setCategory] = useState("ALL");
  const [detail, setDetail] = useState<{ id: string; name: string } | null>(null), [threshold, setThreshold] = useState<{ id: string; name: string; at: number; perCase: number | null } | null>(null);
  const list = useQuery({
    queryKey: [INV, "stock", q, status, category],
    queryFn: () => api(`/inventory/stock?${new URLSearchParams({ ...(q ? { search: q } : {}), ...(status !== "ALL" ? { status } : {}), ...(category !== "ALL" ? { categoryId: category } : {}) })}`, {}, StockList),
    ...live,
  });
  const s = list.data?.summary, rows = list.data?.items ?? [], filtered = !!q || status !== "ALL" || category !== "ALL", cats = list.data?.categories ?? [];
  return (
    <>
      <PageHeader title="Godown Stock" subtitle="What the godown holds right now, counted in cases and loose pieces. Updated whenever an inward, loading or adjustment is approved." />
      {s && (
        <div className="x-grid stats">
          <StatCard label="Products" value={s.products} icon="package" />
          <StatCard label="Pieces in godown" value={s.totalPieces.toLocaleString("en-IN")} icon="warehouse" tone="teal" />
          <StatCard label="Low stock" value={s.low} icon="alert" tone="amber" hint={s.low ? "At or below the alert level" : undefined} />
          <StatCard label="Out of stock" value={s.outOfStock} icon="alert" tone="danger" />
        </div>)}
      <Card>
        <div className="x-toolbar">
          <SearchBox value={search} onChange={setSearch} placeholder="Search product, code, brand or category" />
          {cats.length > 1 && <Segmented value={category} onChange={setCategory} options={[{ value: "ALL", label: "All categories" }, ...cats.filter(c => c.id).map(c => ({ value: c.id as string, label: c.name, count: c.products }))]} />}
          <Segmented value={status} onChange={setStatus} options={[{ value: "ALL", label: "All" }, { value: "IN_STOCK", label: "In stock" }, { value: "LOW", label: "Low" }, { value: "OUT_OF_STOCK", label: "Out of stock" }]} />
        </div>
        {list.isLoading ? <SkeletonRows onRetry={() => list.refetch()} /> : list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()} /> : rows.length === 0 ? (
          <EmptyState icon="warehouse" title={filtered ? "No products match" : "No stock yet"}>{filtered ? "Try a different search or filter." : "Stock appears here once a stock inward is approved."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Godown stock"><thead><tr>
            <th>Product</th><th>Category</th><th>Brand</th><th className="num">Per case</th><th className="num">Cases</th><th className="num">Loose</th><th className="num">Stock (cases and pieces)</th><th>Status</th><th>Last movement</th><th>Location</th><th /></tr></thead><tbody>
            {rows.map(r => (
              <tr key={`${r.productId}-${r.locationId}`}>
                <td className="lead"><button className="name x-linkbtn" onClick={() => setDetail({ id: r.productId, name: r.productName })}>{r.productName}</button><div className="muted small">{r.productCode}</div></td>
                <td data-label="Category">{r.category ?? "—"}</td>
                <td data-label="Brand">{r.brand ?? "—"}</td>
                <td className="num" data-label="Per case">{r.piecesPerCase ?? "—"}</td>
                <td className="num" data-label="Cases">{r.cases}</td>
                <td className="num" data-label="Loose">{r.loosePieces}</td>
                <td className="num strong" data-label="Stock" style={{ minWidth: 230 }}>
                  <div>Physical stock: {describeQty(r.totalPieces, r.piecesPerCase)}</div>
                  <div className="muted small" style={{ fontWeight: 400 }}>Reserved: {piecesText(r.reservedPieces)} · Damaged: {piecesText(r.damagedPieces)}</div>
                  <div style={{ fontWeight: 600 }}>Available: {describeQty(r.availablePieces, r.piecesPerCase)}</div>
                  <div className="muted small" style={{ fontWeight: 400 }}>Alert at or below: {describeQty(r.lowStockAt, r.piecesPerCase)}</div>
                  {(r.pendingInwardPieces > 0 || r.pendingOutPieces > 0) && <div className="muted small" style={{ fontWeight: 400 }}>{r.pendingInwardPieces > 0 && `+${piecesText(r.pendingInwardPieces)} awaiting approval`}{r.pendingOutPieces > 0 && ` · ${piecesText(r.pendingOutPieces)} reserved for loading`}</div>}
                </td>
                <td data-label="Status"><StockBadge status={r.status} /></td>
                <td data-label="Last movement" className="muted">{formatDateTime(r.lastMovementAt)}</td>
                <td data-label="Location">{r.location}</td>
                <td className="num">{write && <Button sm variant="ghost" onClick={() => setThreshold({ id: r.productId, name: r.productName, at: r.lowStockAt, perCase: r.piecesPerCase })}>Alert level</Button>}</td>
              </tr>))}
          </tbody></table></div>)}
        {!list.isLoading && rows.length > 0 && <div className="x-pager"><span>{list.data?.total} {list.data?.total === 1 ? "product" : "products"}</span></div>}
      </Card>
      {detail && <ProductStockModal id={detail.id} name={detail.name} onClose={() => setDetail(null)} />}
      {threshold && <ThresholdModal {...threshold} onClose={() => setThreshold(null)} />}
    </>
  );
}

function ProductStockModal({ id, name, onClose }: { id: string; name: string; onClose: () => void }) {
  const q = useQuery({ queryKey: [INV, "stock", "product", id], queryFn: () => api(`/inventory/stock/${id}`, {}, ProductStock), ...live });
  const all = [...(q.data?.godown ?? []), ...(q.data?.vehicles ?? [])];
  return (
    <Modal title={name} onClose={onClose} wide footer={<><Link className="x-btn secondary" to={`/inventory/movements?productId=${id}`} onClick={onClose}>View movements</Link><Button onClick={onClose}>Close</Button></>}>
      {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : all.length === 0 ? <EmptyState icon="warehouse" title="Not held anywhere yet" /> : (
        <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Location</th><th className="num">Stock</th><th className="num">Total pieces</th><th className="num">Waiting for approval</th><th className="num">Damaged (all time)</th></tr></thead><tbody>
          {all.map(r => <tr key={r.locationId}><td className="lead">{r.location}</td><td className="num" data-label="Stock"><Qty cases={r.cases} loose={r.loosePieces} perCase={r.piecesPerCase} /></td><td className="num strong" data-label="Total pieces">{piecesText(r.totalPieces)}</td>
            <td className="num" data-label="Waiting for approval">{r.pendingInwardPieces ? `+${piecesText(r.pendingInwardPieces)} in` : "—"}{r.pendingOutPieces ? ` · ${piecesText(r.pendingOutPieces)} out` : ""}</td><td className="num" data-label="Damaged">{r.damagedPieces ? piecesText(r.damagedPieces) : "—"}</td></tr>)}
        </tbody></table></div>)}
    </Modal>
  );
}

function ThresholdModal({ id, name, at, perCase, onClose }: { id: string; name: string; at: number; perCase: number | null; onClose: () => void }) {
  const init = perCase ? { c: Math.floor(at / perCase), l: at % perCase } : { c: 0, l: at };
  const [cases, setCases] = useState(String(init.c)), [loose, setLoose] = useState(String(init.l)), toast = useToast(), refresh = useInventoryRefresh();
  const eff = thresholdPieces(cases, loose, perCase);
  const save = useMutation({
    mutationFn: () => apiVoid(`/inventory/products/${id}/low-stock`, { method: "PUT", body: JSON.stringify({ cases: Number(cases || 0), loose: Number(loose || 0) }) }),
    onSuccess: () => { refresh(); toast.success("Alert level saved"); onClose(); }, onError: e => toast.error(errorText(e)),
  });
  return (
    <Modal title={`Low-stock alert: ${name}`} onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={eff === null || save.isPending} onClick={() => save.mutate()}>Save</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <div style={{ display: "grid", gap: 8, gridTemplateColumns: "1fr 1fr" }}>
          <Field label="Low-stock threshold (Cases)" inputMode="numeric" value={cases} disabled={!perCase} onChange={e => setCases(e.target.value.replace(/\D/g, ""))} />
          <Field label="Low-stock threshold (Loose pieces)" inputMode="numeric" value={loose} onChange={e => setLoose(e.target.value.replace(/\D/g, ""))} />
        </div>
        {eff === null ? <small className="x-err" role="alert">Enter whole numbers.</small> : <small data-testid="effective">Effective alert level: <b>{describeQty(eff, perCase)}</b>. “Low stock” shows when available stock is at or below this.</small>}
        <small className="muted">Currently {describeQty(at, perCase)}. {perCase ? `Pack: ${perCase} pieces per case.` : "This product has no case size, so use loose pieces."}</small>
      </div>
    </Modal>
  );
}
