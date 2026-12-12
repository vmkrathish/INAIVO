import { useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { Dashboard } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime, money } from "../../lib/format.ts";
import { Bars, Banner, Card, CardHead, Donut, EmptyState, ErrorState, LinkButton, PageHeader, PageLoader, Skeleton, StatCard } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";
import { NotificationsCard } from "./NotificationsCard.tsx";
import { ResetCount } from "../auth/PasswordResetRequestsPage.tsx";

const greeting = () => { const h = new Date().getHours(); return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"; };

import { OfficeDashboard, SalesmanDashboard } from "./RoleDashboards.tsx";
import { CustomerDashboard } from "./CustomerDashboard.tsx";

/** Each role lands on its own dashboard. Administrator and Customer keep the original one. */
export function DashboardPage() {
  const role = useAuth(s => s.user?.role);
  return role === "CUSTOMER" ? <CustomerDashboard /> : role === "OFFICE_STAFF" ? <OfficeDashboard /> : role === "SALESMAN" ? <SalesmanDashboard /> : <AdminDashboard />;
}

function AdminDashboard() {
  const user = useAuth(s => s.user)!, can = useCan();
  const q = useQuery({ queryKey: ["dashboard"], queryFn: () => api("/dashboard", {}, Dashboard), enabled: can("dashboard:read"), refetchInterval: 60_000 });
  const first = user.fullName.split(" ")[0];
  const resets = useQuery({ queryKey: ["password-reset-count"], queryFn: () => api("/password-reset-requests/count", {}, ResetCount), enabled: can("user:reset-password"), refetchInterval: 30_000, retry: false });
  const actions = <>{can("product:write") && <LinkButton to="/products/new" icon="plus">Add product</LinkButton>}{can("user:create:staff") && <LinkButton to="/users/new" variant="secondary" icon="users">Create user</LinkButton>}</>;
  if (!can("dashboard:read")) return <><PageHeader title={`${greeting()}, ${first}`} subtitle="Browse the approved catalogue from the menu." /><Card><EmptyState icon="package" title="Welcome to INAIVO" action={<LinkButton to="/products">View products</LinkButton>}>Your dashboard is for agency staff. You can browse the approved product catalogue.</EmptyState></Card></>;
  if (q.isError) return <><PageHeader title={`${greeting()}, ${first}`} /><Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card></>;
  const d = q.data;
  if (!d) return <PageLoader label="Loading your dashboard" />;
  return (
    <>
      <PageHeader title={`${greeting()}, ${first}`} subtitle="Here is what is happening across your agency right now." actions={actions} />
      {(resets.data?.pending ?? 0) > 0 && <Banner tone="warn"><b>{resets.data!.pending} password reset {resets.data!.pending === 1 ? "request is" : "requests are"} waiting.</b> <Link to="/password-reset-requests">Review them now</Link></Banner>}
      {d && d.approvals.total > 0 && can("product:approve") && <Banner tone="warn"><b>{d.approvals.total} {d.approvals.total === 1 ? "item is" : "items are"} waiting for approval.</b> <Link to="/approvals">Review them now</Link></Banner>}
      <div style={{ marginBottom: 18 }}><NotificationsCard /></div>
      <div className="x-grid stats" style={{ marginBottom: 18 }}>
        {!d ? Array.from({ length: 8 }, (_, i) => <div key={i} className="x-card x-card-pad"><Skeleton h={14} w="50%" /><div style={{ height: 10 }} /><Skeleton h={28} w="35%" /></div>) : <>
          <StatCard label="All products" value={d.products.total} icon="package" tone="teal" to="/products" hint={`${d.products.approved} approved · ${d.products.inactive} inactive · ${d.products.pending} pending · ${d.products.rejected} rejected`} />
          <StatCard label="Approved products" value={d.products.approved} icon="check" to="/products" hint="Approved and on sale; inactive ones are not counted" />
          <StatCard label="Customers" value={d.people.customers} icon="store" tone="violet" to="/customers" hint="Active shops" />
          <StatCard label="Office staff" value={d.people.officeStaff} icon="briefcase" tone="info" to="/office-staff" hint="Active accounts" />
          <StatCard label="Salesmen" value={d.people.salesmen} icon="truck" tone="rose" to="/salesmen" hint="Active accounts" />
          <StatCard label="Godown stock" value={d.stock.godownPieces.toLocaleString("en-IN")} icon="warehouse" tone="slate" hint={<span className="x-godown-split"><span>Pieces on hand</span><small data-testid="godown-cases">{(d.stock.godownCases ?? 0).toLocaleString("en-IN")} Cases <i title="Counted product by product, each in its own pack size">(mixed packs)</i></small><small data-testid="godown-loose">{(d.stock.godownLoosePieces ?? 0).toLocaleString("en-IN")} Loose Pieces</small></span>} to={can("inventory:read") ? "/inventory/stock" : undefined} />
          <StatCard label="Low-stock products" value={d.stock.lowStockCount} icon="alert" tone={d.stock.lowStockCount ? "warn" : "amber"} hint={`Under ${d.stock.lowStockThresholdCases} cases in the godown`} />
          <StatCard label="Pending approvals" value={d.approvals.total} icon="clock" tone={d.approvals.total ? "warn" : "amber"} to="/approvals" hint={`${d.approvals.products} products · ${d.approvals.prices} prices · ${d.approvals.changeRequests} changes`} />
        </>}
      </div>
      <div className="x-grid main-side">
        <div className="x-stack">
          <Card>
            <CardHead title="Stock by category" sub="Pieces held in the godown" />
            <div className="x-card-pad">{!d ? <Skeleton h={120} /> : d.stock.godownPieces === 0 ? <EmptyState icon="warehouse" title="No stock recorded yet">Godown stock appears here once stock inward is approved.</EmptyState> : <Bars rows={d.stock.byCategory.map(c => ({ label: c.name, value: c.pieces }))} />}</div>
          </Card>
          <Card>
            <CardHead title="Low-stock products" sub={d ? `Below ${d.stock.lowStockThresholdCases} cases in the godown (default rule)` : undefined} />
            {!d ? <div className="x-card-pad"><Skeleton h={90} /></div> : d.stock.lowStock.length === 0 ? <div className="x-card-pad"><EmptyState icon="check" title="Nothing is running low">Every approved product has at least {d.stock.lowStockThresholdCases} cases.</EmptyState></div> : (
              <div className="x-table-wrap"><table className="x-table cards"><thead><tr><th>Product</th><th className="num">In godown</th><th className="num">Cases</th></tr></thead><tbody>
                {d.stock.lowStock.map(p => <tr key={p.productId}><td className="lead"><Link className="name" to={`/products/${p.productId}`}>{p.name}</Link><div className="muted small">{p.productCode}</div></td><td className="num" data-label="In godown">{p.pieces.toLocaleString("en-IN")} pcs</td><td className="num" data-label="Cases">{p.cases ?? "—"}</td></tr>)}
              </tbody></table></div>)}
          </Card>
        </div>
        <div className="x-stack">
          <Card><CardHead title="Quick actions" /><div className="x-card-pad x-quick">
            {can("product:write") && <Link to="/products/new"><Icon name="plus" />Add product</Link>}
            {can("user:create:staff") && <Link to="/users/new"><Icon name="users" />Create user</Link>}
            {can("user:create:customer") && <Link to="/users/new?role=CUSTOMER"><Icon name="store" />Add customer</Link>}
            {can("inventory:write") && <Link to="/inventory/inwards/new"><Icon name="inbox" />Record stock inward</Link>}
            <Link to="/products"><Icon name="package" />View products</Link>
            <Link to="/agency"><Icon name="building" />Manage agency profile</Link>
          </div></Card>
          <Card><CardHead title="Product catalogue" sub="By approval status" /><div className="x-card-pad">{!d ? <Skeleton h={128} /> : <Donut parts={[{ label: "Approved", value: d.products.approved, color: "#0b6812" }, { label: "Pending", value: d.products.pending, color: "#d49a1a" }, { label: "Inactive", value: d.products.inactive, color: "#9aa59d" }, { label: "Rejected", value: d.products.rejected, color: "#b4412b" }]} />}</div></Card>
        </div>
      </div>
      <div className="x-grid cols-2" style={{ marginTop: 18 }}>
        <Card><CardHead title="Sales and collections" sub="From recorded orders and confirmed payments" /><div className="x-card-pad">
          {!d ? <Skeleton h={80} /> : !d.sales.hasData ? <EmptyState icon="trend" title="No sales recorded yet">Orders, invoices and payments will be summarised here as soon as they exist. Nothing is estimated.</EmptyState> : (
            <div className="x-grid cols-2"><div><div className="muted small">Orders</div><div className="x-stat-value">{d.sales.orders}</div></div><div><div className="muted small">Payments received</div><div className="x-stat-value">{d.sales.payments}</div></div><div><div className="muted small">Invoiced (issued invoices)</div><div className="x-stat-value">{money(d.sales.invoicedTotal)}</div>{!!d.sales.draftCount && <div className="muted small" data-testid="draft-note">Not counted: {d.sales.draftCount} draft {d.sales.draftCount === 1 ? "invoice" : "invoices"}, {money(d.sales.draftTotal ?? "0")}</div>}</div><div><div className="muted small">Collected</div><div className="x-stat-value">{money(d.sales.collectedTotal)}</div></div></div>)}
        </div></Card>
        <Card><CardHead title="Best-selling products" sub="By pieces ordered" /><div className="x-card-pad">
          {!d ? <Skeleton h={80} /> : d.bestSellers.length === 0 ? <EmptyState icon="award" title="No sales data yet">The best sellers appear once customers' orders exist.</EmptyState> : <Bars rows={d.bestSellers.map(b => ({ label: b.name, value: b.pieces }))} unit=" pcs" />}
        </div></Card>
      </div>
      {can("audit:read") && <div style={{ marginTop: 18 }}><Card><CardHead title="Recent activity" sub="The latest actions by your team" /><div className="x-card-pad">
        {!d ? <Skeleton h={120} /> : !d.recentActivity || d.recentActivity.length === 0 ? <EmptyState icon="clock" title="No activity yet" /> : <div className="x-feed">{d.recentActivity.map((a, i) => <div key={i} className="x-feed-item"><span className="x-feed-dot" /><div style={{ flex: 1 }}><b>{a.actor}</b> {a.text}</div><span className="muted small nowrap">{formatDateTime(a.at)}</span></div>)}</div>}
      </div></Card></div>}
    </>
  );
}
