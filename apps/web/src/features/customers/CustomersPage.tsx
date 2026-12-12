import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link, useNavigate } from "react-router-dom";
import { z } from "zod";
import { CustomerPage, RouteRow } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { formatDate, money } from "../../lib/format.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { customerError } from "./errors.ts";
import { Button, Card, EmptyState, ErrorState, PageHeader, Pager, SearchBox, Segmented, SelectField, Skeleton, StatCard, StatusBadge } from "../../components/ui.tsx";

const LIMIT = 25;
const ROUTE_RETRY = "__retry-routes", ROUTE_INFO = "__routes-info";   // pseudo-options in the Route dropdown that never become a filter
export const BALANCE_OPTIONS = [{ value: "", label: "All balances" }, { value: "outstanding", label: "Outstanding dues" }, { value: "zero", label: "Zero balance" }, { value: "credit", label: "Credit balance" }];

/** Owed (red) and credit (green) always carry a word as well as a colour. */
export function Owed({ value }: { value: string | null | undefined }) {
  if (value == null) return <span className="muted">—</span>;
  const owes = Number(value) > 0;
  return <span className={owes ? "x-money x-money--owed" : "x-money"}>{money(value)}{owes && <span className="x-money-note">Due</span>}</span>;
}
export function Credit({ value }: { value: string | null | undefined }) {
  if (value == null) return <span className="muted">—</span>;
  const has = Number(value) > 0;
  return <span className={has ? "x-money x-money--credit" : "x-money"}>{money(value)}{has && <span className="x-money-note">Credit</span>}</span>;
}

/** Where a customer stands on payment, from the two balances the server sent (nothing is calculated here). Unknown balances show a dash, never "settled". */
export function PaymentState({ c }: { c: { outstanding: string | null; creditBalance: string | null; lastInvoiceDate: string | null } }) {
  if (c.outstanding == null) return <span className="muted">—</span>;
  if (Number(c.outstanding) > 0) return <span className="x-money x-money--owed">Dues pending</span>;
  if (Number(c.creditBalance ?? 0) > 0) return <span className="x-money x-money--credit">In credit</span>;
  return <span className="muted">{c.lastInvoiceDate ? "Settled" : "No invoices yet"}</span>;
}

