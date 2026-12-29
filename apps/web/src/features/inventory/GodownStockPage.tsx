import { QtyFields } from "../../components/QtyFields.tsx";
import { useMemo, useState } from "react";
import { useMutation, useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { ProductStock, StockList, StockStatus } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Icon } from "../../components/Icon.tsx";
import { Banner, Button, Card, EmptyState, errorText, ErrorState, Field, Modal, PageHeader, SearchBox, Segmented, SkeletonRows, StatCard, useToast } from "../../components/ui.tsx";
import { describe as describeQty, piecesText, thresholdPieces, mixedText, describe } from "../../lib/qty.ts";
import { INV, live, Qty, useApprovedProducts, useDebounced, useInventoryRefresh } from "./shared.tsx";
import { StockCard } from "./StockCard.tsx";
import { locationLabel } from "../../lib/locationName.ts";

type Filter = "ALL" | StockStatus;

/** A short, collapsible key for first-time users; the same colours and icons are used on every stock row. */
function StockLegend() {
  return (
    <details className="x-stk-legend">
      <summary>What do Physical, Reserved and Available mean?</summary>
      <ul>
        <li className="x-stk x-stk--phys"><Icon name="warehouse" /><span><b>Physical Stock</b>: the total present in the godown, including stock that is reserved.</span></li>
        <li className="x-stk x-stk--res"><Icon name="shield" /><span><b>Reserved Stock</b>: held for confirmed customer orders. It is still in the godown until delivered, but cannot be billed, loaded or written off.</span></li>
        <li className="x-stk x-stk--avail"><Icon name="check" /><span><b>Available Stock</b> = Physical − Reserved: what can be used for new bills, vehicle loading and write-offs.</span></li>
        <li className="x-stk x-stk--dmg"><Icon name="alert" /><span><b>Damaged Stock</b>: damaged goods that were written off. They are already out of Physical Stock, are listed separately for information, and are never sellable.</span></li>
      </ul>
      <p className="muted small">Quantities show cases and loose pieces: “2 cases + 3 pieces” at 12 pieces per case is 27 pieces.</p>
    </details>
  );
}

export function GodownStockPage() {
  const can = useCan(), write = can("inventory:write");
  const [search, setSearch] = useState(""), q = useDebounced(search), [status, setStatus] = useState<Filter>("ALL"), [category, setCategory] = useState("ALL");
  const [detail, setDetail] = useState<{ id: string; name: string } | null>(null), [threshold, setThreshold] = useState<{ id: string; name: string; at: number; perCase: number | null; custom: boolean; defaultCases: number } | null>(null);
  const list = useQuery({
    queryKey: [INV, "stock", q, status, category],
    queryFn: () => api(`/inventory/stock?${new URLSearchParams({ ...(q ? { search: q } : {}), ...(status !== "ALL" ? { status } : {}), ...(category !== "ALL" ? { categoryId: category } : {}) })}`, {}, StockList),
    ...live,
  });
  const products = useApprovedProducts();   // older servers send no picture with a stock row: fall back to the product list (same cached pictures the catalogue uses)
  const imageIds = useMemo(() => new Map((products.data ?? []).flatMap(p => (p.imageFileId ? [[p.id, p.imageFileId] as const] : []))), [products.data]);
  const s = list.data?.summary, rows = list.data?.items ?? [], filtered = !!q || status !== "ALL" || category !== "ALL", cats = list.data?.categories ?? [];
  return (
    <>
      <PageHeader title="Godown Stock" subtitle="Godown Stock shows the quantity of products physically stored in your warehouse. Physical Stock is the total quantity present, Reserved Stock is held for confirmed customer orders, and Available Stock (Physical − Reserved) is what can be used for new bills, loading and write-offs. Damaged Stock is written off, shown separately and never sellable." />
      {s && s.totalPieces === 0 && <Banner tone="warn">Stock is not verified yet. No genuine stock inward has been recorded, so every product shows zero. Counts appear here only after a real stock inward is approved.</Banner>}
      <StockLegend />
      {s && (
        <div className="x-grid stats">
          <StatCard label="Total products" value={s.products} icon="package" />
          <StatCard label="Stock in hand" value={mixedText(s.totalCases, s.totalLoosePieces, s.totalPieces)} icon="warehouse" tone="teal" />
          <StatCard label="Low stock" value={s.low} icon="alert" tone="amber" hint={s.low ? "At or below the alert level" : undefined} />
          <StatCard label="Out of stock" value={s.outOfStock} icon="alert" tone="danger" />
        </div>)}
      <Card>
        <div className="x-toolbar">
          <SearchBox value={search} onChange={setSearch} placeholder="Search product, code, brand or category" />
          {cats.length > 1 && <Segmented className="x-seg--scroll" value={category} onChange={setCategory} options={[{ value: "ALL", label: "All categories" }, ...cats.filter(c => c.id).map(c => ({ value: c.id as string, label: c.name, count: c.products }))]} />}
          <Segmented className="x-seg--solid" value={status} onChange={setStatus} options={[{ value: "ALL", label: "All" }, { value: "IN_STOCK", label: "In stock" }, { value: "LOW", label: "Low" }, { value: "OUT_OF_STOCK", label: "Out of stock" }]} />
        </div>
        {list.isLoading ? <SkeletonRows onRetry={() => list.refetch()} /> : list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()} /> : rows.length === 0 ? (
          <EmptyState icon="warehouse" title={filtered ? "No products match" : "No stock yet"}>{filtered ? "Try a different search or filter." : "Stock appears here once a stock inward is approved."}</EmptyState>
        ) : (
          <div className="x-sc-grid" aria-label="Godown stock">
            {rows.map(r => <StockCard key={`${r.productId}-${r.locationId}`} r={r} imageFileId={r.imageFileId ?? imageIds.get(r.productId)} canEdit={write}
              onOpen={() => setDetail({ id: r.productId, name: r.productName })} onAlert={() => setThreshold({ id: r.productId, name: r.productName, at: r.lowStockAt, perCase: r.piecesPerCase, custom: r.lowStockCustom === true, defaultCases: s?.lowStockDefaultCases ?? 10 })} />)}
          </div>)}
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
          {all.map(r => <tr key={r.locationId}><td className="lead">{locationLabel(r.location)}</td><td className="num" data-label="Stock"><Qty cases={r.cases} loose={r.loosePieces} perCase={r.piecesPerCase} /></td><td className="num strong" data-label="Total pieces">{piecesText(r.totalPieces)}</td>
            <td className="num" data-label="Waiting for approval">{r.pendingInwardPieces ? `+${describe(r.pendingInwardPieces, r.piecesPerCase)} in` : "—"}{r.pendingOutPieces ? ` · ${describe(r.pendingOutPieces, r.piecesPerCase)} out` : ""}</td><td className="num" data-label="Damaged">{r.damagedPieces ? describe(r.damagedPieces, r.piecesPerCase) : "—"}</td></tr>)}
        </tbody></table></div>)}
    </Modal>
  );
}

