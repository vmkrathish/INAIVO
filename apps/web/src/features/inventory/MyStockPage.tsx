import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { MyMovementList, MyStock, SaleList } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Card, CardHead, EmptyState, ErrorState, PageHeader, Pager, SearchBox, Segmented, SkeletonRows, StatCard, Tabs } from "../../components/ui.tsx";
import { DeliveredList, VehicleLoadView } from "./VehicleLoad.tsx";
import { INV, live, movementLabel, Qty, useDebounced } from "./shared.tsx";

const LIMIT = 25;
type Tab = "stock" | "moves" | "bills";

/** Salesman: his own vehicle only. Loaded, sold, returned, damaged and what is free, with every movement and the bills he can open or print. No prices anywhere. */
export function MyStockPage() {
  const [tab, setTab] = useState<Tab>("stock"), [search, setSearch] = useState(""), q = useDebounced(search), [offset, setOffset] = useState(0);
  useEffect(() => setOffset(0), [tab, q]);
  const [vehicleId, setVehicleId] = useState("");
  const data = useQuery({ queryKey: [INV, "my-stock", "", "ALL", vehicleId], queryFn: () => api(`/inventory/my-stock${vehicleId ? `?vehicleId=${vehicleId}` : ""}`, {}, MyStock), ...live });
  const moves = useQuery({ queryKey: [INV, "my-stock", "moves", offset], enabled: tab === "moves", queryFn: () => api(`/inventory/my-stock/movements?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset) })}`, {}, MyMovementList), ...live });
  const bills = useQuery({ queryKey: ["orders", "sales", "my-sales", offset], enabled: tab === "bills", queryFn: () => api(`/sales?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset) })}`, {}, SaleList), ...live });
  const d = data.data, flow = (d?.flow ?? []).filter(f => !q || `${f.productName} ${f.productCode}`.toLowerCase().includes(q.toLowerCase()));
  const sum = (k: "loaded" | "sold" | "returned" | "damaged" | "availablePieces") => (d?.flow ?? []).reduce((t, f) => t + f[k], 0);
  return (
    <>
      <PageHeader title="My Stock" subtitle={d?.vehicle ? `${d.vehicle.vehicleName} · ${d.vehicle.registrationNumber}. Everything that happened to the stock on your vehicle.` : "The stock on your vehicle."} />
      {data.isLoading ? <Card><SkeletonRows onRetry={() => data.refetch()} /></Card> : data.isError ? <Card><ErrorState error={data.error} onRetry={() => data.refetch()} /></Card> : !d?.vehicle ? (
        <Card><EmptyState icon="truck" title="No vehicle assigned">Ask the office to assign a vehicle to you. Your stock will appear here once stock is loaded onto it.</EmptyState></Card>
      ) : (
        <div className="x-stack">
          {d.vehicles && <div style={{ display: "flex", gap: 12, flexWrap: "wrap", alignItems: "center" }}>
            {d.vehicles.length > 1 && <Segmented value={d.vehicle.id} onChange={setVehicleId} options={d.vehicles.map(v => ({ value: v.id, label: `${v.vehicleName} · ${v.registrationNumber}` }))} />}
            <Link className="x-btn secondary" to={`/vehicles/${d.vehicle.id}/history`}>Vehicle history</Link>
          </div>}
          <div className="x-grid stats">
            <StatCard label="Loaded" value={sum("loaded").toLocaleString("en-IN")} hint="pieces, all time" icon="inbox" tone="teal" />
            <StatCard label="Sold" value={sum("sold").toLocaleString("en-IN")} hint="pieces billed" icon="cart" tone="violet" />
            <StatCard label="Returned / damaged" value={`${sum("returned").toLocaleString("en-IN")} / ${sum("damaged").toLocaleString("en-IN")}`} hint="pieces" icon="undo" tone="amber" />
            <StatCard label="Available now" value={sum("availablePieces").toLocaleString("en-IN")} hint="pieces free to sell" icon="truck" tone="info" />
          </div>
          <Tabs value={tab} onChange={setTab} tabs={[{ value: "stock", label: "Stock" }, { value: "moves", label: "Movement history" }, { value: "bills", label: "My sales" }]} />
          {tab === "stock" && <VehicleLoadView vehicleId={d.vehicle.id} />}
          {tab === "moves" && <DeliveredList movements />}
          {tab === "bills" && <DeliveredList movements={false} />}
          {tab === "stock" && <Card>
            <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder="Search product" /></div>
            {flow.length === 0 ? <EmptyState icon="package" title={q ? "No products match" : "Nothing on your vehicle yet"}>{q ? "Try a different search." : "Stock appears here once the office loads it onto you."}</EmptyState> : (
              <div className="x-table-wrap"><table className="x-table cards" aria-label="My stock"><thead><tr><th>Product</th><th className="num">Loaded</th><th className="num">Sold</th><th className="num">Returned</th><th className="num">Damaged</th><th className="num">On vehicle</th><th className="num">Available</th></tr></thead><tbody>
                {flow.map(f => { const per = f.piecesPerCase ?? null; return (
                  <tr key={f.productId}><td className="lead">{f.productName}<div className="muted small">{f.productCode}</div></td>
                    <td className="num" data-label="Loaded">{f.loaded || "—"}</td><td className="num" data-label="Sold">{f.sold || "—"}</td><td className="num" data-label="Returned">{f.returned || "—"}</td><td className="num" data-label="Damaged">{f.damaged || "—"}</td>
                    <td className="num" data-label="On vehicle">{f.currentPieces}</td>
                    <td className="num strong" data-label="Available">{f.availablePieces}<div className="muted small"><Qty cases={per ? Math.floor(f.availablePieces / per) : 0} loose={per ? f.availablePieces % per : f.availablePieces} perCase={per} /></div></td></tr>); })}
              </tbody></table></div>)}
          </Card>}
          {tab === "moves" && <Card><CardHead title="Movement history" sub="Every change to the stock on your vehicle, newest first" />
            {moves.isLoading ? <SkeletonRows onRetry={() => moves.refetch()} /> : moves.isError ? <ErrorState error={moves.error} onRetry={() => moves.refetch()} /> : (moves.data?.items.length ?? 0) === 0 ? <EmptyState icon="repeat" title="No movements yet" /> : (
              <div className="x-table-wrap"><table className="x-table cards" aria-label="Movement history"><thead><tr><th>When</th><th>What</th><th>Product</th><th className="num">Change</th></tr></thead><tbody>
                {moves.data!.items.map(m => <tr key={m.id}><td className="muted" data-label="When">{formatDateTime(m.createdAt)}</td><td className="lead">{movementLabel(m.movementType)}</td><td data-label="Product">{m.productName}</td>
                  <td className="num strong" data-label="Change">{m.quantityDeltaPieces > 0 ? "+" : ""}{m.quantityDeltaPieces}</td></tr>)}
              </tbody></table></div>)}
            {moves.data && <Pager offset={offset} limit={LIMIT} total={moves.data.total} onPage={setOffset} />}
          </Card>}
          {tab === "bills" && <Card><CardHead title="My sales" sub="Direct route sales you recorded, newest first. Open one to view or print the bill" />
            {bills.isLoading ? <SkeletonRows onRetry={() => bills.refetch()} /> : bills.isError ? <ErrorState error={bills.error} onRetry={() => bills.refetch()} /> : (bills.data?.items.length ?? 0) === 0 ? <EmptyState icon="file" title="No sales yet">Sales you record from your vehicle appear here.</EmptyState> : (
              <div className="x-table-wrap"><table className="x-table cards" aria-label="My sales"><thead><tr><th>Sale</th><th>Shop</th><th className="num">Pieces</th></tr></thead><tbody>
                {bills.data!.items.map(b => <tr key={b.id}><td className="lead"><Link to={`/orders/${b.id}`}>{b.invoiceNumber ?? b.orderNumber}</Link><div className="muted small">{formatDateTime(b.orderDate)}</div></td><td data-label="Shop">{b.shopName ?? "—"}</td><td className="num" data-label="Pieces">{b.pieces}</td></tr>)}
              </tbody></table></div>)}
            {bills.data && <Pager offset={offset} limit={LIMIT} total={bills.data.total} onPage={setOffset} />}
          </Card>}
        </div>)}
    </>
  );
}
