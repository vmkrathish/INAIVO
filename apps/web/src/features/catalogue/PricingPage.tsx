import { useCan } from "../../lib/permissions.ts";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { z } from "zod";
import { Product } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { formatDate, money } from "../../lib/format.ts";
import { Badge, Button, Card, EmptyState, ErrorState, PageHeader, SearchBox, SkeletonRows, StatusBadge, Thumb } from "../../components/ui.tsx";
import { PriceHistoryModal, PriceModal } from "./PriceModals.tsx";

type P = z.infer<typeof Product>;

export function PricingPage() {
  const cost = useCan()("product:approve");
  const [search, setSearch] = useState(""), [price, setPrice] = useState<P | null>(null), [history, setHistory] = useState<P | null>(null);
  const q = useQuery({ queryKey: ["products", "ALL", "", ""], queryFn: () => api("/products?status=ALL", {}, z.array(Product)) });
  const rows = (q.data ?? []).filter(p => !search || `${p.name} ${p.productCode}`.toLowerCase().includes(search.toLowerCase()));
  return (
    <>
      <PageHeader title="Pricing" subtitle="Piece MRP, case MRP and the retailer's price per case. Every price change is kept as a dated version and goes through approval." />
      <Card>
        <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder="Search products" /></div>
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : rows.length === 0 ? <EmptyState icon="rupee" title="No products to price">Add a product first.</EmptyState> : (
          <div className="x-table-wrap"><table className="x-table cards">
            <thead><tr><th>Product</th><th className="num">Pieces / case</th><th className="num">Piece MRP</th><th className="num">Case MRP</th><th className="num">Retailer price / case</th>{cost && <th className="num">Distributor cost / case</th>}<th>Price status</th><th /></tr></thead>
            <tbody>{rows.map(p => (
              <tr key={p.id}>
                <td className="lead"><div className="x-cell-product"><Thumb fileId={p.imageFileId} name={p.name} /><div><Link className="name" to={`/products/${p.id}`}>{p.name}</Link><div className="muted small">{p.productCode} · <StatusBadge status={p.status} /></div></div></div></td>
                <td className="num" data-label="Pieces / case">{p.piecesPerCase ?? "—"}</td><td className="num" data-label="Piece MRP">{p.pieceMrp ? money(p.pieceMrp) : "—"}</td><td className="num" data-label="Case MRP">{p.caseMrp ? money(p.caseMrp) : "—"}</td>
                <td className="num strong" data-label="Retailer price / case">{p.retailerCasePrice ? money(p.retailerCasePrice) : <Badge tone="warn">Price not yet approved</Badge>}</td>
                {cost && <td className="num" data-label="Distributor cost / case">{p.distributorCasePrice ? money(p.distributorCasePrice) : "—"}</td>}
                <td data-label="Price status">{p.pendingPrice ? <Badge tone="warn">Change pending</Badge> : p.retailerCasePrice ? <span className="muted small">In effect {formatDate(p.priceEffectiveFrom)}</span> : <Badge>No approved price</Badge>}</td>
                <td data-label="" style={{ whiteSpace: "nowrap" }}><Button sm variant="secondary" onClick={() => setHistory(p)}>History</Button> <Button sm disabled={!!p.pendingPrice} onClick={() => setPrice(p)}>Propose price</Button></td>
              </tr>))}</tbody>
          </table></div>)}
      </Card>
      {price && <PriceModal product={price} onClose={() => setPrice(null)} />}
      {history && <PriceHistoryModal product={history} onClose={() => setHistory(null)} />}
    </>
  );
}