function ThresholdModal({ id, name, at, perCase, custom, defaultCases, onClose }: { id: string; name: string; at: number; perCase: number | null; custom: boolean; defaultCases: number; onClose: () => void }) {
  const init = perCase ? { c: Math.floor(at / perCase), l: at % perCase } : { c: 0, l: at };
  const [cases, setCases] = useState(String(init.c)), [loose, setLoose] = useState(String(init.l)), toast = useToast(), refresh = useInventoryRefresh();
  const eff = thresholdPieces(cases, loose, perCase);
  const save = useMutation({
    mutationFn: () => apiVoid(`/inventory/products/${id}/low-stock`, { method: "PUT", body: JSON.stringify({ cases: Number(cases || 0), loose: Number(loose || 0) }) }),
    onSuccess: () => { refresh(); toast.success("Alert level saved"); onClose(); }, onError: e => toast.error(errorText(e)),
  });
  const useDefault = useMutation({   // clearing the product's own level: it follows the global default again
    mutationFn: () => apiVoid(`/inventory/products/${id}/low-stock`, { method: "PUT", body: JSON.stringify({}) }),
    onSuccess: () => { refresh(); toast.success(`Now using the default (${defaultCases} cases)`); onClose(); }, onError: e => toast.error(errorText(e)),
  });
  const busy = save.isPending || useDefault.isPending;
  return (
    <Modal title={`Low-stock alert: ${name}`} onClose={onClose} footer={<>{custom && <Button variant="ghost" loading={useDefault.isPending} disabled={busy} onClick={() => useDefault.mutate()}>Use default</Button>}<Button variant="secondary" onClick={onClose}>Cancel</Button><Button loading={save.isPending} disabled={eff === null || busy} onClick={() => save.mutate()}>Save</Button></>}>
      <div style={{ display: "grid", gap: 12 }}>
        <div data-testid="threshold-source" className={`ip-src ${custom ? "custom" : "default"}`}>{custom
          ? <><b>Custom level</b> for this product. It replaces the default of {defaultCases} cases{perCase ? ` (${defaultCases * perCase} pieces for this product)` : ""} here only. “Use default” removes it.</>
          : <><b>Using the default</b> of {defaultCases} cases{perCase ? ` = ${defaultCases * perCase} pieces for this product (${perCase} per case)` : ""}, set in Settings. Save a level below to give this product its own.</>}</div>
        <QtyFields perCase={perCase} cases={cases} loose={loose} casesLabel="Low-stock threshold (Cases)" looseLabel="Low-stock threshold (Loose pieces)" onChange={(c, l) => { setCases(c); setLoose(l); }} hideSummary />
        {eff === null ? <small className="x-err" role="alert">Enter whole numbers.</small> : <small data-testid="effective">Effective alert level: <b>{describeQty(eff, perCase)}</b>. “Low stock” shows when available stock is at or below this.</small>}
        <small className="muted">Currently {describeQty(at, perCase)}. {perCase ? `Pack: ${perCase} pieces per case.` : "This product has no case size, so use loose pieces."}</small>
      </div>
    </Modal>
  );
}
