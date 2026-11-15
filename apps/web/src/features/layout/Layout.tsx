import { useEffect, useRef, useState } from "react";
import { Link, NavLink, Outlet, useLocation, useNavigate } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { Approvals, AgencyProfile } from "@inaivo/contracts";
import { api, apiVoid } from "../../lib/api.ts";
import { useAuth } from "../../lib/auth-store.ts";
import { initials, ROLE_LABEL } from "../../lib/format.ts";
import { Icon } from "../../components/Icon.tsx";
import { SignedImage } from "../../components/ui.tsx";
import { DESKTOP_QUERY, useMediaQuery } from "../../lib/useMediaQuery.ts";

interface Item { to?: string; label: string; icon: string; perm?: string; badge?: "approvals" }
const NAV: { title: string; items: Item[] }[] = [
  { title: "Overview", items: [{ to: "/", label: "Dashboard", icon: "dashboard" }] },
  { title: "Catalogue", items: [{ to: "/products", label: "Products", icon: "package" }, { to: "/categories", label: "Categories", icon: "tag" }, { to: "/brands", label: "Brands", icon: "award" },
    { to: "/manufacturers", label: "Manufacturers", icon: "factory" }, { to: "/pricing", label: "Pricing", icon: "rupee", perm: "product:write" }] },
  { title: "People", items: [{ to: "/users", label: "Users", icon: "users", perm: "user:read" }, { to: "/office-staff", label: "Office Staff", icon: "briefcase", perm: "user:read" },
    { to: "/salesmen", label: "Salesmen", icon: "truck", perm: "user:read" }, { to: "/customers", label: "Customers", icon: "store", perm: "user:read" }] },
  { title: "Inventory", items: [{ to: "/inventory/stock", label: "Godown Stock", icon: "warehouse", perm: "inventory:read" }, { to: "/inventory/inwards", label: "Stock Inward", icon: "inbox", perm: "inventory:read" },
    { to: "/inventory/vehicles", label: "Vehicles & Loading", icon: "truck", perm: "inventory:read" }, { to: "/inventory/movements", label: "Stock Movements", icon: "repeat", perm: "inventory:read" },
    { to: "/inventory/adjustments", label: "Damage & Adjustments", icon: "alert", perm: "inventory:read" }, { to: "/inventory/reports", label: "Stock Reports", icon: "trend", perm: "inventory:read" },
    { to: "/my-stock", label: "My Stock", icon: "warehouse", perm: "stock:mine" }] },
  { title: "Business Operations", items: [{ label: "Orders", icon: "cart" }, { label: "Invoices", icon: "file" }, { label: "Deliveries", icon: "truck" }, { label: "Payments", icon: "wallet" }, { label: "Returns", icon: "undo" }] },
  { title: "Administration", items: [{ to: "/approvals", label: "Approvals", icon: "check", perm: "product:write", badge: "approvals" }, { to: "/agency", label: "Agency Profile", icon: "building" }, { to: "/my-profile", label: "My Profile", icon: "user" }, { label: "Settings", icon: "sliders" }] },
];
const TITLES: [string, string][] = [["/products/new", "Add product"], ["/products", "Products"], ["/categories", "Categories"], ["/brands", "Brands"], ["/manufacturers", "Manufacturers"], ["/pricing", "Pricing"],
  ["/users/new", "Create user"], ["/users", "Users"], ["/office-staff", "Office staff"], ["/salesmen", "Salesmen"], ["/customers", "Customers"], ["/inventory/stock", "Godown stock"], ["/inventory/inwards", "Stock inward"], ["/inventory/vehicles", "Vehicles & loading"], ["/inventory/movements", "Stock movements"], ["/inventory/adjustments", "Damage & adjustments"], ["/inventory/reports", "Stock reports"], ["/my-stock", "My stock"], ["/approvals", "Approvals"], ["/agency", "Agency profile"], ["/my-profile", "My profile"], ["/change-password", "Change password"]];

