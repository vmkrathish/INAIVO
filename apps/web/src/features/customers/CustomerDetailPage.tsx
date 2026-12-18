import { useEffect, useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Link, useParams } from "react-router-dom";
import type { ZodSchema } from "zod";
import { CustomerActivityPage, CustomerDetail, CustomerFinancials, CustomerInvoicePage, CustomerOrderPage, CustomerPaymentPage } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDate, formatDateTime, money } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, CardHead, ConfirmDialog, EmptyState, errorText, ErrorState, Field, LinkButton, PageHeader, PageLoader, Pager, SearchBox, SelectField, Skeleton, StatCard, StatusBadge, Tabs, useToast } from "../../components/ui.tsx";
import { Credit, Owed } from "./CustomersPage.tsx";
import { customerError } from "./errors.ts";

const LIMIT = 10;
const INVOICE_STATUS: Record<string, ["" | "success" | "warn" | "danger" | "info", string]> = {
  DRAFT: ["warn", "Draft (not issued)"], ISSUED: ["success", "Issued"], REVISION_PENDING: ["warn", "Revision pending"], ACKNOWLEDGED: ["info", "Acknowledged"], CANCELLED: ["danger", "Cancelled"],
};
const PAY_STATUS: Record<string, ["" | "success" | "warn" | "danger" | "info", string]> = { PAID: ["success", "Paid"], PART_PAID: ["warn", "Part paid"], UNPAID: ["danger", "Unpaid"] };
const VERIFY: Record<string, ["" | "success" | "warn" | "danger" | "info", string]> = { CONFIRMED: ["success", "Verified"], PENDING: ["warn", "Pending verification"], REJECTED: ["danger", "Rejected"], REVERSED: ["danger", "Reversed"] };
const CONFIRM: Record<string, ["" | "success" | "warn" | "danger" | "info", string]> = { CONFIRMED: ["success", "Confirmed"], AWAITING_CONFIRMATION: ["warn", "Awaiting confirmation"], CANCELLED: ["danger", "Cancelled"] };
const FULFIL: Record<string, ["" | "success" | "warn" | "danger" | "info", string]> = { FULFILLED: ["success", "Fulfilled"], PARTIAL: ["warn", "Partly fulfilled"], NOT_STARTED: ["", "Not started"], CANCELLED: ["danger", "Cancelled"] };
const tag = (m: Record<string, ["" | "success" | "warn" | "danger" | "info", string]>, k: string | null | undefined) => { if (!k) return <span className="muted">—</span>; const [tone, label] = m[k] ?? ["", k]; return <Badge tone={tone}>{label}</Badge>; };
/** Audit actions are recorded in database vocabulary ("customers insert"); show them in plain words. */
const plainAction = (a: string) => human(a.replace(/[._]/g, " ").replace(/\binsert\b/i, "created").replace(/\bupdate\b/i, "updated").replace(/\bdelete\b/i, "removed").replace(/\bauth login\b/i, "signed in").replace(/^(customers|users|invoices|orders|payments)\s+/i, ""));
const human = (s: string) => s.charAt(0) + s.slice(1).toLowerCase().replace(/_/g, " ");
const METHOD: Record<string, string> = { CASH: "Cash", UPI: "UPI", BANK_TRANSFER: "Bank transfer", CHEQUE: "Cheque", CARD: "Card" };