export function CustomersPage() {
  const nav = useNavigate(), staff = useAuth(s => s.user?.role) !== "SALESMAN";
  const [search, setSearch] = useState(""), [debounced, setDebounced] = useState(""), [route, setRoute] = useState(""), [status, setStatus] = useState("ACTIVE"), [balance, setBalance] = useState(""), [offset, setOffset] = useState(0);
  useEffect(() => { const t = setTimeout(() => { setDebounced(search); setOffset(0); }, 250); return () => clearTimeout(t); }, [search]);
  const routes = useQuery({ queryKey: ["routes", "active"], queryFn: () => api("/routes", {}, z.array(RouteRow)), staleTime: 60_000 });
  const q = useQuery({
    queryKey: ["customers", debounced, route, status, balance, offset], placeholderData: prev => prev,
    queryFn: () => api(`/customers?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(debounced ? { search: debounced } : {}), ...(route ? { routeId: route } : {}), ...(status ? { status } : {}), ...(balance ? { balance } : {}) })}`, {}, CustomerPage),
  });
  // The Route dropdown: the real, ACTIVE routes by id. "No route assigned" is a staff choice (a salesman never sees unrouted customers). A failed or slow routes request says so
  // (and can be retried) instead of silently leaving only "All routes" and "No route assigned".
  const routeList = (routes.data ?? []).filter(r => r.active);
  const routeOptions = [
    ...(staff ? [{ value: "none", label: "No route assigned" }] : []),
    ...routeList.map(r => ({ value: r.id, label: r.name })),
    ...(routes.isError ? [{ value: ROUTE_RETRY, label: "Couldn't load routes — select to retry" }] : routes.isPending ? [{ value: ROUTE_INFO, label: "Loading routes…" }] : routeList.length === 0 ? [{ value: ROUTE_INFO, label: "No routes available" }] : []),
  ];
  const pickRoute = (v: string) => { if (v === ROUTE_RETRY) { void routes.refetch(); return; } if (v === ROUTE_INFO) return; setRoute(v); setOffset(0); };
  const filtered = !!(debounced || route || balance || status !== "ACTIVE");
  const clear = () => { setSearch(""); setDebounced(""); setRoute(""); setBalance(""); setStatus("ACTIVE"); setOffset(0); };
  const s = q.data?.summary, wait = (w: number) => (q.isError ? <span className="muted" aria-label="Not available">—</span> : <Skeleton h={28} w={w} />);   // a failed request must not leave a loading placeholder behind
  return (
    <>
      <PageHeader title="Customers" subtitle="Manage customer accounts, routes, outstanding balances and transaction history." />
      <div className="x-grid cols-4" data-testid="customer-cards">
        <StatCard icon="store" label="Total active customers" value={s ? s.activeCustomers : wait(60)} hint={s ? `${s.allCustomers} customers in all` : undefined} />
        {staff && <StatCard icon="rupee" tone="danger" label="Total outstanding balance" value={s ? money(s.totalOutstanding) : wait(110)} hint="Owed to the agency on issued invoices" />}
        {staff && <StatCard icon="wallet" tone="info" label="Total customer credit" value={s ? money(s.totalCredit) : wait(110)} hint="Held for customers, owed to them" />}
        {staff && <StatCard icon="alert" tone="amber" label="Customers with outstanding dues" value={s ? (s.customersWithDues ?? 0) : wait(60)} hint="At least one unpaid issued invoice" />}
      </div>
      <Card>
        <div className="x-toolbar">
          <SearchBox value={search} onChange={setSearch} placeholder="Search name, shop, phone or customer ID" />
          <div style={{ minWidth: 170 }}><SelectField label="" aria-label="Filter by route" value={route} onChange={e => pickRoute(e.target.value)} placeholder="All routes"
            options={routeOptions} /></div>
          <div style={{ minWidth: 140 }}><SelectField label="" aria-label="Filter by status" value={status} onChange={e => { setStatus(e.target.value); setOffset(0); }} placeholder="All statuses"
            options={[{ value: "ACTIVE", label: "Active" }, { value: "INACTIVE", label: "Inactive" }, { value: "SUSPENDED", label: "Suspended" }]} /></div>
          {staff && <Segmented className="x-seg--scroll" value={balance} onChange={v => { setBalance(v); setOffset(0); }} options={BALANCE_OPTIONS} />}
          {filtered && <Button variant="secondary" sm onClick={clear}>Clear filters</Button>}
        </div>
        {q.isLoading ? <div className="x-card-pad" aria-busy="true" aria-label="Loading customers">{[0, 1, 2, 3, 4].map(i => <div key={i} style={{ marginBottom: 14 }}><Skeleton h={22} /></div>)}</div>
          : q.isError ? <ErrorState error={customerError(q.error)} onRetry={() => q.refetch()} />
          : q.data!.items.length === 0 ? <EmptyState icon="store" title={filtered ? "No customers match these filters" : "No customers yet"} action={filtered ? <Button variant="secondary" onClick={clear}>Clear filters</Button> : undefined}>
              {filtered ? "Try a different search, route or status. Filters work together." : "Customers added by the agency appear here."}</EmptyState>
          : (
            <div className="x-table-wrap"><table className="x-table cards x-table--rich x-custlist" data-testid="customer-table">
              <thead><tr><th>Customer ID</th><th>Customer</th><th>Shop / business</th><th>Contact</th><th>Route</th>{staff && <th className="num">Outstanding</th>}{staff && <th className="num">Credit balance</th>}{staff && <th>Payment</th>}<th>Status</th><th>Last invoice</th><th>Actions</th></tr></thead>
              <tbody>{q.data!.items.map(c => (
                <tr key={c.id} className="x-row-click" onClick={() => nav(`/customers/${c.id}`)}>
                  <td data-label="Customer ID" className="nowrap"><code className="small">{c.customerCode}</code></td>
                  <td className="lead" data-label="Customer"><Link to={`/customers/${c.id}`} onClick={e => e.stopPropagation()}><b>{c.ownerName}</b></Link></td>
                  <td data-label="Shop / business">{c.shopName}</td>
                  <td data-label="Contact" className="nowrap">{c.phone}</td>
                  <td data-label="Route">{c.routeName ?? <span className="muted">No route</span>}</td>
                  {staff && <td data-label="Outstanding" className="num"><Owed value={c.outstanding} /></td>}
                  {staff && <td data-label="Credit balance" className="num"><Credit value={c.creditBalance} /></td>}
                  {staff && <td data-label="Payment"><PaymentState c={c} /></td>}
                  <td data-label="Status"><StatusBadge status={c.status} /></td>
                  <td data-label="Last invoice" className="muted nowrap">{c.lastInvoiceDate ? formatDate(c.lastInvoiceDate) : "No invoice yet"}</td>
                  <td data-label="Actions"><Link className="x-btn secondary sm" to={`/customers/${c.id}`} onClick={e => e.stopPropagation()} aria-label={`View profile of ${c.shopName}`}>View</Link></td>
                </tr>))}</tbody>
            </table></div>)}
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </Card>
    </>
  );
}
