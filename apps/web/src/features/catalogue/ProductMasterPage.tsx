import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { MasterProduct } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { money } from "../../lib/format.ts";
import { Badge, Card, EmptyState, ErrorState, PageHeader, SearchBox, SkeletonRows } from "../../components/ui.tsx";

/** Salesman: the product master, read only. Name, category, brand, manufacturer and the APPROVED retailer selling price per case. No MRP, no purchase cost, no tax, no edit controls: the server does not send them. */
export function ProductMasterPage() {
  const [search, setSearch] = useState(""), [q, setQ] = useState("");
  useEffect(() => { const t = setTimeout(() => setQ(search.trim()), 250); return () => clearTimeout(t); }, [search]);
  const data = useQuery({ queryKey: ["products", "master", q], queryFn: () => api(`/products?${new URLSearchParams(q ? { search: q } : {})}`, {}, z.array(MasterProduct)) });
  const rows = data.data ?? [];
  return (
    <>
      <PageHeader title="Products" subtitle="The agency's approved product master. This list is read only." />
      <Card>
        <div className="x-toolbar"><SearchBox value={search} onChange={setSearch} placeholder="Search name, code, category or brand" /></div>
        {data.isLoading ? <SkeletonRows onRetry={() => data.refetch()} /> : data.isError ? <ErrorState error={data.error} onRetry={() => data.refetch()} /> : rows.length === 0 ? (
          <EmptyState icon="package" title={q ? "No products match" : "No products yet"}>{q ? "Try a different search." : "Approved products appear here."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Product master"><thead><tr><th>Product</th><th>Category</th><th>Brand</th><th>Manufacturer</th><th className="num">Retailer price / case</th></tr></thead><tbody>
            {rows.map(p => <tr key={p.id}><td className="lead">{p.name}<div className="muted small">{p.productCode}</div></td><td data-label="Category">{p.category ?? "—"}</td><td data-label="Brand">{p.brand ?? "—"}</td><td data-label="Manufacturer">{p.manufacturer ?? "—"}</td><td className="num strong" data-label="Retailer price / case">{p.retailerCasePrice ? money(p.retailerCasePrice) : <Badge tone="warn">Price not yet approved</Badge>}</td></tr>)}
          </tbody></table></div>)}
        {!data.isLoading && rows.length > 0 && <div className="x-pager"><span>{rows.length} {rows.length === 1 ? "product" : "products"}</span></div>}
      </Card>
    </>
  );
}