/** One section's rows: its own query, filters and page, so sections never reset each other. */
function useList<T>(id: string, part: string, schema: ZodSchema<T>, params: Record<string, string>, enabled = true) {
  const [offset, setOffset] = useState(0);
  const key = JSON.stringify(params);
  useEffect(() => setOffset(0), [key]);
  const q = useQuery({
    queryKey: ["customer", id, part, key, offset], enabled, placeholderData: prev => prev,
    queryFn: () => api(`/customers/${id}/${part}?${new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...Object.fromEntries(Object.entries(params).filter(([, v]) => v)) })}`, {}, schema),
  });
  return { q, offset, setOffset };
}
function Loading() { return <div className="x-card-pad" aria-busy="true" aria-label="Loading">{[0, 1, 2].map(i => <div key={i} style={{ marginBottom: 12 }}><Skeleton h={20} /></div>)}</div>; }
function Body({ q, empty, children }: { q: { isLoading: boolean; isError: boolean; error: unknown; refetch: () => unknown; data?: { items: unknown[] } }; empty: ReactNode; children: () => ReactNode }) {
  if (q.isLoading) return <Loading />;
  if (q.isError) return <ErrorState error={customerError(q.error)} onRetry={() => q.refetch()} />;
  return q.data!.items.length === 0 ? <>{empty}</> : <>{children()}</>;
}

export function CustomerDetailPage() {
  const { id = "" } = useParams(), role = useAuth(s => s.user?.role), can = useCan(), qc = useQueryClient(), toast = useToast();
  const staff = role === "ADMIN" || role === "OFFICE_STAFF", admin = role === "ADMIN";
  const [tab, setTab] = useState<"invoices" | "payments" | "orders" | "activity">("invoices"), [confirm, setConfirm] = useState(false);
  const c = useQuery({ queryKey: ["customer", id], queryFn: () => api(`/customers/${id}`, {}, CustomerDetail), retry: false });
  const fin = useQuery({ queryKey: ["customer", id, "financials"], enabled: staff, queryFn: () => api(`/customers/${id}/financial-summary`, {}, CustomerFinancials) });
  const status = useMutation({
    mutationFn: (s: string) => api(`/customers/${id}`, { method: "PATCH", body: JSON.stringify({ status: s }) }, CustomerDetail),
    onSuccess: (_d, s) => { qc.invalidateQueries({ queryKey: ["customer", id] }); qc.invalidateQueries({ queryKey: ["customers"] }); setConfirm(false); toast.success(s === "ACTIVE" ? "Customer activated" : "Customer deactivated"); },
    onError: e => toast.error(errorText(e)),
  });
  if (c.isLoading) return <PageLoader label="Loading customer" />;
  if (c.isError) return <Card><ErrorState error={customerError(c.error)} onRetry={() => c.refetch()} /></Card>;
  const u = c.data!, canEdit = can("user:update:customer") || can("user:update");
  const tabs = [{ value: "invoices" as const, label: "Invoice history" }, ...(staff ? [{ value: "payments" as const, label: "Payment history" }] : []), { value: "orders" as const, label: "Order history" }, ...(admin ? [{ value: "activity" as const, label: "Activity" }] : [])];
  return (
    <>
      <PageHeader crumbs={[{ to: "/customers", label: "Customers" }, { label: u.shopName }]}
        title={<span style={{ display: "inline-flex", gap: 12, alignItems: "center", flexWrap: "wrap" }}>{u.shopName}<StatusBadge status={u.status} /></span>}
        subtitle={<>{u.ownerName} · <code className="small">{u.customerCode}</code></>}
        actions={(canEdit || (can("order:create") && u.status === "ACTIVE")) && <>
          {can("order:create") && u.status === "ACTIVE" && <LinkButton to={`/create-bill?${new URLSearchParams({ customer: u.id, q: u.customerCode })}`} icon="cart">Create Bill</LinkButton>}
          {canEdit && <LinkButton to={`/users/${u.userId}/edit?returnTo=/customers/${u.id}`} variant="secondary" icon="edit">Edit profile</LinkButton>}
          {canEdit && (u.status === "ACTIVE" ? <Button variant="danger-outline" onClick={() => setConfirm(true)}>Deactivate</Button> : <Button loading={status.isPending} onClick={() => status.mutate("ACTIVE")}>Activate</Button>)}
        </>} />
      {u.status !== "ACTIVE" && <Banner tone="warn">This customer is {u.status.toLowerCase()}. They cannot sign in, and the account stays in history.</Banner>}

      <div data-testid="customer-identity"><Card><CardHead title="Customer identity" /><div className="x-card-pad"><dl className="x-dl x-dl--wide">
        <dt>Customer name</dt><dd>{u.ownerName}</dd><dt>Shop / business</dt><dd>{u.shopName}</dd><dt>Customer ID</dt><dd><code className="small">{u.customerCode}</code></dd>
        <dt>Phone</dt><dd>{u.phone}</dd><dt>Email</dt><dd>{u.email ?? <span className="muted">Not available</span>}</dd>
        <dt>Address</dt><dd>{[u.address, u.city, u.state, u.postalCode].filter(Boolean).join(", ")}</dd>{u.gstin && <><dt>GSTIN</dt><dd>{u.gstin}</dd></>}
        <dt>Assigned route</dt><dd>{u.routeName ?? <span className="muted">No route</span>}</dd><dt>Account status</dt><dd><StatusBadge status={u.status} /></dd>
        <dt>Created</dt><dd>{formatDateTime(u.createdAt)}{u.createdByName ? ` by ${u.createdByName}` : ""}</dd><dt>Last updated</dt><dd>{formatDateTime(u.updatedAt)}{u.updatedByName ? ` by ${u.updatedByName}` : ""}</dd>
      </dl></div></Card></div>

      {staff && <Financials fin={fin} />}
      {staff && <OutstandingInvoices id={id} />}

      <Card>
        <div className="x-card-pad" style={{ paddingBottom: 0 }}><Tabs value={tab} onChange={setTab} tabs={tabs} /></div>
        {tab === "invoices" && <InvoiceHistory id={id} staff={staff} />}
        {tab === "payments" && staff && <PaymentHistory id={id} />}
        {tab === "orders" && <OrderHistory id={id} />}
        {tab === "activity" && admin && <Activity id={id} />}
      </Card>
      {confirm && <ConfirmDialog title={`Deactivate ${u.shopName}?`} confirmLabel="Deactivate" danger busy={status.isPending} onClose={() => setConfirm(false)} onConfirm={() => status.mutate("INACTIVE")}>
        <span>They will be signed out and cannot place orders. Their invoices, payments and history are kept exactly as they are.</span></ConfirmDialog>}
    </>
  );
}

