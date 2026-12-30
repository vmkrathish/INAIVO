import { mixedText, describe } from "../../lib/qty.ts";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { ProductReportRow, Reconciliation, SalesmanReportRow } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { Banner, Card, CardHead, EmptyState, ErrorState, Field, PageHeader, Segmented, SkeletonRows } from "../../components/ui.tsx";
import { INV, live } from "./shared.tsx";

const iso = (d: Date) => d.toISOString().slice(0, 10);

export function ReportsPage() {
  const can = useCan(), admin = can("inventory:approve");
  const [tab, setTab] = useState<"products" | "salesmen">("products");
  const today = new Date(), [from, setFrom] = useState(iso(new Date(today.getTime() - 30 * 86_400_000))), [to, setTo] = useState(iso(today));
  const bad = from > to, range = new URLSearchParams({ from, to }).toString();
  const prod = useQuery({ queryKey: [INV, "report", "products", from, to], enabled: tab === "products" && !bad, queryFn: () => api(`/inventory/reports/products?${range}`, {}, z.array(ProductReportRow)), ...live });
  const men = useQuery({ queryKey: [INV, "report", "salesmen", from, to], enabled: tab === "salesmen" && !bad, queryFn: () => api(`/inventory/reports/salesmen?${range}`, {}, z.array(SalesmanReportRow)), ...live });
  const q = tab === "products" ? prod : men;
  return (
    <>
      <PageHeader title="Stock Reports" subtitle="Where the stock is, what came in, and what each salesman's vehicle holds. Movement columns cover the dates you choose; stock columns are the position right now." />
      {admin && <Integrity />}
      <Card>
        <div className="x-toolbar" style={{ alignItems: "flex-end" }}>
          <Segmented value={tab} onChange={setTab} options={[{ value: "products", label: "Product-wise" }, { value: "salesmen", label: "Salesman-wise" }]} />
          <div style={{ flex: "0 1 150px" }}><Field label="From" type="date" value={from} onChange={e => setFrom(e.target.value)} /></div>
          <div style={{ flex: "0 1 150px" }}><Field label="To" type="date" value={to} onChange={e => setTo(e.target.value)} error={bad ? "The end date is before the start date" : undefined} /></div>
        </div>
        {q.isLoading && !bad ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : tab === "products" ? (
          (prod.data ?? []).length === 0 ? <EmptyState icon="trend" title="No products yet" /> : (
            <div className="x-table-wrap"><table className="x-table cards" aria-label="Product-wise stock"><thead><tr><th>Product</th><th className="num">In godown</th><th className="num">On vehicles</th><th className="num">Total</th><th className="num">Received</th><th className="num">Damaged</th><th className="num">Shortage</th></tr></thead><tbody>
              {prod.data!.map(r => <tr key={r.productId}><td className="lead">{r.productName}<div className="muted small">{r.productCode}</div></td><td className="num" data-label="In godown">{describe(r.godownPieces, r.casePieces)}</td><td className="num" data-label="On vehicles">{describe(r.vehiclePieces, r.casePieces)}</td>
                <td className="num strong" data-label="Total">{describe(r.totalPieces, r.casePieces)}</td><td className="num" data-label="Received">{r.inwardPieces ? describe(r.inwardPieces, r.casePieces) : "—"}</td><td className="num" data-label="Damaged">{r.damagedPieces ? describe(r.damagedPieces, r.casePieces) : "—"}</td><td className="num" data-label="Shortage">{r.shortagePieces ? describe(r.shortagePieces, r.casePieces) : "—"}</td></tr>)}
            </tbody></table></div>)
        ) : (men.data ?? []).length === 0 ? <EmptyState icon="truck" title="No vehicles yet">Add a vehicle and assign a salesman to see their stock here.</EmptyState> : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Salesman-wise stock"><thead><tr><th>Salesman</th><th>Vehicle</th><th className="num">On board now</th><th className="num">Loaded</th><th className="num">Unloaded</th><th className="num">Sold</th><th className="num">Returned</th><th className="num">Damaged</th></tr></thead><tbody>
            {men.data!.map(r => <tr key={r.vehicleId}><td className="lead">{r.salesmanName ?? "Not assigned"}</td><td data-label="Vehicle">{r.vehicleName}<div className="muted small">{r.registrationNumber}</div></td><td className="num strong" data-label="On board now">{mixedText(r.heldCases, r.heldLoose, r.heldPieces)}</td>
              <td className="num" data-label="Loaded">{r.loadedPieces ? mixedText(r.loadedCases, r.loadedLoose, r.loadedPieces) : "—"}</td><td className="num" data-label="Unloaded">{r.unloadedPieces ? mixedText(r.unloadedCases, r.unloadedLoose, r.unloadedPieces) : "—"}</td><td className="num" data-label="Sold">{r.soldPieces ? mixedText(r.soldCases, r.soldLoose, r.soldPieces) : "—"}</td><td className="num" data-label="Returned">{r.returnedPieces ? mixedText(r.returnedCases, r.returnedLoose, r.returnedPieces) : "—"}</td><td className="num" data-label="Damaged">{r.damagedPieces ? mixedText(r.damagedCases, r.damagedLoose, r.damagedPieces) : "—"}</td></tr>)}
          </tbody></table></div>)}
      </Card>
    </>
  );
}

/** Admin: the ledger and the balances must agree. Anything listed here is a defect to investigate, never to "fix" by editing stock. */
function Integrity() {
  const q = useQuery({ queryKey: [INV, "reconciliation"], queryFn: () => api("/inventory/reconciliation", {}, Reconciliation), ...live });
  if (q.isLoading) return null;
  if (q.isError) return <div style={{ marginBottom: 14 }}><ErrorState error={q.error} onRetry={() => q.refetch()} /></div>;
  const r = q.data!;
  return <div style={{ marginBottom: 14 }}>{r.ok ? <Banner tone="success">Stock check passed: all {r.checked} stock balances match the movement ledger.</Banner> : <Banner tone="danger"><b>{r.mismatches.length} stock {r.mismatches.length === 1 ? "balance does" : "balances do"} not match the ledger.</b> Do not adjust stock until this is investigated.</Banner>}</div>;
}
