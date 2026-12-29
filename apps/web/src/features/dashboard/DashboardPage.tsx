import { mixedText, describe } from "../../lib/qty.ts";
import { useState } from "react";
import { keepPreviousData, useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { CustomerPage, Dashboard, RequestCounts, RouteRow } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { z } from "zod";
import { useAuth } from "../../lib/auth-store.ts";
import { useCan } from "../../lib/permissions.ts";
import { money } from "../../lib/format.ts";
import { Banner, Card, EmptyState, ErrorState, LinkButton, PageHeader, PageLoader } from "../../components/ui.tsx";
import { ResetCount } from "../auth/PasswordResetRequestsPage.tsx";
import { OfficeDashboard, SalesmanDashboard } from "./RoleDashboards.tsx";
import { CustomerDashboard } from "./CustomerDashboard.tsx";
import { DashEmpty, DashHero, DashSection, KpiCard, MetricGroup, RankBars, SplitBar, Timeline, WarnList, greeting, type DashAction } from "./dash-kit.tsx";

/** Each role lands on its own dashboard: administrator, office staff, salesman and customer are four different screens. */
export function DashboardPage() {
  const role = useAuth(s => s.user?.role);
  return role === "CUSTOMER" ? <CustomerDashboard /> : role === "OFFICE_STAFF" ? <OfficeDashboard /> : role === "SALESMAN" ? <SalesmanDashboard /> : <AdminDashboard />;
}

const num = (v: string | null | undefined) => { const n = Number(v); return Number.isFinite(n) ? n : 0; };
const pcs = (n: number | undefined) => (n ?? 0).toLocaleString("en-IN");
const share = (part: number, whole: number) => { if (whole <= 0) return ""; const p = part / whole * 100; return p > 0 && p < 0.1 ? "<0.1% of godown" : `${p.toFixed(1)}% of godown`; };

/**
 * Administrator: the agency's position at a glance. Money first (issued invoices, collected, owed), then stock, people and the work waiting.
 * Every figure is read from GET /dashboard, GET /requests/counts or the customer list summary; nothing is calculated here beyond scaling a bar or a percentage of a total.
 */
function AdminDashboard() {
  const user = useAuth(s => s.user)!, can = useCan();
  const [route, setRoute] = useState("");
  const [period, setPeriod] = useState<"today" | "overall">("today");
  const q = useQuery({ queryKey: ["dashboard", route], queryFn: () => api(route ? `/dashboard?routeId=${route}` : "/dashboard", {}, Dashboard), enabled: can("dashboard:read"), refetchInterval: 60_000, placeholderData: keepPreviousData });   // the page (and the route selector) stays put while another route loads
  const routes = useQuery({ queryKey: ["routes", "active"], queryFn: () => api("/routes", {}, z.array(RouteRow)), enabled: can("dashboard:read"), retry: false, staleTime: 60_000 });
  const first = user.fullName.split(" ")[0];
  const resets = useQuery({ queryKey: ["password-reset-count"], queryFn: () => api("/password-reset-requests/count", {}, ResetCount), enabled: can("user:reset-password"), refetchInterval: 30_000, retry: false });
  const counts = useQuery({ queryKey: ["request-counts"], queryFn: () => api("/requests/counts", {}, RequestCounts), enabled: can("request:review"), refetchInterval: 30_000, retry: false });
  const owed = useQuery({ queryKey: ["customers", "dashboard-summary"], queryFn: () => api("/customers?limit=1", {}, CustomerPage), enabled: can("user:read:customer"), refetchInterval: 60_000, retry: false });
  const actions: DashAction[] = [
    ...(can("order:create") ? [{ to: "/create-bill", icon: "plus", label: "Create Bill", primary: true }] : can("order:read") ? [{ to: "/orders", icon: "cart", label: "View orders", primary: true }] : []),
    ...(can("user:create:staff") ? [{ to: "/users/new", icon: "users", label: "Create user" }] : []),
  ];
  if (!can("dashboard:read")) return <><PageHeader title={`${greeting()}, ${first}`} subtitle="Browse the approved catalogue from the menu." /><Card><EmptyState icon="package" title="Welcome to INAIVO" action={<LinkButton to="/products">View products</LinkButton>}>Your dashboard is for agency staff. You can browse the approved product catalogue.</EmptyState></Card></>;
  if (q.isError) return <><PageHeader title={`${greeting()}, ${first}`} /><Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card></>;
  const d = q.data;
  if (!d) return <PageLoader label="Loading your dashboard" />;
  const c = counts.data, outstanding = route ? undefined : owed.data?.summary.totalOutstanding, sales = d.sales, ap = d.approvals;
  const custWaiting = c?.customerRequestsPending ?? 0;
  const waiting = ap.total + custWaiting;
  return (
    <>
      <DashHero kicker="Administrator" title={`${greeting()}, ${first}`} actions={actions}>
        {`${d.people.customers.toLocaleString("en-IN")} active customers · ${mixedText(d.stock.godownCases, d.stock.godownLoosePieces, d.stock.godownPieces)} in the godown · ${waiting === 0 ? "nothing is waiting for you" : `${waiting} ${waiting === 1 ? "item is" : "items are"} waiting`}.`}
      </DashHero>
      {(resets.data?.pending ?? 0) > 0 && <Banner tone="warn"><b>{resets.data!.pending} password reset {resets.data!.pending === 1 ? "request is" : "requests are"} waiting.</b> <Link to="/password-reset-requests">Review them now</Link></Banner>}
      {ap.total > 0 && can("product:approve") && <Banner tone="warn"><b>{ap.total} {ap.total === 1 ? "item is" : "items are"} waiting for approval.</b> <Link to="/approvals">Review them now</Link></Banner>}

      {(routes.data ?? []).length > 0 && <div className="d-gap" data-testid="dashboard-route-filter"><label className="small muted">Route{" "}
        <select aria-label="Dashboard route" value={route} onChange={e => setRoute(e.target.value)}>
          <option value="">All routes</option>{(routes.data ?? []).filter(r => r.active !== false).map(r => <option key={r.id} value={r.id}>{r.name}</option>)}
        </select></label>{route && <span className="small muted"> Customers, orders, invoices and payments are for shops on {d.route?.name ?? "this route"}. Stock and approvals are company-wide.</span>}</div>}
      <div className="d-gap"><DashSection title="Sales and collections" sub={route ? `Today and all time, for shops on ${d.route?.name ?? "this route"}` : "From recorded orders, issued invoices and confirmed payments"} testId="sales-section">
        {!sales.hasData ? <DashEmpty icon="trend" title="No sales recorded yet">Orders, invoices and payments will be summarised here as soon as they exist. Nothing is estimated.</DashEmpty> : (
          <div>
            <div className="d-period" role="group" aria-label="Period">
              {(["today", "overall"] as const).map(p => <button key={p} type="button" aria-pressed={period === p} onClick={() => setPeriod(p)}>{p === "today" ? "Today" : "Overall"}</button>)}
            </div>
            {period === "today" ? (sales.today ? (
              <div className="d-period-grid" data-testid="sales-today">
                <KpiCard label="Sales today" value={money(sales.today.invoicedTotal)} icon="trend" tone="green" hint={`${sales.today.invoices} ${sales.today.invoices === 1 ? "bill" : "bills"} issued today`} />
                <KpiCard label="Collected today" value={money(sales.today.collectedTotal)} icon="check" tone="green" hint="Confirmed payments today" />
                <KpiCard label="Payments received today" value={sales.today.payments.toLocaleString("en-IN")} icon="wallet" tone="green" to={can("payment:read") ? "/payments" : undefined} hint="Number of payments" />
                <KpiCard label="Orders today" value={sales.today.orders.toLocaleString("en-IN")} icon="cart" tone="teal" to={can("order:read") ? "/orders" : undefined} hint="Placed today" />
              </div>) : <p className="muted" data-testid="sales-today-wait">Today's figures will appear after the server is updated.</p>) : (
              <div data-testid="sales-overall">
                <div className="d-period-grid">
                  {outstanding != null && <KpiCard label="Outstanding balances" value={money(outstanding)} icon="rupee" tone={num(outstanding) > 0 ? "red" : "slate"} to={can("user:read:customer") ? "/customers" : undefined} hint="Owed by customers from the start until now; not invoiced minus collected" />}
                  <KpiCard label="Pending orders" value={sales.openOrders ? sales.openOrders.total.toLocaleString("en-IN") : "—"} icon="cart" tone="teal" to={can("order:read") ? "/orders" : undefined}
                    hint={sales.openOrders ? `${sales.openOrders.waitingApproval} not approved · ${sales.openOrders.notDelivered} not delivered` : "Appears after the server is updated"} />
                  <KpiCard label="Invoiced (issued invoices)" value={money(sales.invoicedTotal)} icon="trend" tone="green" hint="All issued invoices" />
                  <KpiCard label="Collected" value={money(sales.collectedTotal)} icon="check" tone="green" hint={`${sales.payments.toLocaleString("en-IN")} confirmed payments`} />
                </div>
                {(sales.draftCount ?? 0) > 0 && <p className="d-fin-note muted small" data-testid="draft-note">Not counted: {sales.draftCount} draft {sales.draftCount === 1 ? "invoice" : "invoices"} worth {money(sales.draftTotal)}.</p>}
              </div>)}
          </div>
        )}
      </DashSection></div>

      <div className="d-groups d-gap" data-testid="kpi-groups">
        <MetricGroup title="Products and inventory" icon="package" tone="blue" cols={4}
          footer={<SplitBar label="Products by approval status" parts={[{ label: "Approved", value: d.products.approved, tone: "green" }, { label: "Pending", value: d.products.pending, tone: "amber" }, { label: "Inactive", value: d.products.inactive, tone: "slate" }, { label: "Rejected", value: d.products.rejected, tone: "red" }]} />}>
          <KpiCard label="All products" value={d.products.total} icon="package" tone="blue" to="/products" hint={`${d.products.approved} approved · ${d.products.inactive} inactive · ${d.products.pending} pending · ${d.products.rejected} rejected`} />
          <KpiCard label="Approved products" value={d.products.approved} icon="check" tone="teal" to="/products" hint="Approved and on sale; inactive ones are not counted" />
          <KpiCard label="Godown stock" value={<span data-testid="godown-cases">{pcs(d.stock.godownCases)} Cases</span>} icon="warehouse" tone="blue" to={can("inventory:read") ? "/inventory/stock" : undefined}
            hint={<span className="x-godown-split"><small data-testid="godown-loose">+ {pcs(d.stock.godownLoosePieces)} Loose Pieces</small><span>{pcs(d.stock.godownPieces)} pieces in all</span></span>} />
          <KpiCard label="Low-stock products" value={d.stock.lowStockCount} icon="alert" tone={d.stock.lowStockCount > 0 ? "amber" : "slate"} hot={d.stock.lowStockCount > 0} hint={`Under ${d.stock.lowStockThresholdCases} cases in the godown`} />
        </MetricGroup>
        <MetricGroup title="Customers and team" icon="users" tone="purple" cols={3}
          footer={<SplitBar label="Team accounts" parts={[{ label: "Office staff", value: d.people.officeStaff, tone: "purple" }, { label: "Salesmen", value: d.people.salesmen, tone: "teal" }]} />}>
          <KpiCard label="Customers" value={d.people.customers} icon="store" tone="purple" to="/customers" hint="Active shops" />
          <KpiCard label="Office staff" value={d.people.officeStaff} icon="briefcase" tone="purple" to="/office-staff" hint="Active accounts" />
          <KpiCard label="Salesmen" value={d.people.salesmen} icon="truck" tone="purple" to="/salesmen" hint="Active accounts" />
        </MetricGroup>
        <MetricGroup title="Waiting for a decision" icon="clock" tone="amber" cols={4}
          footer={waiting > 0 ? <SplitBar label="Waiting items by kind" parts={[{ label: "Approvals", value: ap.total, tone: "amber" }, ...(c ? [{ label: "Customer requests", value: custWaiting, tone: "purple" as const }] : [])]} /> : undefined}>
          <KpiCard label="Product approvals" value={ap.products} icon="package" tone="amber" hot={ap.products > 0} to="/approvals" hint="New products to approve" />
          <KpiCard label="Price approvals" value={ap.prices} icon="rupee" tone="amber" hot={ap.prices > 0} to="/approvals" hint="Proposed prices to approve" />
          <KpiCard label="Pending changes" value={ap.changeRequests} icon="sliders" tone="amber" hot={ap.changeRequests > 0} to="/approvals" hint="Product change requests" />
          <KpiCard label="Stock inwards" value={ap.stockInwards} icon="inbox" tone="amber" hot={ap.stockInwards > 0} to="/approvals" hint="Waiting for approval" />
          {c && <>
            <KpiCard label="Customer requests" value={c.customerRequestsPending ?? 0} icon="users" tone="amber" hot={(c.customerRequestsPending ?? 0) > 0} to="/customer-requests" hint="New shops and locations" />
          </>}
        </MetricGroup>
      </div>

      <div className="x-grid main-side">
        <div className="x-stack">
          <DashSection title="Stock by category" sub="Pieces held in the godown, largest categories first">
            {d.stock.godownPieces === 0 ? <DashEmpty icon="warehouse" title="No stock recorded yet">Godown stock appears here once stock inward is approved.</DashEmpty>
              : <RankBars tone="blue" unit=" pcs" rows={d.stock.byCategory.map(x => ({ label: x.name, value: x.pieces, display: mixedText(x.cases, x.loosePieces, x.pieces), sub: share(x.pieces, d.stock.godownPieces) }))} />}
          </DashSection>
          <DashSection title="Low-stock products" sub={`Below ${d.stock.lowStockThresholdCases} cases in the godown (default rule)`}>
            {d.stock.lowStock.length === 0 ? <DashEmpty icon="check" title="Nothing is running low">Every approved product has at least {d.stock.lowStockThresholdCases} cases.</DashEmpty> : (
              <WarnList rows={d.stock.lowStock.map(p => ({ key: p.productId, label: p.name, sub: p.productCode, to: `/products/${p.productId}`, value: describe(p.pieces, p.casePieces), severity: (p.cases ?? 1) < 1 ? "red" as const : "amber" as const, badge: (p.cases ?? 1) < 1 ? "Under one case" : "Low" }))} />)}
          </DashSection>
        </div>
        <div className="x-stack">
          <DashSection title="Top products" sub="Best sellers by pieces ordered">
            <RankBars ranked tone="green" unit=" pcs" rows={d.bestSellers.map(b => ({ label: b.name, sub: b.productCode, value: b.pieces, display: describe(b.pieces, b.casePieces), to: `/products/${b.productId}` }))}
              empty={<DashEmpty icon="award" title="No sales data yet">The best sellers appear once customers' orders exist.</DashEmpty>} />
          </DashSection>
          {can("audit:read") && <DashSection title="Recent activity" sub="The latest actions by your team">
            {!d.recentActivity || d.recentActivity.length === 0 ? <DashEmpty icon="clock" title="No activity yet" /> : <Timeline items={d.recentActivity} />}
          </DashSection>}
        </div>
      </div>
    </>
  );
}
