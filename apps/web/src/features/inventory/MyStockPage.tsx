import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { MyStock } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Card, CardHead, EmptyState, ErrorState, PageHeader, SearchBox, Segmented, SkeletonRows, StatCard } from "../../components/ui.tsx";
import { INV, live, movementLabel, Qty, StockBadge, useDebounced } from "./shared.tsx";

/** Salesman: the stock on their own vehicle. The server returns only the vehicle assigned to them. */
export function MyStockPage() {
  const [search, setSearch] = useState(""), q = useDebounced(search), [status, setStatus] = useState<"ALL" | "IN_STOCK" | "LOW" | "OUT_OF_STOCK">("ALL");
  const data = useQuery({
    queryKey: [INV, "my-stock", q, status],
    queryFn: () => api(`/inventory/my-stock?${new URLSearchParams({ ...(q ? { search: q } : {}), ...(status !== "ALL" ? { status } : {}) })}`, {}, MyStock),
    ...live,
  });
  const d = data.data, rows = d?.items ?? [];
  return (
    <>
      <PageHeader title="My Stock" subtitle={d?.vehicle ? `${d.vehicle.vehicleName} · ${d.vehicle.registrationNumber}. Opening, loaded, sold, returned and what is left on your vehicle.` : "The stock on your vehicle."} />
      {data.isLoading ? <Card><SkeletonRows onRetry={() => data.refetch()} /></Card> : data.isError ? <Card><ErrorState error={data.error} onRetry={() => data.refetch()} /></Card> : !d?.vehicle ? (
        <Card><EmptyState icon="truck" title="No vehicle assigned">Ask the office to assign a vehicle to you. Your stock will appear here once stock is loaded onto it.</EmptyState></Card>
      ) : (
        <div className="x-stack">
          <div className="x-grid stats">
            <StatCard label="Products on board" value={d.summary.products} icon="package" />
            <StatCard label="Pieces on board" value={d.summary.totalPieces.toLocaleString("en-IN")} icon="truck" tone="teal" />
            <StatCard label="Low" value={d.summary.low} icon="alert" tone="amber" />
            <StatCard label="Finished" value={d.summary.outOfStock} icon="alert" tone="danger" />
          </div>
          <Card>
            <div className="x-toolbar">
              <SearchBox value={search} onChange={setSearch} placeholder="Search product" />
              <Segmented value={status} onChange={setStatus} options={[{ value: "ALL", label: "All" }, { value: "IN_STOCK", label: "In stock" }, { value: "LOW", label: "Low" }, { value: "OUT_OF_STOCK", label: "Finished" }]} />
            </div>
            {rows.length === 0 ? <EmptyState icon="package" title={q || status !== "ALL" ? "No products match" : "Nothing on your vehicle yet"}>{q || status !== "ALL" ? "Try a different search or filter." : "Stock appears here once the office loads it onto your vehicle."}</EmptyState> : (
              <div className="x-table-wrap"><table className="x-table cards" aria-label="My stock"><thead><tr><th>Product</th><th className="num">Opening today</th><th className="num">Loaded</th><th className="num">Sold</th><th className="num">Returned</th><th className="num">Damaged</th><th className="num">Available</th><th>Status</th></tr></thead><tbody>
                {rows.map(r => <tr key={r.productId}><td className="lead">{r.productName}<div className="muted small">{r.productCode}{r.brand ? ` · ${r.brand}` : ""}</div></td>
                  <td className="num" data-label="Opening today">{r.openingPieces}</td><td className="num" data-label="Loaded">{r.loadedPieces || "—"}</td><td className="num" data-label="Sold">{r.soldPieces || "—"}</td><td className="num" data-label="Returned">{r.returnedPieces || "—"}</td><td className="num" data-label="Damaged">{r.damagedPieces || "—"}</td>
                  <td className="num strong" data-label="Available">{r.totalPieces}<div className="muted small"><Qty cases={r.cases} loose={r.loosePieces} perCase={r.piecesPerCase} /></div></td><td data-label="Status"><StockBadge status={r.status} /></td></tr>)}
              </tbody></table></div>)}
          </Card>
          {d.recent.length > 0 && <Card><CardHead title="Recent activity" sub="The latest changes to your vehicle's stock" />
            <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>When</th><th>What</th><th>Product</th><th className="num">Change</th></tr></thead><tbody>
              {d.recent.map((m, i) => <tr key={i}><td className="muted" data-label="When">{formatDateTime(m.createdAt)}</td><td className="lead">{movementLabel(m.movementType)}</td><td data-label="Product">{m.productName}</td><td className="num strong" data-label="Change">{m.quantityDeltaPieces > 0 ? "+" : ""}{m.quantityDeltaPieces}</td></tr>)}
            </tbody></table></div></Card>}
        </div>)}
    </>
  );
}
