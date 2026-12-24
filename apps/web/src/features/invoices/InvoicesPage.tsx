import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { InvoiceList } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate } from "../../lib/format.ts";
import { Card, EmptyState, ErrorState, LinkButton, PageHeader, Pager, SearchBox, Segmented, SelectField, SkeletonRows } from "../../components/ui.tsx";
import { INV, InvoiceBadge, live, rs } from "./shared.tsx";

const LIMIT = 25;
type Filter = "ALL" | "DRAFT" | "ISSUED" | "PARTIALLY_PAID" | "PAID" | "CANCELLED";
const SOURCES = [{ value: "", label: "Any source" }, { value: "ORDER", label: "From an order" }, { value: "MANUAL", label: "Manual" }];

function useDebounced<T>(value: T, ms = 300): T {
  const [v, setV] = useState(value);
  useEffect(() => { const t = setTimeout(() => setV(value), ms); return () => clearTimeout(t); }, [value, ms]);
  return v;
}

/** Staff see every invoice (drafts too); a salesman sees invoices for his shops; a customer sees only his own issued invoices. The server enforces all of it. */
export function InvoicesPage() {
  const can = useCan(), manage = can("invoice:manage"), canOrder = can("order:create"), customer = !can("order:manage") && !manage && !can("sale:read");
  const [status, setStatus] = useState<Filter>("ALL"), [search, setSearch] = useState(""), [source, setSource] = useState(""), [from, setFrom] = useState(""), [to, setTo] = useState(""), [offset, setOffset] = useState(0);
  const q = useDebounced(search.trim());
  useEffect(() => setOffset(0), [status, q, source, from, to]);
  const list = useQuery({
    queryKey: [INV, "list", status, q, source, from, to, offset],
    queryFn: () => api(`/invoices?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(status !== "ALL" ? { status } : {}), ...(q ? { search: q } : {}), ...(source ? { source } : {}), ...(from ? { dateFrom: from } : {}), ...(to ? { dateTo: to } : {}) })}`, {}, InvoiceList),
    ...live,
  });
  const opts: { value: Filter; label: string }[] = [{ value: "ALL", label: "All" }, ...(manage ? [{ value: "DRAFT" as const, label: "Drafts" }] : []), { value: "ISSUED", label: "Unpaid" },
    { value: "PARTIALLY_PAID", label: "Part paid" }, { value: "PAID", label: "Paid" }, { value: "CANCELLED", label: "Cancelled" }];
  const filtered = status !== "ALL" || !!q || !!source || !!from || !!to;
  return (
    <>
      <PageHeader title={customer ? "My invoices" : "Invoices"} subtitle={manage ? "Create a draft from an order or by hand, check it, then issue it. An issued invoice is never edited: cancel and re-issue instead. Invoices never change stock." : "Invoices issued to your shops. Open one to view, print, download or share it."}
        actions={manage && canOrder ? <LinkButton to="/invoices/new" icon="plus">New order</LinkButton> : undefined} />
      <Card>
        <div className="x-toolbar x-inv-filters">
          <SearchBox value={search} onChange={setSearch} placeholder={customer ? "Search invoice number" : "Search invoice number, shop or order"} />
          <Segmented value={status} onChange={setStatus} options={opts} />
          <div className="x-inv-filter-row x-filter-panel">
            {!customer && <SelectField label="Source" value={source} onChange={e => setSource(e.target.value)} options={SOURCES} />}
            <div className="x-field"><label htmlFor="inv-from">From</label><input id="inv-from" className="x-input" type="date" value={from} max={to || undefined} onChange={e => setFrom(e.target.value)} /></div>
            <div className="x-field"><label htmlFor="inv-to">To</label><input id="inv-to" className="x-input" type="date" value={to} min={from || undefined} onChange={e => setTo(e.target.value)} /></div>
          </div>
        </div>
        {list.isLoading ? <SkeletonRows onRetry={() => list.refetch()} /> : list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()} /> : (list.data?.items.length ?? 0) === 0 ? (
          <EmptyState icon="file" title={filtered ? "No invoices match" : "No invoices yet"} action={manage && canOrder && !filtered ? <LinkButton to="/invoices/new" icon="plus">New order</LinkButton> : undefined}>
            {filtered ? "Try a different filter or date range." : manage ? "Create one from an order, or start a manual invoice." : "Invoices issued to you will appear here."}</EmptyState>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards x-table--rich" aria-label="Invoices"><thead><tr><th>Invoice</th>{!customer && <th>Shop</th>}<th>Date</th><th>Order</th><th className="num">Gross</th><th className="num">Payable</th><th>Status</th></tr></thead><tbody>
            {list.data!.items.map(r => (
              <tr key={r.id}><td className="lead"><Link to={`/invoices/${r.id}`}>{r.invoiceNumber ?? "Draft (not numbered)"}</Link></td>
                {!customer && <td data-label="Shop">{r.shopName}<div className="muted small">{r.customerCode}</div></td>}
                <td data-label="Date">{formatDate(r.invoiceDate)}</td><td data-label="Order">{r.orderNumber ? <Link to={`/orders/${r.orderId}`}>{r.orderNumber}</Link> : <span className="muted">Manual</span>}</td>
                <td className="num x-amt" data-label="Gross">{rs(r.grandTotal)}</td><td className="num x-amt x-amt--due" data-label="Payable">{rs(r.amountPayable)}</td><td data-label="Status"><InvoiceBadge status={r.displayStatus} /></td></tr>
            ))}
          </tbody></table></div>)}
        {list.data && <div className="x-inv-total muted small" data-testid="invoice-issued-total">Issued in this view: <b>{rs(list.data.issuedTotal)}</b> · {list.data.total} invoice{list.data.total === 1 ? "" : "s"}</div>}
        {list.data && <Pager offset={offset} limit={LIMIT} total={list.data.total} onPage={setOffset} />}
      </Card>
    </>
  );
}