function Financials({ fin }: { fin: { isLoading: boolean; isError: boolean; error: unknown; refetch: () => unknown; data?: import("zod").infer<typeof CustomerFinancials> } }) {
  if (fin.isError) return <Card><CardHead title="Financial overview" /><ErrorState error={customerError(fin.error)} onRetry={() => fin.refetch()} /></Card>;
  const f = fin.data, v = (x: ReactNode) => (f ? x : <Skeleton h={28} w={100} />);
  return (
    <section aria-label="Financial overview" data-testid="customer-financials">
      <h2 className="x-section-title">Financial overview</h2>
      <div className="x-grid cols-3">
        <StatCard icon="file" label="Total invoiced" value={v(money(f?.totalInvoiced))} hint={f ? `${f.issuedInvoiceCount} issued ${f.issuedInvoiceCount === 1 ? "invoice" : "invoices"}` : undefined} />
        <StatCard icon="check" label="Total amount paid" value={v(<span className="x-money--credit">{money(f?.totalPaid)}</span>)} hint="Confirmed payments received" />
        <StatCard icon="rupee" tone="danger" label="Outstanding balance" value={v(<span className={Number(f?.outstanding) > 0 ? "x-money--owed" : ""}>{money(f?.outstanding)}</span>)}
          hint={f ? `${f.outstandingInvoiceCount} unpaid ${f.outstandingInvoiceCount === 1 ? "invoice" : "invoices"}. Owed to the agency.` : undefined} />
        <StatCard icon="wallet" tone="info" label="Credit balance" value={v(<span className={Number(f?.creditBalance) > 0 ? "x-money--credit" : ""}>{money(f?.creditBalance)}</span>)} hint="Held for the customer. Owed to them, not by them." />
        <StatCard icon="shield" tone="slate" label="Credit limit (configured)" value={v(f?.creditLimit != null ? money(f.creditLimit) : "Not set")} hint="Saved on the profile. Not enforced by the workflow, so credit used and remaining are not calculated." />
        <StatCard icon="clock" tone="amber" label="Awaiting verification" value={v(money(f?.awaitingVerification))} hint={f ? `${f.awaitingVerificationCount} payment${f.awaitingVerificationCount === 1 ? "" : "s"}, not counted as received yet` : undefined} />
      </div>
      {f && f.draftInvoiceCount > 0 && <p className="muted small" data-testid="customer-draft-note">Not included above: {f.draftInvoiceCount} draft invoice{f.draftInvoiceCount === 1 ? "" : "s"} worth {money(f.draftInvoiceTotal)}.</p>}
      {f && <details className="x-defs"><summary>How these numbers are worked out</summary><dl className="x-dl">{Object.entries(f.definitions).map(([k, d]) => <div key={k} style={{ display: "contents" }}><dt>{human(k.replace(/([A-Z])/g, " $1").trim().replace(/ /g, "_"))}</dt><dd>{d}</dd></div>)}</dl></details>}
    </section>
  );
}

