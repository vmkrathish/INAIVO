import { mixedText, mixedSplit, describe } from "../../lib/qty.ts";
import { Link } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { CustomerPage, CustomerRequestList, InwardList, MyStock, RequestCounts, SaleList, SalesDashboard, StockList } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { useCan } from "../../lib/permissions.ts";
import { formatDateTime, money } from "../../lib/format.ts";
import { ErrorState, SkeletonRows } from "../../components/ui.tsx";
import { RequestBadge } from "../requests/shared.tsx";
import { DashEmpty, DashHero, DashSection, KpiCard, MetricGroup, RankBars, SplitBar, greeting, type DashAction } from "./dash-kit.tsx";

const live = { refetchInterval: 30_000, refetchOnWindowFocus: true, staleTime: 5_000 } as const;
const n = (v: number | null | undefined) => (v ?? 0).toLocaleString("en-IN");

/**
 * Office staff: a work queue, not a smaller administrator page. What is waiting for the office, how healthy the godown is, who owes money and the next job.
 * No approvals, audit log or user management here: the office does not hold those permissions.
 */
export function OfficeDashboard() {
  const user = useAuth(s => s.user)!, first = user.fullName.split(" ")[0], can = useCan();
  const counts = useQuery({ queryKey: ["request-counts"], queryFn: () => api("/requests/counts", {}, RequestCounts), ...live });
  const stock = useQuery({ queryKey: ["inventory", "stock", "dash"], queryFn: () => api("/inventory/stock?limit=1", {}, StockList), ...live });
  const inwards = useQuery({ queryKey: ["inventory", "inwards", "dash"], queryFn: () => api("/inventory/inwards?status=PENDING&limit=1", {}, InwardList), ...live });
  const custs = useQuery({ queryKey: ["requests", "customer", "dash"], queryFn: () => api("/customer-requests?status=PENDING&limit=5", {}, CustomerRequestList), ...live });
  const owed = useQuery({ queryKey: ["customers", "dashboard-summary"], queryFn: () => api("/customers?limit=1", {}, CustomerPage), enabled: can("user:read:customer"), refetchInterval: 60_000, retry: false });
  const c = counts.data, s = stock.data?.summary, o = owed.data?.summary;
  const todo = c?.customerRequestsPending ?? 0;
  const waitCust = c?.customerRequestsPending ?? 0, waitInw = inwards.data?.total ?? 0;
  const actions: DashAction[] = [
    { to: "/inventory/inwards", icon: "inbox", label: "Record stock inward", primary: !can("invoice:manage") },
    ...(can("order:create") ? [{ to: "/create-bill", icon: "plus", label: "Create Bill", primary: true }] : []),
  ];
  return (
    <>
      <DashHero kicker="Office desk" title={`${greeting()}, ${first}`} actions={actions}>
        {counts.isLoading ? "Checking what is waiting…" : todo === 0 ? "Nothing is waiting for you right now." : `${todo} ${todo === 1 ? "item is" : "items are"} waiting for the office.`}
      </DashHero>
      <div className="d-groups d-gap">
        <MetricGroup title="Waiting for the office" icon="clock" tone="amber" cols={2}
          footer={c && waitCust + waitInw > 0 ? <SplitBar label="Waiting work by kind" parts={[{ label: "Customer requests", value: waitCust, tone: "purple" }, { label: "Stock inwards", value: waitInw, tone: "teal" }]} /> : undefined}>
          <KpiCard label="Customer requests" value={c?.customerRequestsPending ?? "–"} icon="users" tone="amber" hot={(c?.customerRequestsPending ?? 0) > 0} to="/customer-requests" hint="New shops and locations" />
          <KpiCard label="Stock inwards pending" value={inwards.data?.total ?? "–"} icon="inbox" tone="amber" hot={(inwards.data?.total ?? 0) > 0} to="/inventory/inwards" hint="Waiting to be received" />
        </MetricGroup>
        <MetricGroup title="Inventory" icon="warehouse" tone="blue" cols={3}>
          <KpiCard label="Godown stock" value={s ? <span data-testid="godown-cases">{(s.totalCases ?? 0).toLocaleString("en-IN")} Cases</span> : "–"} icon="warehouse" tone="blue" to="/inventory/stock"
            hint={s ? <span className="x-godown-split"><small data-testid="godown-loose">+ {(s.totalLoosePieces ?? 0).toLocaleString("en-IN")} Loose Pieces</small><span>{s.totalPieces.toLocaleString("en-IN")} pieces in all</span></span> : undefined} />
          <KpiCard label="Low stock" value={s ? s.low : "–"} icon="alert" tone={(s?.low ?? 0) > 0 ? "amber" : "slate"} hot={(s?.low ?? 0) > 0} to="/inventory/stock" hint="Products running low" />
          <KpiCard label="Finished" value={s ? s.outOfStock : "–"} icon="minus" tone="red" to="/inventory/stock" hint="Products out of stock" />
        </MetricGroup>
        {o && <MetricGroup title="Customers and billing" icon="store" tone="purple" cols={3}>
          <KpiCard label="Outstanding balances" value={money(o.totalOutstanding)} icon="rupee" tone={Number(o.totalOutstanding) > 0 ? "red" : "slate"} to="/customers" hint="Owed by customers on issued invoices" />
          <KpiCard label="Customers with dues" value={o.customersWithDues} icon="users" tone="purple" to="/customers" hint="Shops that owe money" />
          <KpiCard label="Active customers" value={o.activeCustomers} icon="store" tone="purple" to="/customers" hint="Active shops" />
        </MetricGroup>}
      </div>
      {s && s.products > 0 && <div className="d-gap"><DashSection title="Stock health" sub="How many of the products you stock are low or finished">
        <RankBars tone="blue" max={s.products} rows={[
          { label: "Low stock", value: s.low, display: `${s.low.toLocaleString("en-IN")} of ${s.products.toLocaleString("en-IN")} products`, tone: "amber" },
          { label: "Finished", value: s.outOfStock, display: `${s.outOfStock.toLocaleString("en-IN")} of ${s.products.toLocaleString("en-IN")} products`, tone: "red" },
        ]} />
      </DashSection></div>}
      <div className="d-gap">
        <DashSection title="Customer requests waiting" sub="New shops and corrected locations" action={<Link to="/customer-requests">See all</Link>}>
          {custs.isLoading ? <SkeletonRows /> : custs.isError ? <ErrorState error={custs.error} onRetry={() => custs.refetch()} /> : (custs.data?.items.length ?? 0) === 0 ? <DashEmpty icon="check" title="All caught up">No customer requests are waiting.</DashEmpty> : (
            <ul className="d-list">{custs.data!.items.map(r => <li key={r.id}><Link to="/customer-requests"><b>{r.requestNumber}</b> · {r.requestType === "NEW_CUSTOMER" ? `New: ${r.shopName ?? ""}` : `Location: ${r.customerShopName ?? ""}`}<small>{r.requestedByName} · {formatDateTime(r.requestedAt)}</small></Link></li>)}</ul>)}
        </DashSection>
      </div>
    </>
  );
}

