import { useState } from "react";
import { useMutation, useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { ProductStock, StockList, StockStatus } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Button, Card, EmptyState, errorText, ErrorState, Field, Modal, PageHeader, SearchBox, Segmented, SkeletonRows, StatCard, useToast } from "../../components/ui.tsx";
import { INV, live, pieces, Qty, StockBadge, useDebounced, useInventoryRefresh } from "./shared.tsx";

type Filter = "ALL" | StockStatus;

export function GodownStockPage() {
  const can = useCan(), write = can("inventory:write");
  const [search, setSearch] = useState(""), q = useDebounced(search), [status, setStatus] = useState<Filter>("ALL"), [category, setCategory] = useState("ALL");
  const [detail, setDetail] = useState<{ id: string; name: string } | null>(null), [threshold, setThreshold] = useState<{ id: string; name: string; at: number } | null>(null);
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
            <th>Product</th><th>Category</th><th>Brand</th><th className="num">Per case</th><th className="num">Cases</th><th className="num">Loose</th><th className="num">Total pieces</th><th>Status</th><th>Last movement</th><th>Location</th><th /></tr></thead><tbody>
            {rows.map(r => (
              <tr key={`${r.productId}-${r.locationId}`}>
                <td className="lead"><button className="name x-linkbtn" onClick={() => setDetail({ id: r.productId, name: r.productName })}>{r.productName}</button><div className="muted small">{r.productCode}</div></td>
                <td data-label="Category">{r.category ?? "—"}</td>
                <td data-label="Brand">{r.brand ?? "—"}</td>
                <td className="num" data-label="Per case">{r.piecesPerCase ?? "—"}</td>
                <td className="num" data-label="Cases">{r.cases}</td>
                <td className="num" data-label="Loose">{r.loosePieces}</td>
                <td className="num strong" data-label="Total pieces">{r.totalPieces.toLocaleString("en-IN")}{(r.pendingInwardPieces > 0 || r.pendingOutPieces > 0) && <div className="muted small">{r.pendingInwardPieces > 0 && `+${r.pendingInwardPieces} awaiting approval`}{r.pendingOutPieces > 0 && ` · ${r.pendingOutPieces} reserved for loading`}</div>}{r.reservedPieces > 0 && <div className="muted small">{r.reservedPieces.toLocaleString("en-IN")} reserved for orders · {r.availablePieces.toLocaleString("en-IN")} available</div>}</td>
                <td data-label="Status"><StockBadge status={r.status} /></td>
                <td data-label="Last movement" className="muted">{formatDateTime(r.lastMovementAt)}</td>
                <td data-label="Location">{r.location}</td>
                <td className="num">{write && <Button sm variant="ghost" onClick={() => setThreshold({ id: r.productId, name: r.productName, at: r.lowStockAt })}>Alert level</Button>}</td>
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
          {all.map(r => <tr key={r.locationId}><td className="lead">{r.location}</td><td className="num" data-label="Stock"><Qty cases={r.cases} loose={r.loosePieces} perCase={r.piecesPerCase} /></td><td className="num strong" data-label="Total pieces">{r.totalPieces}</td>
            <td className="num" data-label="Waiting for approval">{r.pendingInwardPieces ? `+${r.pendingInwardPieces} in` : "—"}{r.pendingOutPieces ? ` · ${r.pendingOutPieces} out` : ""}</td><td className="num" data-label="Damaged">{r.damagedPieces || "—"}</td></tr>)}
        </tbody></table></div>)}
    </Modal>
  );
}

function ThresholdModal({ id, name, at, onClose }: { id: string; name: string; at: number; onClose: () => void }) {
  const [v, setV] = useState(String(at)), toast = useToast(), refresh = useInventoryRefresh();
  const ok = /^\d{1,8}$/.test(v.trim());
  const save = useMutation({
    mutationFn: () => apiVoid(`/inventory/products/${id}/low-stock`, { method: "PUT", body: JSON.stringify({ pieces: Number(v) }) }),
    onSuccess: () => { refresh(); toast.success("Alert level saved"); onClose(); }, onError: e => toast.error(errorText(e)),
  });
  return (
    <Modal title={`Low-stock alert: ${name}`} onClose={onClose} footer={<><Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={!ok} onClick={() => save.mutate()}>Save</Button></>}>
      <Field label="Show “Low stock” at or below (pieces)" inputMode="numeric" value={v} onChange={e => setV(e.target.value.replace(/\D/g, ""))} error={ok ? undefined : "Enter a whole number"} help={`Currently ${pieces(at)}. By default this is one case.`} />
    </Modal>
  );
}