function OutstandingInvoices({ id }: { id: string }) {
  const { q, offset, setOffset } = useList(id, "invoices", CustomerInvoicePage, { outstanding: "true" });
  return (
    <div data-testid="customer-outstanding"><Card><CardHead title="Outstanding invoices" sub="Issued invoices with money still owed" />
      <Body q={q} empty={<EmptyState icon="check" title="Nothing outstanding">Every issued invoice for this customer is fully paid.</EmptyState>}>
        {() => <>
        <div className="x-table-wrap"><table className="x-table cards x-table--rich"><thead><tr><th>Invoice</th><th>Invoice date</th><th className="num">Gross amount</th><th className="num">Amount received</th><th className="num">Outstanding</th><th>Payment status</th></tr></thead>
          <tbody>{q.data!.items.map(i => <tr key={i.id}>
            <td className="lead" data-label="Invoice"><Link to={`/invoices/${i.id}`}>{i.invoiceNumber ?? "Draft"}</Link></td><td data-label="Invoice date" className="nowrap">{formatDate(i.invoiceDate)}</td>
            <td data-label="Gross amount" className="num">{money(i.grandTotal)}</td><td data-label="Amount received" className="num x-money--credit">{money(i.amountReceived)}</td>
            <td data-label="Outstanding" className="num"><Owed value={i.balance} /></td><td data-label="Payment status">{tag(PAY_STATUS, i.paymentStatus)}</td></tr>)}</tbody></table></div>
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </>}
      </Body>
    </Card></div>
  );
}

