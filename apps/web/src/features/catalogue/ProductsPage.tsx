import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { z } from "zod";
import { Availability, MasterOut, Product } from "@inaivo/contracts";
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
  // Customers and salesmen see only "Available" / "Out of stock": never quantities, costs or locations. Refreshed so a sold-out item does not look orderable.
  const showAvail = !can("inventory:read");
  const avail = useQuery({ queryKey: ["inventory", "availability"], enabled: showAvail, queryFn: () => api("/inventory/availability", {}, z.array(Availability)), refetchInterval: 60_000, refetchOnWindowFocus: true, staleTime: 10_000 });
  const availOf = new Map((avail.data ?? []).map(a => [a.productId, a.status]));
  const filtered = !!debounced || !!category || status !== (staff ? "ALL" : "APPROVED");
  return (
    <>
      <PageHeader title="Products" subtitle="The approved catalogue with piece MRP, case MRP and the retailer's price per case. Staff also see the distributor price." actions={staff ? <LinkButton to="/products/new" icon="plus">Add product</LinkButton> : undefined} />
      <Card>
        <div className="x-toolbar">
          <SearchBox value={search} onChange={setSearch} placeholder="Search name, code or barcode" />
          {staff && <Segmented value={status} onChange={setStatus} options={[{ value: "ALL", label: "All" }, { value: "APPROVED", label: "Approved" }, { value: "PENDING", label: "Pending" }, { value: "INACTIVE", label: "Inactive" }, { value: "REJECTED", label: "Rejected" }]} />}
          {staff && <div style={{ minWidth: 190 }}><SelectField label="" aria-label="Filter by category" value={category} onChange={e => setCategory(e.target.value)} placeholder="All categories" options={(cats.data ?? []).map(c => ({ value: c.id, label: c.name }))} /></div>}
        </div>
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : list.length === 0 ? (
          <EmptyState icon="package" title={filtered ? "No products match" : "No products yet"} action={!filtered && staff ? <LinkButton to="/products/new" icon="plus">Add the first product</LinkButton> : undefined}>{filtered ? "Try a different search or filter." : "Products appear here once they are added and approved."}</EmptyState>
        ) : (
          <ul className="x-pgrid" aria-label="Products">{list.map(p => {
            const noPrice = !p.retailerCasePrice && p.status !== "INACTIVE" && p.status !== "REJECTED";
            return (
              <li key={p.id} className={`x-pcard st-${p.status.toLowerCase()}`}>
                <div className="x-pcard-top">
                  <Thumb fileId={p.imageFileId} name={p.name} />
                  <div className="x-pcard-id">
                    <Link className="x-pcard-name" to={`/products/${p.id}`}>{p.name}</Link>
                    <div className="x-pcard-code"><span>{p.productCode}</span>{p.productCode.startsWith("DEMO-") && <DemoTag />}</div>
                    {(p.category || p.brand) && <div className="x-pcard-meta">{[p.category, p.brand].filter(Boolean).join(" · ")}</div>}
                  </div>
                  <StatusBadge status={p.status} />
                </div>
                {showAvail && availOf.has(p.id) && <div className="x-pcard-avail"><Badge tone={availOf.get(p.id) === "AVAILABLE" ? "success" : "danger"}>{availOf.get(p.id) === "AVAILABLE" ? "Available" : "Out of stock"}</Badge></div>}
                <dl className="x-pcard-prices">
                  <div><dt>Pieces / case</dt><dd>{p.piecesPerCase ?? "—"}</dd></div>
                  <div><dt>Piece MRP</dt><dd>{p.pieceMrp ? money(p.pieceMrp) : "—"}</dd></div>
                  <div><dt>Case MRP</dt><dd>{p.caseMrp ? money(p.caseMrp) : "—"}</dd></div>
                  <div className="key"><dt>Retailer price / case</dt><dd>{p.retailerCasePrice ? money(p.retailerCasePrice) : noPrice ? <Badge tone="warn">Pending retailer price</Badge> : "—"}</dd></div>
                  {staff && <div><dt>Distributor / case</dt><dd>{p.distributorCasePrice ? money(p.distributorCasePrice) : "—"}</dd></div>}
                </dl>
              </li>);
          })}</ul>)}
        {!q.isLoading && list.length > 0 && <div className="x-pager"><span>{list.length} {list.length === 1 ? "product" : "products"}</span></div>}
      </Card>
    </>
  );
}
