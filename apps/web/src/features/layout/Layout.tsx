import type { CSSProperties, ReactNode } from "react";
import { useEffect, useRef, useState } from "react";
import { Link, NavLink, Outlet, useLocation, useNavigate } from "react-router-dom";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { usePullToRefresh } from "../../lib/pullToRefresh.ts";
import { refreshAgency } from "../agency/RefreshProfile.tsx";
import { Approvals, AgencyHeader, RequestCounts } from "@inaivo/contracts";
import { api, apiVoid, REVIEW_MODE, REVIEW_REPLICA } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { initials, ROLE_LABEL } from "../../lib/format.ts";
import { Icon } from "../../components/Icon.tsx";
import { ResetCount } from "../auth/PasswordResetRequestsPage.tsx";
import { SignedImage } from "../../components/ui.tsx";
import { AgencyLogoButton } from "./AgencyLogoPreview.tsx";
import { DESKTOP_QUERY, useMediaQuery } from "../../lib/useMediaQuery.ts";
import { PAYMENTS_PAUSED } from "../../lib/features.ts";
import { PushPrompt } from "./PushPrompt.tsx";
import { forgetDevice } from "../../lib/web-push.ts";
import { NotificationBell } from "./NotificationBell.tsx";

interface Item { to?: string; paused?: boolean; label: string; icon: string; perm?: string; anyOf?: string[]; hideFor?: string[]; badge?: "approvals" | "custreq" | "pwreset" }
// Grouped by the job being done; each group has its own soft colour and every entry its own icon. Keep in step with the mobile menu (app_shell.dart).
const NAV: { title: string; color: string; items: Item[] }[] = [
  { title: "Home", color: "#b7e07a", items: [{ to: "/", label: "Dashboard", icon: "dashboard" }] },
  { title: "Orders & Bills", color: "#86d9a6", items: [
    // Create Bill is ONE screen for every role that can order: it submits an ORDER (POST /orders). Staff can also start an order for a shop from Invoices > New order (/invoices/new) instead.
    { to: "/create-bill", label: "Create Bill", icon: "billplus", perm: "order:create" },
    // The customer's own storefront: a separate screen and nav entry (customers never see Create Bill). It submits the same kind of order, for the signed-in customer only.
    { to: "/shop", label: "Shop", icon: "store", perm: "order:place" },
    { to: "/orders", label: "Orders", icon: "cart", perm: "order:read" }, { to: "/invoices", label: "Invoices", icon: "file", perm: "invoice:read" },
    { to: "/returns", label: "Returns", icon: "undo", anyOf: ["return:read", "return:inspect"] }] },
  { title: "Money", color: "#f4cf77", items: [
    PAYMENTS_PAUSED ? { label: "Payments", icon: "wallet", perm: "payment:read", paused: true } : { to: "/payments", label: "Payments", icon: "wallet", perm: "payment:read" },
    { to: "/closing", label: "Daily Closing", icon: "calendar", perm: "closing:read" }] },
  { title: "Delivery", color: "#8ec7f4", items: [{ to: "/routes", label: "Routes", icon: "map", anyOf: ["route:read", "route:manage"] }, { to: "/dispatches", label: "Route Dispatches", icon: "send", perm: "dispatch:read" },
    { to: "/inventory/vehicles", label: "Vehicles & Loading", icon: "van", perm: "inventory:read" }, { to: "/deliveries", label: "Deliveries", icon: "truck", perm: "delivery:read" }] },
  { title: "Stock", color: "#f0ac85", items: [{ to: "/my-stock", label: "My Stock", icon: "bag", perm: "stock:mine" }, { to: "/inventory/stock", label: "Godown Stock", icon: "warehouse", perm: "inventory:read" }, { to: "/inventory/inwards", label: "Stock Inward", icon: "inbox", perm: "inventory:read" },
    { to: "/inventory/movements", label: "Stock Movements", icon: "repeat", perm: "inventory:read" }, { to: "/inventory/adjustments", label: "Damage & Adjustments", icon: "alert", perm: "inventory:read" }, { to: "/inventory/reports", label: "Stock Reports", icon: "pie", perm: "inventory:read" }] },
  { title: "Products", color: "#c5b3f5", items: [{ to: "/products", label: "Products", icon: "package" }, { to: "/categories", label: "Categories", icon: "shapes", hideFor: ["SALESMAN", "CUSTOMER"] }, { to: "/brands", label: "Brands", icon: "award", hideFor: ["SALESMAN", "CUSTOMER"] },
    { to: "/manufacturers", label: "Manufacturers", icon: "factory", hideFor: ["SALESMAN", "CUSTOMER"] }, { to: "/pricing", label: "Pricing", icon: "rupee", perm: "product:write" }] },
  { title: "People", color: "#f3afc8", items: [
    // Administrators reach every account type through Users. Office staff and salesmen cannot open Users (it needs user:create:staff), so they keep the Customers page they already had.
    { to: "/customers", label: "Customers", icon: "contact", perm: "user:read:customer" }, { to: "/users", label: "Users", icon: "users", perm: "user:create:staff" },
    { to: "/customer-requests", label: "Customer Requests", icon: "userplus", anyOf: ["request:customer:create", "request:review"], badge: "custreq" }] },
  { title: "Action Needed", color: "#f59e94", items: [{ to: "/approvals", label: "Approvals", icon: "check", perm: "product:write", badge: "approvals" }, { to: "/discount-requests", label: "Discount Requests", icon: "percent", perm: "discount:approve" }, { to: "/password-reset-requests", label: "Password Reset Requests", icon: "shield", perm: "user:reset-password", badge: "pwreset" }] },
  { title: "Help & Account", color: "#c3d3c7", items: [{ to: "/agency", label: "Agency Profile", icon: "building", perm: "agency:write" }, { to: "/my-profile", label: "My Profile", icon: "user" }, { to: "/settings", label: "Settings", icon: "sliders", perm: "settings:read" }] },
];
const TITLES: [string, string][] = [["/shop", "Shop"], ["/discount-requests", "Discount Requests"], ["/settings", "Settings"], ["/deliveries", "Deliveries"], ["/dispatches/new", "Route dispatch"], ["/dispatches", "Route dispatches"], ["/invoices/new", "New order"], ["/create-bill", "Create Bill"], ["/sales/new", "Create bill"], ["/routes", "Routes"], ["/invoices", "Invoices"], ["/customer-requests", "Customer requests"], ["/master-products", "Product master"], ["/shop", "Shop"], ["/orders", "Orders"], ["/returns", "Returns"], ["/closing", "Daily closing"], ["/products/new", "Add product"], ["/products", "Products"], ["/categories", "Categories"], ["/brands", "Brands"], ["/manufacturers", "Manufacturers"], ["/pricing", "Pricing"],
  ["/users/new", "Create user"], ["/users", "Users"], ["/office-staff", "Office staff"], ["/salesmen", "Salesmen"], ["/customers", "Customers"], ["/inventory/stock", "Godown stock"], ["/inventory/inwards", "Stock inward"], ["/inventory/vehicles", "Vehicles & loading"], ["/inventory/movements", "Stock movements"], ["/inventory/adjustments", "Damage & adjustments"], ["/inventory/reports", "Stock reports"], ["/my-stock", "My stock"], ["/approvals", "Approvals"], ["/password-reset-requests", "Password reset requests"], ["/agency", "Agency profile"], ["/my-profile", "My profile"], ["/change-password", "Change password"]];