function InvoiceHistory({ id, staff }: { id: string; staff: boolean }) {
  const [search, setSearch] = useState(""), [status, setStatus] = useState(""), [from, setFrom] = useState(""), [to, setTo] = useState(""), [d, setD] = useState(""), [pay, setPay] = useState("");
  useEffect(() => { const t = setTimeout(() => setD(search), 250); return () => clearTimeout(t); }, [search]);
  const bad = !!from && !!to && from > to;
  const { q, offset, setOffset } = useList(id, "invoices", CustomerInvoicePage, { search: d, status, from: bad ? "" : from, to: bad ? "" : to, ...(pay === "unpaid" ? { outstanding: "true" } : {}), ...(pay === "paid" ? { paid: "true" } : {}) });
  const filtered = !!(d || status || from || to || pay);
  const clear = () => { setPay(""); setSearch(""); setD(""); setStatus(""); setFrom(""); setTo(""); };
  return (
    <div data-testid="customer-invoices">
      <div className="x-toolbar">
        <SearchBox value={search} onChange={setSearch} placeholder="Search invoice number" />
        <div style={{ minWidth: 170 }}><SelectField label="" aria-label="Filter by invoice status" value={status} onChange={e => setStatus(e.target.value)} placeholder="All statuses" options={Object.entries(INVOICE_STATUS).map(([value, [, label]]) => ({ value, label }))} /></div>
        {staff && <div style={{ minWidth: 170 }}><SelectField label="" aria-label="Filter by payment" value={pay} onChange={e => setPay(e.target.value)} placeholder="All invoices" options={[{ value: "unpaid", label: "Unpaid / part paid" }, { value: "paid", label: "Fully paid" }]} /></div>}
        <Field label="" aria-label="From date" type="date" value={from} onChange={e => setFrom(e.target.value)} /><Field label="" aria-label="To date" type="date" value={to} onChange={e => setTo(e.target.value)} />
        {filtered && <Button variant="secondary" sm onClick={clear}>Clear filters</Button>}
      </div>
      {bad && <Banner tone="warn">The start date is after the end date.</Banner>}
      <Body q={q} empty={<EmptyState icon="file" title={filtered ? "No invoices match these filters" : "No invoices yet"}>{filtered ? "Try a wider date range or another status." : "Invoices for this customer appear here."}</EmptyState>}>
        {() => <>
        <div className="x-table-wrap"><table className="x-table cards x-table--rich"><thead><tr><th>Invoice</th><th>Date</th><th className="num">Products</th>{staff && <th className="num">Invoice amount</th>}{staff && <th className="num">Received</th>}{staff && <th className="num">Balance</th>}<th>Status</th><th>Open</th></tr></thead>
          <tbody>{q.data!.items.map(i => <tr key={i.id}>
            <td className="lead" data-label="Invoice"><Link to={`/invoices/${i.id}`}>{i.invoiceNumber ?? "Draft (not numbered)"}</Link></td><td data-label="Date" className="nowrap">{formatDate(i.invoiceDate)}</td><td data-label="Products" className="num">{i.productCount}</td>
            {staff && <td data-label="Invoice amount" className="num">{money(i.grandTotal)}</td>}{staff && <td data-label="Received" className="num">{i.amountReceived == null ? <span className="muted">—</span> : <span className="x-money--credit">{money(i.amountReceived)}</span>}</td>}
            {staff && <td data-label="Balance" className="num"><Owed value={i.balance} /></td>}<td data-label="Status">{tag(INVOICE_STATUS, i.status)}</td>
            <td data-label="Open"><Link className="x-btn secondary sm" to={`/invoices/${i.id}`}>View / PDF</Link></td></tr>)}</tbody></table></div>
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </>}
      </Body>
    </div>
  );
}

