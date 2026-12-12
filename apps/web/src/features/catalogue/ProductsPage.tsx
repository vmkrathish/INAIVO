import { useEffect, useState, type CSSProperties } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { z } from "zod";
import { Availability, Product } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { money } from "../../lib/format.ts";
import { filterOptions, filterProducts, NO_FILTERS, type FilterOption, type ProductFilters } from "../../lib/productFilters.ts";
import { BrandTag, CategoryTag } from "../../components/Tags.tsx";
import { brandTint } from "../../lib/tag-colors.ts";
import { Badge, Button, Card, DemoTag, EmptyState, ErrorState, LinkButton, PageHeader, SearchBox, Segmented, SelectField, SkeletonRows, StatusBadge, Thumb } from "../../components/ui.tsx";

type Status = "ALL" | "APPROVED" | "PENDING" | "INACTIVE" | "REJECTED";

export function ProductsPage() {
  const can = useCan(), staff = can("product:write");
  // Everyone opens on the approved catalogue; staff reach Pending / Inactive / Rejected / All through the explicit filter below.
  const [search, setSearch] = useState(""), [debounced, setDebounced] = useState(""), [status, setStatus] = useState<Status>("APPROVED"), [filters, setFilters] = useState<ProductFilters>(NO_FILTERS);
  useEffect(() => { const t = setTimeout(() => setDebounced(search), 250); return () => clearTimeout(t); }, [search]);
  const q = useQuery({
    queryKey: ["products", status, debounced],
    queryFn: () => api(`/products?${new URLSearchParams({ ...(staff ? { status } : {}), ...(debounced ? { search: debounced } : {}) })}`, {}, z.array(Product)),
  });
  const all = q.data ?? [], list = filterProducts(all, filters);
  const catOptions = filterOptions(all, "category", filters), brandOptions = filterOptions(all, "brand", filters), nameOf = (o: FilterOption[], id: string) => o.find(x => x.value === id)?.label ?? "";
  // Customers and salesmen see only "Available" / "Out of stock": never quantities, costs or locations. Refreshed so a sold-out item does not look orderable.
  const showAvail = !can("inventory:read");
  const avail = useQuery({ queryKey: ["inventory", "availability"], enabled: showAvail, queryFn: () => api("/inventory/availability", {}, z.array(Availability)), refetchInterval: 60_000, refetchOnWindowFocus: true, staleTime: 10_000 });
  const availOf = new Map((avail.data ?? []).map(a => [a.productId, a.status]));
  const filtered = !!debounced || !!filters.categoryId || !!filters.brandId || status !== "APPROVED";
  return (
    <>
      <PageHeader title="Products" subtitle="The approved catalogue with piece MRP, case MRP and the retailer's price per case." actions={staff ? <LinkButton to="/products/new" icon="plus">Add product</LinkButton> : undefined} />
      <Card>
        <div className="x-toolbar">
          <SearchBox value={search} onChange={setSearch} placeholder="Search name, code or barcode" />
          {staff && <Segmented value={status} onChange={setStatus} options={[{ value: "ALL", label: "All" }, { value: "APPROVED", label: "Approved" }, { value: "PENDING", label: "Pending" }, { value: "INACTIVE", label: "Inactive" }, { value: "REJECTED", label: "Rejected" }]} />}
          <div style={{ minWidth: 190 }}><SelectField label="" aria-label="Filter by category" value={filters.categoryId} onChange={e => setFilters(f => ({ ...f, categoryId: e.target.value }))} placeholder="All categories" options={catOptions} /></div>
          <div style={{ minWidth: 190 }}><SelectField label="" aria-label="Filter by brand" value={filters.brandId} onChange={e => setFilters(f => ({ ...f, brandId: e.target.value }))} placeholder="All brands" options={brandOptions} /></div>
          {(filters.categoryId || filters.brandId) && <Button variant="secondary" icon="x" onClick={() => setFilters(NO_FILTERS)}>Clear filters</Button>}
          <Button variant="secondary" icon="refresh" loading={q.isFetching && !q.isLoading} onClick={() => { void q.refetch(); }} aria-label="Refresh products">Refresh</Button>
        </div>
        {(filters.categoryId || filters.brandId) && <div className="x-filter-chips" aria-label="Selected filters">
          {filters.categoryId && <span className="x-chip">Category: <b>{nameOf(catOptions, filters.categoryId)}</b><button aria-label="Remove category filter" onClick={() => setFilters(f => ({ ...f, categoryId: "" }))}>×</button></span>}
          {filters.brandId && <span className="x-chip">Brand: <b>{nameOf(brandOptions, filters.brandId)}</b><button aria-label="Remove brand filter" onClick={() => setFilters(f => ({ ...f, brandId: "" }))}>×</button></span>}
        </div>}
        {q.isLoading ? <SkeletonRows onRetry={() => q.refetch()} /> : q.isError ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : list.length === 0 ? (
          <EmptyState icon="package" title={filtered ? "No products match" : "No products yet"} action={!filtered && staff ? <LinkButton to="/products/new" icon="plus">Add the first product</LinkButton> : undefined}>{filtered ? "Try a different search or filter." : "Products appear here once they are added and approved."}</EmptyState>
        ) : (
          <ul className="x-pgrid" aria-label="Products">{list.map(p => {
            const noPrice = !p.retailerCasePrice && p.status !== "INACTIVE" && p.status !== "REJECTED";
            return (
              <li key={p.id} className={`x-pcard st-${p.status.toLowerCase()}`} style={{ "--brand-accent": brandTint(p.brand).accent } as CSSProperties}>
                <div className="x-pcard-top">
                  <Thumb fileId={p.imageFileId} name={p.name} />
                  <div className="x-pcard-id">
                    <Link className="x-pcard-name" to={`/products/${p.id}`}>{p.name}</Link>{p.piecesPerCase ? <div className="muted small">{p.piecesPerCase} Qty / {/glass bottle/i.test(p.name) ? "Tray" : "Case"}</div> : null}
                    <div className="x-pcard-code"><span>{p.productCode}</span>{p.productCode.startsWith("DEMO-") && <DemoTag />}</div>
                    {(p.category || p.brand) && <div className="x-sc-tags" aria-label="Brand and category">{p.brand && <BrandTag name={p.brand} />}{p.category && <CategoryTag name={p.category} />}</div>}
                  </div>
                  <StatusBadge status={p.status} />
                </div>
                {showAvail && availOf.has(p.id) && <div className="x-pcard-avail"><Badge tone={availOf.get(p.id) === "AVAILABLE" ? "success" : "danger"}>{availOf.get(p.id) === "AVAILABLE" ? "Available" : "Out of stock"}</Badge></div>}
                <dl className="x-pcard-prices">
                  <div className="t-pack"><dt>Pieces / case</dt><dd>{p.piecesPerCase ?? "—"}</dd></div>
                  <div className="t-piece"><dt>Piece MRP</dt><dd>{p.pieceMrp ? money(p.pieceMrp) : "—"}</dd></div>
                  <div className="t-case"><dt>Case MRP</dt><dd>{p.caseMrp ? money(p.caseMrp) : "—"}</dd></div>
                  <div className="key"><dt>Retailer price / case</dt><dd>{p.retailerCasePrice ? money(p.retailerCasePrice) : noPrice ? <Badge tone="warn">Price not yet approved</Badge> : "—"}</dd></div>
                </dl>
              </li>);
          })}</ul>)}
        {!q.isLoading && list.length > 0 && <div className="x-pager"><span>{list.length} {list.length === 1 ? "product" : "products"}</span></div>}
      </Card>
    </>
  );
}
