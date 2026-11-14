import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { z } from "zod";
import { MasterOut, Product } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { money } from "../../lib/format.ts";
import { Badge, Card, DemoTag, EmptyState, ErrorState, LinkButton, PageHeader, SearchBox, Segmented, SelectField, SkeletonRows, StatusBadge, Thumb } from "../../components/ui.tsx";

type Status = "ALL" | "APPROVED" | "PENDING" | "INACTIVE" | "REJECTED";

export function ProductsPage() {
  const can = useCan(), staff = can("product:write");
  const [search, setSearch] = useState(""), [debounced, setDebounced] = useState(""), [status, setStatus] = useState<Status>(staff ? "ALL" : "APPROVED"), [category, setCategory] = useState("");
  useEffect(() => { const t = setTimeout(() => setDebounced(search), 250); return () => clearTimeout(t); }, [search]);
  const cats = useQuery({ queryKey: ["masters", "categories"], queryFn: () => api("/masters/categories", {}, z.array(MasterOut)), enabled: staff });
  const q = useQuery({
    queryKey: ["products", status, debounced, category],
    queryFn: () => api(`/products?${new URLSearchParams({ ...(staff ? { status } : {}), ...(debounced ? { search: debounced } : {}), ...(category ? { categoryId: category } : {}) })}`, {}, z.array(Product)),
  });
  const list = q.data ?? [];
  const filtered = !!debounced || !!category || status !== (staff ? "ALL" : "APPROVED");
  return (
    <>
      <PageHeader title="Products" subtitle="The approved catalogue with piece MRP, case MRP and the retailer's price per case." actions={staff ? <LinkButton to="/products/new" icon="plus">Add product</LinkButton> : undefined} />
      <Card>
        <div className="x-toolbar">
          <SearchBox value={search} onChange={setSearch} placeholder="Search name, code or barcode" />
          {staff && <Segmented value={status} onChange={setStatus} options={[{ value: "ALL", label: "All" }, { value: "APPROVED", label: "Approved" }, { value: "PENDING", label: "Pending" }, { value: "INACTIVE", label: "Inactive" }, { value: "REJECTED", label: "Rejected" }]} />}
          {staff && <div style={{ minWidth: 190 }}><SelectField label="" aria-label="Filter by category" value={category} onChange={e => setCategory(e.target.value)} placeholder="All categories" options={(cats.data ?? []).map(c => ({ value: c.id, label: c.name }))} /></div>}
        </div>
        {q.isLoading ? <SkeletonRows /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : list.length === 0 ? (
          <EmptyState icon="package" title={filtered ? "No products match" : "No products yet"} action={!filtered && staff ? <LinkButton to="/products/new" icon="plus">Add the first product</LinkButton> : undefined}>{filtered ? "Try a different search or filter." : "Products appear here once they are added and approved."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards">
            <thead><tr><th style={{ width: 70 }}>Image</th><th>Product name</th><th>Code</th><th>Category</th><th>Brand</th><th className="num">Pieces / case</th><th className="num">Piece MRP</th><th className="num">Case MRP</th><th className="num">Retailer price / case</th><th>Status</th></tr></thead>
            <tbody>{list.map(p => (
              <tr key={p.id}>
                <td className="lead" data-label="Image"><Thumb fileId={p.imageFileId} name={p.name} /></td>
                <td data-label="Product"><Link className="name" to={`/products/${p.id}`}>{p.name}</Link>{p.productCode.startsWith("DEMO-") && <DemoTag />}</td>
                <td data-label="Code" className="nowrap muted">{p.productCode}</td><td data-label="Category">{p.category ?? "—"}</td><td data-label="Brand">{p.brand ?? "—"}</td>
                <td className="num" data-label="Pieces / case">{p.piecesPerCase ?? "—"}</td><td className="num" data-label="Piece MRP">{p.pieceMrp ? money(p.pieceMrp) : "—"}</td><td className="num" data-label="Case MRP">{p.caseMrp ? money(p.caseMrp) : "—"}</td>
                <td className="num strong" data-label="Retailer price / case">{p.retailerCasePrice ? money(p.retailerCasePrice) : p.pendingPrice ? <Badge tone="warn">Price pending</Badge> : "—"}</td>
                <td data-label="Status"><StatusBadge status={p.status} /></td>
              </tr>))}</tbody>
          </table></div>)}
        {!q.isLoading && list.length > 0 && <div className="x-pager"><span>{list.length} {list.length === 1 ? "product" : "products"}</span></div>}
      </Card>
    </>
  );
}
