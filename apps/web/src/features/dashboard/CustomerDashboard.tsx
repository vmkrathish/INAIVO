import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { CustomerDashboard as CustomerDashboardData } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { money } from "../../lib/format.ts";
import { Card, CardHead, Donut, EmptyState, ErrorState, LinkButton, PageHeader, PageLoader, Segmented, StatCard } from "../../components/ui.tsx";

type Period = "7d" | "4w" | "2m";
const PERIODS: { value: Period; label: string }[] = [{ value: "7d", label: "Last 7 days" }, { value: "4w", label: "Last 4 weeks" }, { value: "2m", label: "Last 2 months" }];
// Customer palette: deep blue / teal, all with at least 4.5:1 contrast on the light surface
const SLICES = ["#1d4ed8", "#0e7490", "#7c3aed", "#b45309", "#be185d", "#4d7c0f", "#475569"];

function greeting() { const h = new Date().getHours(); return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"; }

/** Purchases over time: an accessible SVG area/line chart (invoiced sales as the line, placed orders as bars). */
export function TrendChart({ points }: { points: { label: string; invoiced: number; ordered: number }[] }) {
  const W = 520, H = 190, L = 44, B = 28, T = 10, R = 8;
  const max = Math.max(1, ...points.flatMap(p => [p.invoiced, p.ordered]));
  const step = points.length > 1 ? (W - L - R) / (points.length - 1) : 0;
  const x = (i: number) => L + (points.length > 1 ? i * step : (W - L - R) / 2);
  const y = (v: number) => T + (H - T - B) * (1 - v / max);
  const line = points.map((p, i) => `${i ? "L" : "M"}${x(i).toFixed(1)},${y(p.invoiced).toFixed(1)}`).join(" ");
  const barW = Math.max(6, Math.min(28, (W - L - R) / Math.max(points.length, 1) * 0.5));
  const ticks = [0, 0.5, 1].map(f => f * max);
  const summary = points.map(p => `${p.label}: invoiced ${money(String(p.invoiced))}, ordered ${money(String(p.ordered))}`).join("; ");
  return (
    <div className="x-cust-trend">
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={`Purchase trend. ${summary}`} preserveAspectRatio="xMidYMid meet">
        {ticks.map(t => <g key={t}><line x1={L} x2={W - R} y1={y(t)} y2={y(t)} stroke="var(--cust-grid)" /><text x={L - 6} y={y(t) + 4} textAnchor="end" fontSize="10" fill="var(--cust-muted)">{t >= 1000 ? `${Math.round(t / 1000)}k` : Math.round(t)}</text></g>)}
        {points.map((p, i) => <rect key={`b${i}`} x={x(i) - barW / 2} y={y(p.ordered)} width={barW} height={Math.max(0, H - B - y(p.ordered))} rx="3" fill="var(--cust-bar)" />)}
        <path d={line} fill="none" stroke="var(--cust-accent)" strokeWidth="2.5" strokeLinejoin="round" strokeLinecap="round" />
        {points.map((p, i) => <circle key={`c${i}`} cx={x(i)} cy={y(p.invoiced)} r="3.5" fill="var(--cust-accent)"><title>{`${p.label}: invoiced ${money(String(p.invoiced))}`}</title></circle>)}
        {points.map((p, i) => (points.length <= 8 || i % 2 === 0) && <text key={`t${i}`} x={x(i)} y={H - 8} textAnchor="middle" fontSize="10" fill="var(--cust-muted)">{p.label}</text>)}
      </svg>
      <div className="x-cust-legend"><span><i style={{ background: "var(--cust-accent)" }} />Invoiced sales</span><span><i style={{ background: "var(--cust-bar)" }} />Orders placed</span></div>
    </div>
  );
}

export function CustomerDashboard() {
  const user = useAuth(s => s.user)!, [period, setPeriod] = useState<Period>("7d");
  const q = useQuery({ queryKey: ["customer-dashboard", period], queryFn: () => api(`/customer/dashboard?period=${period}`, {}, CustomerDashboardData), refetchInterval: 60_000, placeholderData: prev => prev });
  const first = user.fullName.split(" ")[0];
  if (q.isError && !q.data) return <><PageHeader title={`${greeting()}, ${first}`} /><Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card></>;
  const d = q.data;
  if (!d) return <PageLoader label="Loading your dashboard" />;
  const b = d.balance, a = d.analytics, n = (v: string) => Number(v);
  const owes = n(b.outstanding) > 0;
  const slices = a.byCategory.map((c, i) => ({ label: c.name, value: n(c.amount), color: SLICES[i % SLICES.length] })).filter(s => s.value > 0);
  return (
    <div className="x-cust">
      <PageHeader title={`${greeting()}, ${first}`} subtitle="Your orders, invoices and what you owe SRS Agency." actions={<LinkButton to="/shop" icon="cart">Order now</LinkButton>} />
      <Card className="x-cust-balance">
        <div className="x-cust-balance-main">
          <div className="x-cust-balance-label">Outstanding Balance</div>
          <div className={`x-cust-balance-amount${owes ? "" : " clear"}`} aria-live="polite">₹{money(b.outstanding)}</div>
          <div className="x-cust-balance-sub">{owes ? `${b.openInvoiceCount} unpaid ${b.openInvoiceCount === 1 ? "invoice" : "invoices"}` : "You are all settled. Thank you!"}</div>
        </div>
        <dl className="x-cust-balance-split">
          <div><dt>Total billed</dt><dd>₹{money(b.totalBilled)}</dd></div>
          <div><dt>Paid</dt><dd>₹{money(b.paid)}</dd></div>
          <div><dt>Overdue</dt><dd>{b.overdueTracked ? "see invoices" : "No due dates set"}</dd></div>
        </dl>
        {b.openInvoices.length > 0 && (
          <ul className="x-cust-invoices" aria-label="Unpaid invoices">
            {b.openInvoices.map(i => <li key={i.id}><Link to={`/invoices/${i.id}`}><span>{i.invoiceNumber ?? "Invoice"}<small>{i.invoiceDate.slice(0, 10)}</small></span><span>₹{money(i.balance)}<small>of ₹{money(i.total)}</small></span></Link></li>)}
          </ul>
        )}
        <div style={{ padding: "0 20px 16px" }}><LinkButton to="/invoices" variant="secondary" icon="file">All invoices &amp; payments</LinkButton></div>
      </Card>
      <div className="x-cust-period"><h2>Your purchases</h2><Segmented value={period} onChange={setPeriod} options={PERIODS} /></div>
      <div className="x-grid stats">
        <StatCard label="Invoiced sales" value={`₹${money(a.totals.invoicedSales)}`} hint={`${a.totals.invoiceCount} ${a.totals.invoiceCount === 1 ? "invoice" : "invoices"}`} icon="rupee" tone="info" />
        <StatCard label="Orders placed" value={a.totals.ordersPlaced} hint={`worth ₹${money(a.totals.ordersPlacedValue)}`} icon="cart" tone="teal" />
        <StatCard label="Confirmed" value={a.totals.ordersConfirmed} hint="accepted by the agency" icon="check" tone="violet" />
        <StatCard label="Delivered" value={a.totals.ordersDelivered} hint={a.totals.ordersCancelled ? `${a.totals.ordersCancelled} cancelled (not counted)` : "completed deliveries"} icon="truck" tone="slate" />
      </div>
      <div className="x-cust-charts">
        <Card><CardHead title="Purchase trend" sub={`${a.from} to ${a.to}`} />
          <div style={{ padding: 16 }}>{a.trend.every(t => n(t.invoiced) === 0 && n(t.ordered) === 0) ? <EmptyState icon="trend" title="No purchases in this period">Orders you place will appear here.</EmptyState>
            : <TrendChart points={a.trend.map(t => ({ label: t.label, invoiced: n(t.invoiced), ordered: n(t.ordered) }))} />}</div></Card>
        <Card><CardHead title="By category" sub={a.contributionSource === "INVOICED" ? "Share of invoiced sales" : "Share of orders placed"} />
          <div style={{ padding: 16 }}>{slices.length === 0 ? <EmptyState icon="trend" title="Nothing to show yet">Your category mix appears after your first purchase.</EmptyState> : <Donut parts={slices} />}
            {a.topProducts.length > 0 && <ol className="x-cust-top" aria-label="Top products">{a.topProducts.map(p => <li key={p.name}><span>{p.name}</span><b>₹{money(p.amount)}</b></li>)}</ol>}</div></Card>
      </div>
      <p className="muted small">Placed = requested by you. Confirmed = accepted by the agency. Delivered = handed over. Invoiced = billed. Cancelled and rejected orders are never counted as sales.</p>
    </div>
  );
}