export function Layout() {
  const user = useAuth(s => s.user)!, clear = useAuth(s => s.clear);
  const desktop = useMediaQuery(DESKTOP_QUERY, true);
  const [drawer, setOpen] = useState(false), [menu, setMenu] = useState(false);
  const open = drawer && !desktop;                       // on a desktop the sidebar is always there; a drawer left "open" before a resize can never linger
  const burgerRef = useRef<HTMLButtonElement>(null);
  const loc = useLocation(), nav = useNavigate(), menuRef = useRef<HTMLDivElement>(null);
  const staff = user.permissions.includes("product:write");
  const agency = useQuery({ queryKey: ["agency", "profile"], queryFn: () => api("/agency/profile", {}, AgencyProfile), retry: false });
  const approvals = useQuery({ queryKey: ["approvals"], queryFn: () => api("/approvals", {}, Approvals), enabled: staff, refetchInterval: 60_000, retry: false });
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
  const signOut = () => { apiVoid("/auth/logout", { method: "POST" }).catch(() => { /* the session may already be gone */ }); clear(); nav("/sign-in", { replace: true }); };   // the request is sent with the token first, then the session is dropped at once: sign-out never waits on the server
  const a = agency.data;
  return (
    <>
      <aside id="main-nav" className={`x-side${open ? " open" : ""}`} aria-label="Main navigation" {...(!desktop && !open ? { inert: "" as unknown as boolean, "aria-hidden": true } : {})}>
        <div className="x-brand"><img src="/brand/inaivo-logo-128.png" alt="INAIVO" width={44} height={44} /><div><div className="x-brand-name">INAIVO</div><div className="x-brand-sub">Distribution • Retail • Billing</div></div></div>
        <nav className="x-nav">
          {NAV.map(g => {
            const items = g.items.filter(i => !i.perm || user.permissions.includes(i.perm));
            if (!items.length) return null;
            return (
              <div key={g.title}>
                <div className="x-nav-title">{g.title}</div>
                {items.map(i => i.to
                  ? <NavLink key={i.label} to={i.to} end={i.to === "/"} className={({ isActive }) => `x-nav-item${isActive ? " active" : ""}`}><Icon name={i.icon} />{i.label}{i.badge === "approvals" && (approvals.data?.total ?? 0) > 0 && <span className="x-count">{approvals.data!.total}</span>}</NavLink>
                  : <div key={i.label} className="x-nav-item soon" title="Under development" aria-disabled="true"><Icon name={i.icon} />{i.label}<span className="x-pill">Soon</span></div>)}
              </div>
            );
          })}
        </nav>
        <div className="x-side-foot">Trade Smarter. Grow Together.</div>
      </aside>
      {open && <div className="x-scrim" data-testid="nav-scrim" onClick={() => setOpen(false)} aria-hidden="true" />}
      <div className="x-main">
        <header className="x-header">
          {!desktop && <button ref={burgerRef} className="x-btn ghost sm x-burger" onClick={() => setOpen(o => !o)} aria-label={open ? "Close navigation" : "Open navigation"} aria-expanded={open} aria-controls="main-nav"><Icon name="menu" /></button>}
          <div className="title">{title}</div><div className="spacer" />
          <Link to="/agency" className="x-agency" title="Agency profile" style={{ textDecoration: "none", color: "inherit" }}>
            <span className="x-agency-logo"><SignedImage fileId={a?.logoFileId} alt={`${a?.displayName ?? "Agency"} logo`} fallback={<>{initials(a?.displayName ?? "SRS")}</>} /></span>
            <span style={{ minWidth: 0 }}><div className="x-agency-name">{a?.displayName ?? "Your agency"}</div><div className="x-agency-sub">{a?.ownerName ? `Owner: ${a.ownerName}` : "Agency"}</div></span>
          </Link>
          <div className="x-user" ref={menuRef}>
            <button onClick={() => setMenu(m => !m)} aria-haspopup="menu" aria-expanded={menu} aria-label="Account menu"><span className="x-avatar">{initials(user.fullName)}</span><span className="who-name" style={{ textAlign: "left" }}><div className="strong" style={{ fontSize: 13, lineHeight: 1.2 }}>{user.fullName}</div><div className="muted" style={{ fontSize: 11.5 }}>{ROLE_LABEL[user.role]}</div></span></button>
            {menu && <div className="x-menu" role="menu"><div className="who"><div className="strong">{user.fullName}</div><div className="muted small">{user.phone} · {ROLE_LABEL[user.role]}</div></div>
              <Link to="/my-profile" role="menuitem"><Icon name="user" />My profile</Link><Link to="/change-password" role="menuitem"><Icon name="key" />Change password</Link><button role="menuitem" onClick={signOut}><Icon name="logout" />Sign out</button></div>}
          </div>
        </header>
        <main className="x-content"><div key={loc.pathname} className="x-route"><Outlet /></div></main>
      </div>
    </>
  );
}
