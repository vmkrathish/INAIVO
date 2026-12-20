import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link, useNavigate } from "react-router-dom";
import { z } from "zod";
import { CustomerPage, CustomerRow, RouteRow } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { formatDate, money } from "../../lib/format.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { customerError } from "./errors.ts";
import { Icon } from "../../components/Icon.tsx";
import { Badge, Button, Card, EmptyState, ErrorState, PageHeader, Pager, SearchBox, Segmented, SelectField, Skeleton, StatCard, StatusBadge } from "../../components/ui.tsx";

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


/** A record imported without a value can hold a placeholder dash. That is "not recorded", not a name or an address, so it is never shown as one. */
export const real = (v: string | null | undefined): string | null => { const t = (v ?? "").trim(); return t === "" || /^[-–—.\s]+$/.test(t) ? null : t; };
/** The first letter of the customer or store name, upper-cased; null when there is no name to take it from. */
export const customerInitial = (name: string | null | undefined): string | null => { const t = real(name); return t ? (Array.from(t.replace(/^[^\p{L}\p{N}]+/u, ""))[0] ?? Array.from(t)[0]).toUpperCase() : null; };
/** One of four greens, fixed by the initial itself, so a customer keeps the same colour on every render and every device. */
export const avatarTone = (initial: string | null) => (initial ? (initial.codePointAt(0) ?? 0) % 4 : 0);

export function Avatar({ name }: { name: string | null }) {
  const i = customerInitial(name);
  return <span className={`x-avatar tone-${avatarTone(i)}`} aria-hidden="true">{i ?? <Icon name="store" />}</span>;
}

function Field({ icon, label, value, wide }: { icon: string; label: string; value: string | null; wide?: boolean }) {
  return <div className={wide ? "x-ci wide" : "x-ci"}><dt><Icon name={icon} size={13} />{label}</dt><dd className={value ? "" : "none"}>{value ?? "Not recorded"}</dd></div>;
}

type Row = z.infer<typeof CustomerRow>;
function CustomerCard({ c, staff, onOpen }: { c: Row; staff: boolean; onOpen: () => void }) {
  const name = real(c.shopName) ?? real(c.ownerName), title = name ?? "Unnamed customer";
  const owes = c.outstanding != null && Number(c.outstanding) > 0, credit = c.creditBalance != null && Number(c.creditBalance) > 0;
  const address = [real(c.address), real(c.city)].filter(Boolean).join(", ") || null;
  return (
    <article className="x-ccard x-row-click" data-testid="customer-card" onClick={onOpen}>
      <header className="x-ccard-head">
        <Avatar name={name} />
        <div className="x-ccard-id">
          <Link className="x-ccard-name" to={`/customers/${c.id}`} onClick={e => e.stopPropagation()} aria-label={`View profile of ${c.shopName}`}>{title}</Link>
          <code className="x-ccard-code">{c.customerCode}</code>
        </div>
        <StatusBadge status={c.status} />
      </header>
      <dl className="x-ccard-info" aria-label="Contact and location">
        <Field icon="user" label="Owner" value={real(c.ownerName)} />
        <Field icon="phone" label="Phone" value={real(c.phone)} />
        <Field icon="route" label="Route" value={c.routeName ?? "No route"} />
        <Field icon="pin" label="Address" value={address} />
      </dl>
      {staff && (
        <div className="x-ccard-fin" aria-label="Financial summary">
          <div className={owes ? "x-cf owed" : "x-cf"}><span className="k">Outstanding</span><span className="v"><Owed value={c.outstanding} /></span></div>
          <div className={credit ? "x-cf credit" : "x-cf"}><span className="k">Credit balance</span><span className="v"><Credit value={c.creditBalance} /></span></div>
          <div className="x-cf pay"><span className="k">Payment</span><span className="v"><PaymentBadge c={c} /></span></div>
        </div>)}
      <footer className="x-ccard-foot"><Icon name="calendar" size={13} />{c.lastInvoiceDate ? <>Last invoice <b>{formatDate(c.lastInvoiceDate)}</b></> : "No invoice yet"}</footer>
    </article>
  );
}

/** The same states as PaymentState, as a badge (words as well as colour). */
export function PaymentBadge({ c }: { c: { outstanding: string | null; creditBalance: string | null; lastInvoiceDate: string | null } }) {
  if (c.outstanding == null) return <span className="muted">—</span>;
  if (Number(c.outstanding) > 0) return <Badge tone="danger">Dues pending</Badge>;
  if (Number(c.creditBalance ?? 0) > 0) return <Badge tone="success">In credit</Badge>;
  return c.lastInvoiceDate ? <Badge tone="success">Settled</Badge> : <Badge>No invoices yet</Badge>;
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
      <div className="x-cust-stats" data-testid="customer-cards">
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
            <div className="x-cust-grid" data-testid="customer-table">{q.data!.items.map(c => <CustomerCard key={c.id} c={c} staff={staff} onOpen={() => nav(`/customers/${c.id}`)} />)}</div>)}
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </Card>
    </>
  );
}
