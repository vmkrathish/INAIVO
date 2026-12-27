import { useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { api } from "../../lib/api.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Badge, Banner, Button, Card, EmptyState, ErrorState, Field, PageHeader, Pager, SelectField, SkeletonRows, Tabs } from "../../components/ui.tsx";
import { rs } from "../invoices/shared.tsx";
import { PAY, PayState } from "./shared.tsx";
import { CollectorDay, DaySheetDialog, isoDay } from "./money.tsx";
import { METHOD_LABEL, PaymentCounts, PaymentList, ReversalList } from "./types.ts";

const LIMIT = 25;
type When = "today" | "yesterday" | "pick" | "all";
type Tab = "awaiting" | "all" | "reversals";

/** One page, three audiences: staff verify what salesmen collected and review reversals; a salesman sees his own collections; a customer sees their confirmed payments. */
export function PaymentsPage() {
  const can = useCan(), nav = useNavigate();
  const staff = can("payment:verify"), salesman = can("payment:collect"), customer = !staff && !salesman;
  const [tab, setTab] = useState<Tab>("awaiting"), [status, setStatus] = useState(""), [search, setSearch] = useState(""), [offset, setOffset] = useState(0);
  const [when, setWhen] = useState<When>("today"), [picked, setPicked] = useState(isoDay), [sheet, setSheet] = useState(false);
  const byDay = salesman && !staff && when !== "all";
  const counts = useQuery({ queryKey: [PAY, "counts"], queryFn: () => api("/payments/counts", {}, PaymentCounts), enabled: staff || salesman, refetchInterval: 30_000, retry: false });
  const reversals = staff && tab === "reversals";
  const qs = new URLSearchParams({ limit: String(LIMIT), offset: String(offset), ...(staff && tab === "awaiting" ? { stage: "awaiting" } : {}), ...(status && !(staff && tab === "awaiting") ? { status } : {}), ...(search.trim() ? { search: search.trim() } : {}) });
  const list = useQuery({ queryKey: [PAY, "list", qs.toString()], enabled: !reversals, queryFn: () => api(`/payments?${qs}`, {}, PaymentList), refetchInterval: 30_000 });
  const rev = useQuery({ queryKey: [PAY, "reversals", offset], enabled: reversals, queryFn: () => api(`/payments/reversals?limit=${LIMIT}&offset=${offset}`, {}, ReversalList), refetchInterval: 30_000 });
  const awaiting = counts.data?.awaitingVerification ?? 0, open = counts.data?.openReversalRequests ?? 0;
  const title = customer ? "My payments" : salesman ? "My collections" : "Payments";
  const sub = customer ? "Payments the agency has confirmed against your invoices." : salesman ? "Cash and UPI you collected. A collection counts only after the office verifies it." : "Verify what salesmen collected, review payments and reversals.";
  const data = reversals ? rev : list;
  const total = reversals ? rev.data?.total ?? 0 : list.data?.total ?? 0;
  return (
    <>
      <PageHeader title={title} subtitle={sub} actions={staff ? <Button variant="secondary" onClick={() => setSheet(true)}>Day sheet</Button> : undefined} />
      {sheet && <DaySheetDialog onClose={() => setSheet(false)} />}
      {salesman && !staff && <Tabs value={when} onChange={setWhen} tabs={[{ value: "today", label: "Today" }, { value: "yesterday", label: "Yesterday" }, { value: "pick", label: "Pick date" }, { value: "all", label: "All" }]} />}
      {byDay && when === "pick" && <Field label="Date" type="date" value={picked} max={isoDay()} onChange={e => e.target.value && setPicked(e.target.value)} />}
      {byDay && <><Banner tone="info">A collection does not reduce the customer's balance until the office verifies it.</Banner><CollectorDay day={when === "pick" ? picked : isoDay(when === "yesterday" ? 1 : 0)} isToday={when === "today"} /></>}
      {staff && <Tabs value={tab} onChange={t => { setTab(t); setOffset(0); }} tabs={[{ value: "awaiting", label: `Awaiting verification${awaiting ? ` (${awaiting})` : ""}` }, { value: "all", label: "All payments" }, { value: "reversals", label: `Reversals${open ? ` (${open})` : ""}` }]} />}
      {salesman && (counts.data?.flagged ?? 0) > 0 && <Banner tone="warn"><b>{counts.data!.flagged}</b> of your collections were sent back by the office. Fix the reference and submit again.</Banner>}
      {salesman && (counts.data?.notSubmitted ?? 0) > 0 && <Banner tone="info"><b>{counts.data!.notSubmitted}</b> collection{counts.data!.notSubmitted === 1 ? "" : "s"} not submitted yet. Open one and choose Submit for verification.</Banner>}
      {!byDay && <Card>
        {!reversals && <div className="x-card-pad" style={{ display: "grid", gap: 12, gridTemplateColumns: "repeat(auto-fit, minmax(170px, 1fr))" }}>
          <Field label="Search" placeholder="Reference, shop or invoice" value={search} onChange={e => { setSearch(e.target.value); setOffset(0); }} />
          {!(staff && tab === "awaiting") && !customer && <SelectField label="Status" value={status} onChange={e => { setStatus(e.target.value); setOffset(0); }} placeholder="All statuses"
            options={[{ value: "PENDING", label: "Pending" }, { value: "CONFIRMED", label: "Confirmed" }, { value: "REJECTED", label: "Rejected" }, { value: "REVERSED", label: "Reversed" }, { value: "CANCELLED", label: "Cancelled" }]} />}
        </div>}
        {data.isLoading ? <SkeletonRows onRetry={() => data.refetch()} /> : data.isError ? <ErrorState error={data.error} onRetry={() => data.refetch()} /> : total === 0 ? (
          <EmptyState icon="wallet" title={reversals ? "No reversal requests" : staff && tab === "awaiting" ? "Nothing waiting for verification" : "No payments yet"}>
            {reversals ? "Requests to reverse a confirmed payment appear here." : staff && tab === "awaiting" ? "Collections submitted by salesmen appear here." : "Payments appear here once they are recorded."}</EmptyState>
        ) : reversals ? (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Reversals"><thead><tr><th>Payment</th><th>Shop</th><th className="num">Amount</th><th>Reason</th><th>Requested</th><th>State</th><th /></tr></thead><tbody>
            {rev.data!.items.map(r => (
              <tr key={r.id} onClick={() => nav(`/payments/${r.paymentId}`)} style={{ cursor: "pointer" }}>
                <td className="lead"><span className="name">{r.paymentReference}</span><div className="muted small">{r.invoiceNumber ?? "—"} · {METHOD_LABEL[r.method] ?? r.method}</div></td><td data-label="Shop">{r.shopName}</td>
                <td className="num" data-label="Amount">{rs(r.amount)}</td><td data-label="Reason">{r.reason}</td><td data-label="Requested">{formatDateTime(r.requestedAt)}<div className="muted small">{r.requestedByName}</div></td>
                <td data-label="State"><Badge tone={r.status === "REQUESTED" ? "warn" : r.status === "EXECUTED" ? "danger" : ""}>{r.status === "REQUESTED" ? "Requested" : r.status === "EXECUTED" ? "Reversed" : "Declined"}</Badge></td>
                <td className="num"><Link className="x-btn secondary sm" to={`/payments/${r.paymentId}`} onClick={e => e.stopPropagation()}>Open</Link></td>
              </tr>))}
          </tbody></table></div>
        ) : (
          <div className="x-table-wrap"><table className="x-table cards" aria-label="Payments"><thead><tr><th>Payment</th>{!customer && <th>Shop</th>}<th>Method</th>{staff && <th>Collected by</th>}<th className="num">Amount</th><th>Date</th><th>State</th><th /></tr></thead><tbody>
            {list.data!.items.map(p => (
              <tr key={p.id} onClick={() => nav(`/payments/${p.id}`)} style={{ cursor: "pointer" }}>
                <td className="lead"><span className="name">{p.paymentReference}</span><div className="muted small">{p.invoiceNumber ?? "—"}{p.reference ? ` · ${p.reference}` : ""}</div></td>
                {!customer && <td data-label="Shop">{p.shopName}</td>}<td data-label="Method">{METHOD_LABEL[p.method] ?? p.method}</td>
                {staff && <td data-label="Collected by">{p.collectorName ?? "—"}</td>}<td className="num" data-label="Amount">{rs(p.amount)}</td><td data-label="Date">{formatDateTime(p.receivedAt)}</td>
                <td data-label="State"><PayState stage={p.stage} status={p.status} /></td>
                <td className="num"><Link className="x-btn secondary sm" to={`/payments/${p.id}`} onClick={e => e.stopPropagation()}>Open</Link></td>
              </tr>))}
          </tbody></table></div>
        )}
        {total > LIMIT && <Pager offset={offset} limit={LIMIT} total={total} onPage={setOffset} />}
      </Card>}
    </>
  );
}
