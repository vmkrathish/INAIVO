import { Link } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { CustomerRequestList, InwardList, MyStock, RequestCounts, SalesDashboard, StockList } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { formatDateTime } from "../../lib/format.ts";
import { Card, CardHead, EmptyState, ErrorState, SkeletonRows } from "../../components/ui.tsx";
import { Icon } from "../../components/Icon.tsx";
import { NotificationsCard } from "./NotificationsCard.tsx";
import { RequestBadge } from "../requests/shared.tsx";

const greeting = () => { const h = new Date().getHours(); return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"; };
const live = { refetchInterval: 30_000, refetchOnWindowFocus: true, staleTime: 5_000 } as const;

/** A big, tappable work tile: what needs doing, and how many. */
function Tile({ to, icon, label, value, hint, hot }: { to: string; icon: string; label: string; value: React.ReactNode; hint?: React.ReactNode; hot?: boolean }) {
  return (
    <Link to={to} className={`x-tile${hot ? " hot" : ""}`}>
      <span className="x-tile-icon"><Icon name={icon} /></span>
      <span className="x-tile-body"><span className="x-tile-value">{value}</span><span className="x-tile-label">{label}</span>{hint && <span className="x-tile-hint">{hint}</span>}</span>
    </Link>
  );
}

/** Office staff: a work queue. What is waiting for the office today, and the shortcuts to do it. */
export function OfficeDashboard() {
  const user = useAuth(s => s.user)!, first = user.fullName.split(" ")[0];
  const counts = useQuery({ queryKey: ["request-counts"], queryFn: () => api("/requests/counts", {}, RequestCounts), ...live });
  const stock = useQuery({ queryKey: ["inventory", "stock", "dash"], queryFn: () => api("/inventory/stock?limit=1", {}, StockList), ...live });
  const inwards = useQuery({ queryKey: ["inventory", "inwards", "dash"], queryFn: () => api("/inventory/inwards?status=PENDING&limit=1", {}, InwardList), ...live });
  const custs = useQuery({ queryKey: ["requests", "customer", "dash"], queryFn: () => api("/customer-requests?status=PENDING&limit=5", {}, CustomerRequestList), ...live });
  const c = counts.data, s = stock.data?.summary;
  const todo = c?.customerRequestsPending ?? 0;
  return (
    <>
      <div className="x-hero office">
        <div><div className="x-hero-kicker">Office desk</div><h1>{greeting()}, {first}</h1>
          <p>{counts.isLoading ? "Checking what is waiting…" : todo === 0 ? "Nothing is waiting for you right now." : `${todo} ${todo === 1 ? "item is" : "items are"} waiting for the office.`}</p></div>
        <div className="x-hero-actions"><Link className="x-btn" to="/inventory/inwards"><Icon name="inbox" />Record stock inward</Link><Link className="x-btn secondary" to="/inventory/vehicles"><Icon name="truck" />Load a vehicle</Link></div>
      </div>
      <div style={{ marginBottom: 16 }}><NotificationsCard /></div>
      <div className="x-tiles">
        <Tile to="/customer-requests" icon="users" label="Customer requests" value={c?.customerRequestsPending ?? "–"} hot={(c?.customerRequestsPending ?? 0) > 0} />
        <Tile to="/inventory/inwards" icon="inbox" label="Stock inwards pending" value={inwards.data?.total ?? "–"} />
        <Tile to="/inventory/stock" icon="warehouse" label="Godown stock (pieces)" value={s ? s.totalPieces.toLocaleString("en-IN") : "–"} hint={s ? <><span>{s.low} low · {s.outOfStock} finished</span><span className="x-godown-split"><small data-testid="godown-cases">{(s.totalCases ?? 0).toLocaleString("en-IN")} Cases <i title="Counted product by product, each in its own pack size">(mixed packs)</i></small><small data-testid="godown-loose">{(s.totalLoosePieces ?? 0).toLocaleString("en-IN")} Loose Pieces</small></span></> : undefined} />
        <Tile to="/orders" icon="cart" label="Orders" value="Open" />
      </div>
      <div className="x-grid cols-2" style={{ marginTop: 18 }}>
        <Card><CardHead title="Customer requests waiting" action={<Link to="/customer-requests">See all</Link>} />
          {custs.isLoading ? <SkeletonRows /> : custs.isError ? <ErrorState error={custs.error} onRetry={() => custs.refetch()} /> : (custs.data?.items.length ?? 0) === 0 ? <EmptyState icon="check" title="All caught up">No customer requests are waiting.</EmptyState> : (
            <ul className="x-list">{custs.data!.items.map(r => <li key={r.id}><Link to="/customer-requests"><b>{r.requestNumber}</b> · {r.requestType === "NEW_CUSTOMER" ? `New: ${r.shopName ?? ""}` : `Location: ${r.customerShopName ?? ""}`}<span className="muted small"> {r.requestedByName} · {formatDateTime(r.requestedAt)}</span></Link></li>)}</ul>)}
        </Card>
      </div>
      <Card><CardHead title="Shortcuts" /><div className="x-card-pad x-quick x-quick-row">
        <Link to="/inventory/movements"><Icon name="repeat" />Stock movements</Link><Link to="/inventory/adjustments"><Icon name="alert" />Damage &amp; adjustments</Link><Link to="/inventory/reports"><Icon name="trend" />Stock reports</Link>
        <Link to="/customers"><Icon name="store" />Customers</Link><Link to="/returns"><Icon name="undo" />Returns</Link><Link to="/products"><Icon name="package" />Products</Link>
      </div></Card>
    </>
  );
}

/** Salesman: my day. My vehicle, my open requests, and the next thing to do. No prices and nothing about other salesmen. */
export function SalesmanDashboard() {
  const user = useAuth(s => s.user)!, first = user.fullName.split(" ")[0];
  const stock = useQuery({ queryKey: ["inventory", "my-stock", "", "ALL"], queryFn: () => api("/inventory/my-stock", {}, MyStock), ...live });
  const counts = useQuery({ queryKey: ["request-counts"], queryFn: () => api("/requests/counts", {}, RequestCounts), ...live });
  const day = useQuery({ queryKey: ["orders", "sales-dashboard"], queryFn: () => api("/sales/dashboard", {}, SalesDashboard), ...live });
  const custs = useQuery({ queryKey: ["requests", "customer", "dash-mine"], queryFn: () => api("/customer-requests?limit=5", {}, CustomerRequestList), ...live });
  const flow = stock.data?.flow ?? [], v = stock.data?.vehicle;
  const free = flow.reduce((t, f) => t + f.availablePieces, 0), sold = flow.reduce((t, f) => t + f.sold, 0);
  return (
    <>
      <div className="x-hero salesman">
        <div><div className="x-hero-kicker">{v ? `${v.vehicleName} · ${v.registrationNumber}` : "My day"}</div><h1>{greeting()}, {first}</h1>
          <p>{v ? `${free.toLocaleString("en-IN")} pieces are free on your vehicle.` : "No vehicle is assigned to you yet. Ask the office."}</p></div>
        <div className="x-hero-actions"><Link className="x-btn" to="/create-bill"><Icon name="plus" />Create bill</Link><Link className="x-btn secondary" to="/customer-requests"><Icon name="store" />Customer requests</Link></div>
      </div>
      <div className="x-tiles">
        <Tile to="/my-stock" icon="truck" label="Free on my vehicle (pieces)" value={stock.isLoading ? "–" : free.toLocaleString("en-IN")} />
        <Tile to="/my-stock" icon="cart" label="Sold so far (pieces)" value={stock.isLoading ? "–" : sold.toLocaleString("en-IN")} />
        <Tile to="/customer-requests" icon="users" label="Customer requests pending" value={counts.data?.customerRequestsPending ?? "–"} />
        <Tile to="/closing" icon="warehouse" label="Daily closing" value={day.data?.closing ? "Done" : "Not done"} hint={day.data?.closing?.closingNumber} hot={!!day.data && !day.data.closing} />
      </div>
      <div className="x-grid cols-2" style={{ marginTop: 18 }}>
        <Card><CardHead title="My customer requests" action={<Link to="/customer-requests">See all</Link>} />
          {custs.isLoading ? <SkeletonRows /> : custs.isError ? <ErrorState error={custs.error} onRetry={() => custs.refetch()} /> : (custs.data?.items.length ?? 0) === 0 ? <EmptyState icon="users" title="No customer requests">Ask for a new shop or a corrected location.</EmptyState> : (
            <ul className="x-list">{custs.data!.items.map(r => <li key={r.id}><Link to="/customer-requests"><b>{r.requestNumber}</b> · {r.requestType === "NEW_CUSTOMER" ? r.shopName : r.customerShopName} <RequestBadge status={r.status} /><span className="muted small"> {formatDateTime(r.requestedAt)}</span></Link></li>)}</ul>)}
        </Card>
      </div>
      <Card><CardHead title="Shortcuts" /><div className="x-card-pad x-quick x-quick-row">
        <Link to="/my-stock"><Icon name="warehouse" />My stock &amp; movements</Link><Link to="/customers"><Icon name="store" />My customers</Link><Link to="/orders"><Icon name="cart" />My orders</Link>
        <Link to="/returns"><Icon name="undo" />My returns</Link><Link to="/closing"><Icon name="file" />Daily closing</Link><Link to="/products"><Icon name="package" />Products</Link>
      </div></Card>
    </>
  );
}