/** The agency name and logo in the header. Only staff can open the Agency Profile; salesmen and customers just see the branding. */
function AgencyChip({ link, logo, children }: { link: boolean; logo: ReactNode; children: ReactNode }) {
  // the logo is its own button (it opens the preview); only the name opens the profile, so no button sits inside a link
  return (
    <div className="x-agency" aria-label="Agency">
      {logo}
      {link ? <Link to="/agency" className="x-agency-text" title="Agency profile" aria-label="Open agency profile" style={{ textDecoration: "none", color: "inherit" }}>{children}</Link> : <div className="x-agency-text">{children}</div>}
    </div>
  );
}

export function Layout() {
  const user = useAuth(s => s.user)!, clear = useAuth(s => s.clear);
  const desktop = useMediaQuery(DESKTOP_QUERY, true);
  const [drawer, setOpen] = useState(false), [menu, setMenu] = useState(false);
  const open = drawer && !desktop;                       // on a desktop the sidebar is always there; a drawer left "open" before a resize can never linger
  const burgerRef = useRef<HTMLButtonElement>(null);
  const loc = useLocation(), nav = useNavigate(), menuRef = useRef<HTMLDivElement>(null);
  const staff = user.permissions.includes("product:write");
  const agency = useQuery({ queryKey: ["agency", "header"], queryFn: () => api("/agency/profile", {}, AgencyHeader), retry: false });
  const approvals = useQuery({ queryKey: ["approvals"], queryFn: () => api("/approvals", {}, Approvals), enabled: staff, refetchInterval: 30_000, retry: false });
  const resetAdmin = user.permissions.includes("user:reset-password");
  const resets = useQuery({ queryKey: ["password-reset-count"], queryFn: () => api("/password-reset-requests/count", {}, ResetCount), enabled: resetAdmin, refetchInterval: 30_000, retry: false });
  const reviewer = user.permissions.includes("request:review"), requester = user.permissions.includes("request:customer:create");
  const counts = useQuery({ queryKey: ["request-counts"], queryFn: () => api("/requests/counts", {}, RequestCounts), enabled: reviewer || requester, refetchInterval: 30_000, retry: false });
  const badge = (b?: Item["badge"]) => b === "approvals" ? approvals.data?.total ?? 0 : b === "pwreset" ? resets.data?.pending ?? 0 : b === "custreq" ? counts.data?.customerRequestsPending ?? 0 : 0;
  useEffect(() => { setOpen(false); setMenu(false); }, [loc.pathname]);
  useEffect(() => { if (desktop) setOpen(false); }, [desktop]);
  useEffect(() => {                                       // drawer open: Escape closes it, the page behind does not scroll
    if (!open) return;
    const key = (e: KeyboardEvent) => { if (e.key === "Escape") { setOpen(false); burgerRef.current?.focus(); } };
    document.addEventListener("keydown", key);
    const prev = document.body.style.overflow; document.body.style.overflow = "hidden";
    return () => { document.removeEventListener("keydown", key); document.body.style.overflow = prev; };
  }, [open]);
  useEffect(() => { const h = (e: MouseEvent) => { if (menuRef.current && !menuRef.current.contains(e.target as Node)) setMenu(false); }; document.addEventListener("mousedown", h); return () => document.removeEventListener("mousedown", h); }, []);
  const title = loc.pathname === "/" ? "Dashboard" : TITLES.find(([p]) => loc.pathname.startsWith(p))?.[1] ?? "";
  const signOut = () => { forgetDevice(); apiVoid("/auth/logout", { method: "POST" }).catch(() => { /* the session may already be gone */ }); clear(); nav("/sign-in", { replace: true }); };   // the request is sent with the token first, then the session is dropped at once: sign-out never waits on the server
  const a = agency.data;
  const qcTop = useQueryClient();
  /** Pulling down on a touch screen re-reads the agency profile and logo and every query of the page on screen (filters and search stay as they are; cached rows stay visible meanwhile). */
  const ptr = usePullToRefresh(async () => { await refreshAgency(qcTop); await qcTop.invalidateQueries({ predicate: q => q.queryKey[0] !== "agency" && q.queryKey[0] !== "signed-url", refetchType: "active" }); });
  return (
    <>
      <aside id="main-nav" className={`x-side${open ? " open" : ""}`} aria-label="Main navigation" {...(!desktop && !open ? { inert: "" as unknown as boolean, "aria-hidden": true } : {})}>
        <div className="x-brand"><img src="/brand/inaivo-logo-128.png" alt="INAIVO" width={44} height={44} /><div><div className="x-brand-name">INAIVO</div><div className="x-brand-sub">Distribution • Retail • Billing</div></div></div>
        <nav className="x-nav">
          {NAV.map(g => {
            const items = g.items.filter(i => (!i.perm || user.permissions.includes(i.perm)) && (!i.anyOf || i.anyOf.some(p => user.permissions.includes(p))) && !i.hideFor?.includes(user.role));
            if (!items.length) return null;
            return (
              <div key={g.title} style={{ "--nav": g.color } as CSSProperties}>
                <div className="x-nav-title">{g.title}</div>
                {items.map(i => i.to
                  ? <NavLink key={i.label} to={i.to} end={i.to === "/"} className={({ isActive }) => `x-nav-item${isActive && !(i.to === "/invoices" && loc.pathname === "/invoices/new") ? " active" : ""}`}><span className="x-nav-ic"><Icon name={i.icon} /></span>{i.to === "/orders" && user.role === "CUSTOMER" ? "My Orders" : i.label}{i.badge && badge(i.badge) > 0 && <span className="x-count">{badge(i.badge)}</span>}</NavLink>
                  : <div key={i.label} className="x-nav-item soon" title={i.paused ? `${i.label} is paused` : "Under development"} aria-disabled="true"><span className="x-nav-ic"><Icon name={i.icon} /></span>{i.label}<span className="x-pill">{i.paused ? "Paused" : "Soon"}</span></div>)}
              </div>
            );
          })}
        </nav>
        <div className="x-side-foot">Trade Smarter. Grow Together.</div>
      </aside>
      {open && <div className="x-scrim" data-testid="nav-scrim" onClick={() => setOpen(false)} aria-hidden="true" />}
      <div className="x-main">
        {REVIEW_MODE && <div className="x-review" role="status" data-testid="review-banner"><b>Review mode.</b> {REVIEW_REPLICA ? "You are looking at a sanitized local copy of production data (names, phones, addresses and tax identifiers are masked)." : "You are looking at real production data."} Anything that would create, change, approve, delete or record something is disabled and is not sent to the server.</div>}
        <header className="x-header">
          {!desktop && <button ref={burgerRef} className="x-btn ghost sm x-burger" onClick={() => setOpen(o => !o)} aria-label={open ? "Close navigation" : "Open navigation"} aria-expanded={open} aria-controls="main-nav"><Icon name="menu" /></button>}
          <div className="title">{title}</div><div className="spacer" />
          <NotificationBell />
          <AgencyChip link={user.role !== "SALESMAN" && user.role !== "CUSTOMER"} logo={<AgencyLogoButton fileId={a?.logoFileId} name={a?.displayName ?? "Your agency"} />}>
            <span style={{ minWidth: 0 }}><div className="x-agency-name">{a?.displayName ?? "Your agency"}</div><div className="x-agency-sub">{a?.ownerName ? `Owner: ${a.ownerName}` : "Agency"}</div></span>
          </AgencyChip>
          <div className="x-user" ref={menuRef}>
            <button onClick={() => setMenu(m => !m)} aria-haspopup="menu" aria-expanded={menu} aria-label="Account menu"><span className="x-avatar"><SignedImage fileId={user.avatarFileId} alt="" fallback={<>{initials(user.fullName)}</>} /></span><span className="who-name" style={{ textAlign: "left" }}><div className="strong" style={{ fontSize: 13, lineHeight: 1.2 }}>{user.fullName}</div><div className="muted" style={{ fontSize: 11.5 }}>{ROLE_LABEL[user.role]}</div></span></button>
            {menu && <div className="x-menu" role="menu"><div className="who"><div className="strong">{user.fullName}</div><div className="muted small">{user.phone} · {ROLE_LABEL[user.role]}</div></div>
              <Link to="/my-profile" role="menuitem"><Icon name="user" />My profile</Link><Link to="/change-password" role="menuitem"><Icon name="key" />Change password</Link><button role="menuitem" onClick={signOut}><Icon name="logout" />Sign out</button></div>}
          </div>
        </header>
        {(ptr.pull > 0 || ptr.busy) && <div className="x-ptr" role="status" aria-live="polite" style={{ height: ptr.pull }}>{ptr.busy ? "Refreshing…" : ptr.ready ? "Release to refresh" : "Pull down to refresh"}</div>}
        <main className="x-content"><PushPrompt userId={user.id} /><div key={loc.pathname} className="x-route"><Outlet /></div></main>
      </div>
    </>
  );
}