/**
 * Salesman: my day, in the field, one hand on a phone. No prices, no money figures and nothing about other salesmen.
 * Every figure is the salesman's own, from /inventory/my-stock, /requests/counts and /sales/dashboard.
 */
export function SalesmanDashboard() {
  const user = useAuth(s => s.user)!, first = user.fullName.split(" ")[0];
  const stock = useQuery({ queryKey: ["inventory", "my-stock", "", "ALL"], queryFn: () => api("/inventory/my-stock", {}, MyStock), ...live });
  const counts = useQuery({ queryKey: ["request-counts"], queryFn: () => api("/requests/counts", {}, RequestCounts), ...live });
  const day = useQuery({ queryKey: ["orders", "sales-dashboard"], queryFn: () => api("/sales/dashboard", {}, SalesDashboard), ...live });
  const sales = useQuery({ queryKey: ["orders", "sales", "dash-mine"], queryFn: () => api("/sales?limit=5", {}, SaleList), ...live });
  const custs = useQuery({ queryKey: ["requests", "customer", "dash-mine"], queryFn: () => api("/customer-requests?limit=5", {}, CustomerRequestList), ...live });
  const flow = stock.data?.flow ?? [], v = stock.data?.vehicle, d = day.data, k = counts.data;
  const free = flow.reduce((t, f) => t + f.availablePieces, 0), sold = flow.reduce((t, f) => t + f.sold, 0);
  const freeSplit = mixedSplit(flow.map(f => [f.availablePieces, f.piecesPerCase] as const)), soldSplit = mixedSplit(flow.map(f => [f.sold, f.piecesPerCase] as const));
  const onVehicle = flow.filter(f => f.availablePieces > 0).sort((a, b) => b.availablePieces - a.availablePieces).slice(0, 8);
  const closingDone = !!d?.closing;
  return (
    <>
      <DashHero kicker={v ? `${v.vehicleName} · ${v.registrationNumber}` : "My day"} title={`${greeting()}, ${first}`} actions={[{ to: "/create-bill", icon: "plus", label: "Create bill", primary: true }, { to: "/customer-requests", icon: "store", label: "Customer requests" }]}>
        {v ? `${mixedText(freeSplit.cases, freeSplit.loose, free)} free on your vehicle.` : "No vehicle is assigned to you yet. Ask the office."}
      </DashHero>
      <div className="d-groups d-gap">
        <MetricGroup title="Today" icon="calendar" tone="green" cols={3}>
          <KpiCard label="Sales today" value={d ? n(d.today.sales) : "–"} icon="cart" tone="green" to="/orders" hint="Field sales you recorded" />
          <KpiCard label="Sold today" value={d ? mixedText(d.today.cases, d.today.loosePieces, d.today.pieces) : "–"} icon="package" tone="green" to="/orders" hint="Across today's sales" />
          <KpiCard label="Daily closing" value={d ? (closingDone ? "Done" : "Not done") : "–"} icon="check" tone={closingDone ? "green" : "amber"} hot={!!d && !closingDone} to="/closing" hint={d?.closing?.closingNumber ?? "Submit it at the end of the day"} />
        </MetricGroup>
        <MetricGroup title="My vehicle" icon="truck" tone="blue" cols={3}>
          <KpiCard label="Free on my vehicle" value={stock.isLoading ? "–" : mixedText(freeSplit.cases, freeSplit.loose, free)} icon="truck" tone="blue" to="/my-stock" hint="Available to sell" />
          <KpiCard label="Sold so far" value={stock.isLoading ? "–" : mixedText(soldSplit.cases, soldSplit.loose, sold)} icon="cart" tone="teal" to="/my-stock" hint="From the stock you loaded" />
          {d && d.pendingLoads > 0 && <KpiCard label="Loads waiting" value={d.pendingLoads} icon="inbox" tone="amber" hot to="/my-stock" hint="Stock the office is sending" />}
        </MetricGroup>
        <MetricGroup title="Pending work" icon="clock" tone="amber" cols={3}>
          <KpiCard label="Customer requests pending" value={k?.customerRequestsPending ?? "–"} icon="users" tone="purple" to="/customer-requests" hint="New shops and locations" />
        </MetricGroup>
      </div>
      <div className="x-grid cols-2 d-gap">
        <DashSection title="Stock on my vehicle" sub="Pieces still free to sell, by product">
          <RankBars tone="blue" unit=" pcs" rows={onVehicle.map(f => ({ label: f.productName, sub: `Loaded ${describe(f.loaded, f.piecesPerCase)} · sold ${describe(f.sold, f.piecesPerCase)}`, value: f.availablePieces, display: describe(f.availablePieces, f.piecesPerCase) }))}
            empty={<DashEmpty icon="truck" title={v ? "Nothing free on your vehicle" : "No vehicle assigned"}>{v ? "Ask the office for a load." : "Ask the office to assign you a vehicle."}</DashEmpty>} />
        </DashSection>
        <DashSection title="My recent sales" sub="Your latest direct route sales" action={<Link to="/orders">See all</Link>}>
          {sales.isLoading ? <SkeletonRows /> : sales.isError ? <ErrorState error={sales.error} onRetry={() => sales.refetch()} /> : (sales.data?.items.length ?? 0) === 0 ? <DashEmpty icon="file" title="No sales yet">Create a bill when a shop wants to buy.</DashEmpty> : (
            <ul className="d-list">{sales.data!.items.map(b => <li key={b.id}><Link to={`/orders/${b.id}`}><b>{b.orderNumber}</b> · {b.shopName ?? "Shop"}<small>{mixedText(b.cases, b.loosePieces, b.pieces)} · {formatDateTime(b.orderDate)}</small></Link></li>)}</ul>)}
        </DashSection>
      </div>
      <div className="d-gap"><DashSection title="My customer requests" sub="New shops and corrected locations you asked for" action={<Link to="/customer-requests">See all</Link>}>
        {custs.isLoading ? <SkeletonRows /> : custs.isError ? <ErrorState error={custs.error} onRetry={() => custs.refetch()} /> : (custs.data?.items.length ?? 0) === 0 ? <DashEmpty icon="users" title="No customer requests">Ask for a new shop or a corrected location.</DashEmpty> : (
          <ul className="d-list">{custs.data!.items.map(r => <li key={r.id}><Link to="/customer-requests"><b>{r.requestNumber}</b> · {r.requestType === "NEW_CUSTOMER" ? r.shopName : r.customerShopName} <RequestBadge status={r.status} /><small>{formatDateTime(r.requestedAt)}</small></Link></li>)}</ul>)}
      </DashSection></div>
    </>
  );
}