function PaymentHistory({ id }: { id: string }) {
  const [status, setStatus] = useState("");
  const { q, offset, setOffset } = useList(id, "payments", CustomerPaymentPage, { status });
  return (
    <div data-testid="customer-payments">
      <div className="x-toolbar"><Banner tone="info">A read-only history. Payments is paused, so nothing can be recorded or changed from here.</Banner>
        <div style={{ minWidth: 190 }}><SelectField label="" aria-label="Filter by verification status" value={status} onChange={e => setStatus(e.target.value)} placeholder="All verification states" options={Object.entries(VERIFY).map(([value, [, label]]) => ({ value, label }))} /></div></div>
      <Body q={q} empty={<EmptyState icon="wallet" title="No payments recorded">{status ? "No payment has this verification status." : "Payments received from this customer appear here."}</EmptyState>}>
        {() => <>
        <div className="x-table-wrap"><table className="x-table cards x-table--rich"><thead><tr><th>Payment date</th><th>Invoice</th><th>Method</th><th>Reference</th><th className="num">Amount</th><th>Verification</th><th>Recorded by</th></tr></thead>
          <tbody>{q.data!.items.map(p => <tr key={p.id}>
            <td data-label="Payment date" className="nowrap">{formatDateTime(p.paidOn)}</td><td data-label="Invoice">{p.invoiceId ? <Link to={`/invoices/${p.invoiceId}`}>{p.invoiceNumber ?? "Invoice"}</Link> : <span className="muted">Not linked</span>}</td>
            <td data-label="Method">{METHOD[p.paymentMethod] ?? human(p.paymentMethod)}</td><td data-label="Reference">{p.reference ?? <span className="muted">—</span>}</td>
            <td data-label="Amount" className="num">{money(p.amount)}</td><td data-label="Verification">{tag(VERIFY, p.status)}</td><td data-label="Recorded by">{p.recordedBy ?? <span className="muted">—</span>}</td></tr>)}</tbody></table></div>
        {q.data && <><p className="muted small x-card-pad" style={{ paddingBottom: 0 }}>Verified {money(q.data.totals.confirmed)} · awaiting verification {money(q.data.totals.pending)}{q.data.totals.rejectedOrReversedCount > 0 ? ` · ${q.data.totals.rejectedOrReversedCount} rejected or reversed (never counted)` : ""}</p><Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} /></>}
      </>}
      </Body>
    </div>
  );
}

function OrderHistory({ id }: { id: string }) {
  const { q, offset, setOffset } = useList(id, "orders", CustomerOrderPage, {});
  return (
    <div data-testid="customer-orders">
      <Body q={q} empty={<EmptyState icon="cart" title="No orders yet">Orders from this customer appear here.</EmptyState>}>
        {() => <>
        <div className="x-table-wrap"><table className="x-table cards x-table--rich"><thead><tr><th>Order</th><th>Date</th><th>Products</th>{<th className="num">Order value</th>}<th>Order status</th><th>Confirmation</th><th>Fulfilment</th></tr></thead>
          <tbody>{q.data!.items.map(o => <tr key={o.id}>
            <td className="lead" data-label="Order"><Link to={`/orders/${o.id}`}>{o.orderNumber}</Link></td><td data-label="Date" className="nowrap">{formatDate(o.orderDate)}</td>
            <td data-label="Products"><span title={o.products ?? ""}>{o.productCount} {o.productCount === 1 ? "product" : "products"}</span><div className="muted small x-clamp">{o.products}</div></td>
            <td data-label="Order value" className="num">{o.grandTotal == null ? <span className="muted">—</span> : money(o.grandTotal)}</td><td data-label="Order status"><Badge>{human(o.status)}</Badge></td>
            <td data-label="Confirmation">{tag(CONFIRM, o.confirmationStatus)}</td><td data-label="Fulfilment">{tag(FULFIL, o.fulfilmentStatus)}</td></tr>)}</tbody></table></div>
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </>}
      </Body>
    </div>
  );
}

function Activity({ id }: { id: string }) {
  const { q, offset, setOffset } = useList(id, "activity", CustomerActivityPage, {});
  return (
    <div data-testid="customer-activity">
      <Body q={q} empty={<EmptyState icon="clock" title="No recorded activity">Only events the system recorded are shown. Nothing is filled in.</EmptyState>}>
        {() => <>
        <ul className="x-activity">{q.data!.items.map(a => <li key={a.id}><div><b>{a.area}</b> · {plainAction(a.action)}{a.changedFields.length > 0 && <span className="muted small"> — changed {a.changedFields.map(f => human(f)).join(", ").toLowerCase()}</span>}</div>
          <div className="muted small">{formatDateTime(a.at)}{a.actor ? ` · ${a.actor}` : ""}</div></li>)}</ul>
        {q.data && <Pager offset={offset} limit={LIMIT} total={q.data.total} onPage={setOffset} />}
      </>}
      </Body>
    </div>
  );
}
