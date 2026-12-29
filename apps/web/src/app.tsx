import { useCallback, useEffect, useRef, useState } from "react";
import { Navigate, Route, Routes, useLocation } from "react-router-dom";
import { NETWORK_MESSAGE } from "./lib/api.ts";
import { checkSession, isSessionVerified, startup } from "./lib/session.ts";
import { Splash } from "./components/BrandLoader.tsx";
import { Button } from "./components/ui.tsx";
import { PasswordResetRequestPage } from "./features/auth/PasswordResetRequestPage.tsx";
import { ResetPasswordPage } from "./features/auth/ResetPasswordPage.tsx";
import { PrivacyPolicyPage } from "./features/legal/PrivacyPolicyPage.tsx";
import { TermsPage } from "./features/legal/TermsPage.tsx";
import { PasswordResetRequestsPage } from "./features/auth/PasswordResetRequestsPage.tsx";
import { useAuth } from "./lib/auth-store.ts";
import { Layout } from "./features/layout/Layout.tsx";
import { SignInPage } from "./features/auth/SignInPage.tsx";
import { ChangePasswordPage } from "./features/auth/ChangePasswordPage.tsx";
import { DashboardPage } from "./features/dashboard/DashboardPage.tsx";
import { ProductsPage } from "./features/catalogue/ProductsPage.tsx";
import { ProductDetailPage } from "./features/catalogue/ProductDetailPage.tsx";
import { ProductFormPage } from "./features/catalogue/ProductFormPage.tsx";
import { MastersPage } from "./features/catalogue/MastersPage.tsx";
import { PricingPage } from "./features/catalogue/PricingPage.tsx";
import { UsersPage } from "./features/users/UsersPage.tsx";
import { CustomersPage } from "./features/customers/CustomersPage.tsx";
import { CustomerDetailPage } from "./features/customers/CustomerDetailPage.tsx";
import { UserDetailPage } from "./features/users/UserDetailPage.tsx";
import { UserFormPage } from "./features/users/UserFormPage.tsx";
import { ApprovalsPage } from "./features/approvals/ApprovalsPage.tsx";
import { AgencyPage } from "./features/agency/AgencyPage.tsx";
import { GodownStockPage } from "./features/inventory/GodownStockPage.tsx";
import { StockInwardPage } from "./features/inventory/StockInwardPage.tsx";
import { VehiclesPage } from "./features/inventory/VehiclesPage.tsx";
import { VehicleHistoryPage } from "./features/inventory/VehicleHistoryPage.tsx";
import { PaymentsPage } from "./features/payments/PaymentsPage.tsx";
import { PaymentDetailPage } from "./features/payments/PaymentDetailPage.tsx";
import { PAYMENTS_PAUSED } from "./lib/features.ts";
import { DeliveriesPage } from "./features/deliveries/DeliveriesPage.tsx";
import { SettingsPage } from "./features/settings/SettingsPage.tsx";
import { DeliveryDetailPage } from "./features/deliveries/DeliveryDetailPage.tsx";
import { DispatchPage } from "./features/dispatch/DispatchPage.tsx";
import { DispatchesPage } from "./features/dispatch/DispatchesPage.tsx";
import { DispatchDetailPage } from "./features/dispatch/DispatchDetailPage.tsx";
import { MovementsPage } from "./features/inventory/MovementsPage.tsx";
import { AdjustmentsPage } from "./features/inventory/AdjustmentsPage.tsx";
import { ReportsPage } from "./features/inventory/ReportsPage.tsx";
import { MyStockPage } from "./features/inventory/MyStockPage.tsx";
import { CreateBillPage } from "./features/orders/CreateBillPage.tsx";
import { ShopPage } from "./features/orders/ShopPage.tsx";
import { OrdersPage, OrderDetailPage } from "./features/orders/OrdersPage.tsx";
import { DiscountRequestsPage } from "./features/orders/DiscountRequestsPage.tsx";
import { SalePage } from "./features/orders/SalePage.tsx";
import { CustomerRequestsPage, CustomerRequestDetailPage } from "./features/requests/CustomerRequests.tsx";
import { CustomerRequestFormPage } from "./features/requests/CustomerRequestForm.tsx";
import { ProductMasterPage } from "./features/catalogue/ProductMasterPage.tsx";
import { useCan } from "./lib/permissions.ts";
import { EmptyState, Card, LinkButton } from "./components/ui.tsx";
import { ReturnsPage } from "./features/orders/ReturnsPage.tsx";
import { ClosingPage } from "./features/orders/ClosingPage.tsx";
import { InvoicesPage } from "./features/invoices/InvoicesPage.tsx";
import { InvoiceDetailPage } from "./features/invoices/InvoiceDetailPage.tsx";
import { InvoiceEditorPage } from "./features/invoices/InvoiceEditorPage.tsx";
import { EditOrderPage } from "./features/orders/EditOrderPage.tsx";
import { RoutesPage } from "./features/routes/RoutesPage.tsx";
import { MyProfilePage } from "./features/auth/MyProfilePage.tsx";

/** A direct URL to a screen the role may not use. The server refuses the data anyway (403/404); this keeps the person on a clear page instead of an empty shell. */
export function Guard({ anyOf, children }: { anyOf: string[]; children: JSX.Element }) {
  const can = useCan();
  if (anyOf.some(p => can(p))) return children;
  return <Card><EmptyState icon="alert" title="Not available for your role" action={<LinkButton to="/">Go to dashboard</LinkButton>}>You do not have access to this page. If you think you should, ask the administrator.</EmptyState></Card>;
}

function NotSalesman({ children }: { children: JSX.Element }) {
  const role = useAuth(s => s.user?.role);
  return role === "SALESMAN" || role === "CUSTOMER" ? <Guard anyOf={[]}>{children}</Guard> : children;
}
/** The salesman gets his own read-only version of a screen; everyone else the normal one. */
function ByRole({ salesman, children }: { salesman: JSX.Element; children: JSX.Element }) {
  return useAuth(s => s.user?.role) === "SALESMAN" ? salesman : children;
}

const MIN_SPLASH_MS = 450;

/** Start-up session check. A saved session is verified with /auth/me (refreshing the token if needed) by one shared, time-limited check (lib/session.ts).
 *  A temporary network failure or timeout keeps the saved session and offers Retry; only a real "no longer valid" answer clears it and sends the person to sign in. */
function useSessionCheck(): { state: "checking" | "ok" | "offline" | "none"; message: string; retry: () => void } {
  const token = useAuth(s => s.accessToken);
  const [state, setState] = useState<"checking" | "ok" | "offline" | "none">(!token ? "none" : isSessionVerified() || useAuth.getState().user ? "ok" : "checking");
  const [message, setMessage] = useState(NETWORK_MESSAGE);
  const [attempt, setAttempt] = useState(0);
  const retry = useCallback(() => setAttempt(a => a + 1), []);
  const holding = useRef(false), mounted = useRef(true);   // holding: a saved session is being judged and the opening may still be playing, so a cleared token must not jump to sign-in yet
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);
  useEffect(() => {
    if (!token) { setState(holding.current ? "checking" : "none"); return; }
    if (isSessionVerified()) { setState("ok"); return; }
    // Already signed in on this device: open now and ask the server behind it. Only a refusal clears the session, which lands on sign-in.
    if (useAuth.getState().user) { setState("ok"); void checkSession().catch(() => undefined); return; }
    let live = true; const started = Date.now(); setState("checking");
    holding.current = !openingPlayed && startup.openingMs > 0;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const skip = () => { openingPlayed = true; timer && clearTimeout(timer); finish?.(); };
    let finish: (() => void) | null = null;
    checkSession().catch(() => ({ status: "offline", message: NETWORK_MESSAGE }) as const).then(r => {
      // A rejected saved session ends signed out, like a first launch: it gets the same opening hold (skippable), as on the phone. A valid or unreachable one never waits for it.
      const signedOut = r.status !== "ok" && r.status !== "offline", hold = signedOut && holding.current ? startup.openingMs : 0;
      if (!signedOut) holding.current = false;
      const wait = Math.max(0, Math.max(MIN_SPLASH_MS, hold) - (Date.now() - started));
      const done = () => {
        clearTimeout(timer); window.removeEventListener("keydown", skip); window.removeEventListener("pointerdown", skip);
        holding.current = false;
        if (signedOut) openingPlayed = true;
        if (!mounted.current || (!live && !signedOut)) return;
        if (r.status === "offline") { setMessage(r.message); setState("offline"); } else setState(r.status === "ok" ? "ok" : "none");
      };
      finish = done; timer = setTimeout(done, wait);
      if (hold > 0) { window.addEventListener("keydown", skip); window.addEventListener("pointerdown", skip); }
    });
    return () => { live = false; };
  }, [token, attempt]);
  useEffect(() => {   // the connection came back while the Retry screen was showing
    if (state !== "offline") return;
    window.addEventListener("online", retry);
    return () => window.removeEventListener("online", retry);
  }, [state, retry]);
  return { state, message, retry };
}

/** Signed in, and not stuck on a temporary password: otherwise the only place to go is the change-password page. */
function Protected() {
  const user = useAuth(s => s.user), loc = useLocation(), { state, message, retry } = useSessionCheck();
  const [slow, setSlow] = useState(false);   // the hosted server sleeps when idle; say so instead of leaving a silent spinner
  useEffect(() => {
    if (state !== "checking") { setSlow(false); return; }
    const id = setTimeout(() => setSlow(true), 6000);
    return () => clearTimeout(id);
  }, [state]);
  if (state === "checking") return <Splash message={slow ? "Waking the INAIVO server. After a quiet period the first start can take up to a minute" : "Checking your session"} />;
  if (state === "offline") return (
    <div className="x-splash"><div className="x-splash-lockup"><img src="/brand/inaivo-logo-128.png" alt="INAIVO" width={72} height={72} /><div className="x-splash-name">INAIVO</div></div>
      <div className="x-splash-offline" role="alert"><p>{message}</p><Button onClick={retry} icon="refresh">Retry</Button>
        <button className="x-btn ghost sm" style={{ color: "#8fb095" }} onClick={() => useAuth.getState().clear()}>Sign in again</button></div></div>
  );
  if (state === "none" || !user) return <Navigate to="/sign-in" replace />;
  if (user.mustChangePassword && loc.pathname !== "/change-password") return <Navigate to="/change-password" replace />;
  return user.mustChangePassword ? <ChangePasswordPage forced /> : <Layout />;
}

/** Signed-out cold start: play the opening sequence once per page load (startup.openingMs), tap / key / click skips it.
 *  A saved session never waits for it: Protected shows the same screen only while the session check is actually pending. */
let openingPlayed = false;
export function resetOpening() { openingPlayed = false; }
function Opening({ children }: { children: JSX.Element }) {
  const token = useAuth(s => s.accessToken), loc = useLocation();
  const [show, setShow] = useState(() => {
    return !openingPlayed && !token && startup.openingMs > 0 && loc.pathname !== "/reset-password" && loc.pathname !== "/privacy-policy" && loc.pathname !== "/terms-and-conditions";
  });
  useEffect(() => {
    if (!show) return;
    const done = () => { openingPlayed = true; setShow(false); };
    const t = setTimeout(done, startup.openingMs);
    window.addEventListener("keydown", done); window.addEventListener("pointerdown", done);
    return () => { clearTimeout(t); window.removeEventListener("keydown", done); window.removeEventListener("pointerdown", done); };
  }, [show]);
  return show ? <Splash message="Checking your session" /> : children;
}

export function App() {
  return (
    <Opening>
    <Routes>
      <Route path="/sign-in" element={<SignInPage />} />
      <Route path="/request-password-reset" element={<PasswordResetRequestPage />} />
      <Route path="/reset-password" element={<ResetPasswordPage />} />
      <Route path="/privacy-policy" element={<PrivacyPolicyPage />} />
      <Route path="/terms-and-conditions" element={<TermsPage />} />
      <Route element={<Protected />}>
        <Route index element={<DashboardPage />} />
        <Route path="products" element={<ByRole salesman={<ProductMasterPage />}><ProductsPage /></ByRole>} />
        <Route path="products/new" element={<Guard anyOf={["product:write"]}><ProductFormPage /></Guard>} />
        <Route path="products/:id" element={<ByRole salesman={<Navigate to="/products" replace />}><ProductDetailPage /></ByRole>} />
        <Route path="products/:id/edit" element={<Guard anyOf={["product:write"]}><ProductFormPage /></Guard>} />
        <Route path="categories" element={<NotSalesman><MastersPage kind="categories" /></NotSalesman>} />
        <Route path="brands" element={<NotSalesman><MastersPage kind="brands" /></NotSalesman>} />
        <Route path="manufacturers" element={<NotSalesman><MastersPage kind="manufacturers" /></NotSalesman>} />
        <Route path="pricing" element={<Guard anyOf={["product:write"]}><PricingPage /></Guard>} />
        <Route path="users" element={<Guard anyOf={["user:create:staff"]}><UsersPage /></Guard>} />
        <Route path="office-staff" element={<Guard anyOf={["user:create:staff"]}><UsersPage role="OFFICE_STAFF" /></Guard>} />
        <Route path="salesmen" element={<Guard anyOf={["user:create:staff"]}><UsersPage role="SALESMAN" /></Guard>} />
        <Route path="customers" element={<Guard anyOf={["user:read:customer"]}><CustomersPage /></Guard>} />
        <Route path="customers/:id" element={<Guard anyOf={["user:read:customer"]}><CustomerDetailPage /></Guard>} />
        <Route path="users/new" element={<Guard anyOf={["user:create:staff", "user:create:customer"]}><UserFormPage /></Guard>} />
        <Route path="users/:id" element={<Guard anyOf={["user:read:customer"]}><UserDetailPage /></Guard>} />
        <Route path="users/:id/edit" element={<Guard anyOf={["user:update", "user:update:customer"]}><UserFormPage /></Guard>} />
        <Route path="inventory/stock" element={<Guard anyOf={["inventory:read"]}><GodownStockPage /></Guard>} />
        <Route path="inventory/inwards" element={<Guard anyOf={["inventory:read"]}><StockInwardPage /></Guard>} />
        <Route path="inventory/vehicles" element={<Guard anyOf={["inventory:read"]}><VehiclesPage /></Guard>} />
        <Route path="payments" element={PAYMENTS_PAUSED ? <Navigate to="/" replace /> : <Guard anyOf={["payment:read"]}><PaymentsPage /></Guard>} />
        <Route path="payments/:id" element={PAYMENTS_PAUSED ? <Navigate to="/" replace /> : <Guard anyOf={["payment:read"]}><PaymentDetailPage /></Guard>} />
        <Route path="settings" element={<Guard anyOf={["settings:read"]}><SettingsPage /></Guard>} />
        <Route path="deliveries" element={<Guard anyOf={["delivery:read"]}><DeliveriesPage /></Guard>} />
        <Route path="deliveries/:id" element={<Guard anyOf={["delivery:read"]}><DeliveryDetailPage /></Guard>} />
        <Route path="dispatches" element={<Guard anyOf={["dispatch:read"]}><DispatchesPage /></Guard>} />
        <Route path="dispatches/new" element={<Guard anyOf={["dispatch:read"]}><DispatchPage /></Guard>} />
        <Route path="dispatches/:id" element={<Guard anyOf={["dispatch:read"]}><DispatchDetailPage /></Guard>} />
        <Route path="inventory/movements" element={<Guard anyOf={["inventory:read"]}><MovementsPage /></Guard>} />
        <Route path="inventory/adjustments" element={<Guard anyOf={["inventory:read"]}><AdjustmentsPage /></Guard>} />
        <Route path="inventory/reports" element={<Guard anyOf={["inventory:read"]}><ReportsPage /></Guard>} />
        <Route path="create-bill" element={<Guard anyOf={["order:place", "order:create"]}><CreateBillPage /></Guard>} />
        <Route path="shop" element={<Guard anyOf={["order:place"]}><ShopPage /></Guard>} />
        <Route path="orders" element={<Guard anyOf={["order:read"]}><OrdersPage /></Guard>} />
        <Route path="discount-requests" element={<Guard anyOf={["discount:approve"]}><DiscountRequestsPage /></Guard>} />
        <Route path="orders/new" element={<Navigate to="/create-bill" replace />} />
        <Route path="orders/:id/edit" element={<Guard anyOf={["order:manage"]}><EditOrderPage /></Guard>} />
        <Route path="orders/:id" element={<Guard anyOf={["order:read"]}><OrderDetailPage /></Guard>} />
        <Route path="sales" element={<Navigate to="/create-bill" replace />} />
        <Route path="sales/new" element={<Guard anyOf={["sale:direct"]}><SalePage /></Guard>} />   {/* legacy Direct Route Sales: no role holds sale:direct unless the owner switches it on */}
        <Route path="customer-requests" element={<Guard anyOf={["request:customer:create", "request:review"]}><CustomerRequestsPage /></Guard>} />
        <Route path="customer-requests/new" element={<Guard anyOf={["request:customer:create"]}><CustomerRequestFormPage /></Guard>} />
        <Route path="customer-requests/:id/edit" element={<Guard anyOf={["request:customer:create"]}><CustomerRequestFormPage /></Guard>} />
        <Route path="customer-requests/:id" element={<Guard anyOf={["request:customer:create", "request:review"]}><CustomerRequestDetailPage /></Guard>} />
        <Route path="invoices" element={<Guard anyOf={["invoice:read"]}><InvoicesPage /></Guard>} />
        <Route path="invoices/new" element={<Guard anyOf={["invoice:manage"]}><InvoiceEditorPage /></Guard>} />
        <Route path="invoices/:id" element={<Guard anyOf={["invoice:read"]}><InvoiceDetailPage /></Guard>} />
        <Route path="invoices/:id/edit" element={<Guard anyOf={["invoice:manage"]}><InvoiceEditorPage /></Guard>} />
        <Route path="returns" element={<Guard anyOf={["return:read", "return:inspect"]}><ReturnsPage /></Guard>} />
        <Route path="closing" element={<Guard anyOf={["closing:read"]}><ClosingPage /></Guard>} />
        <Route path="vehicles/:id/history" element={<Guard anyOf={["inventory:read", "stock:mine"]}><VehicleHistoryPage /></Guard>} />
        <Route path="my-stock" element={<Guard anyOf={["stock:mine"]}><MyStockPage /></Guard>} />
        <Route path="approvals" element={<Guard anyOf={["product:write"]}><ApprovalsPage /></Guard>} />
        <Route path="password-reset-requests" element={<Guard anyOf={["user:reset-password"]}><PasswordResetRequestsPage /></Guard>} />
        <Route path="agency" element={<Guard anyOf={["agency:write"]}><AgencyPage /></Guard>} />
        <Route path="routes" element={<Guard anyOf={["route:read", "route:manage"]}><RoutesPage /></Guard>} />
        <Route path="my-profile" element={<MyProfilePage />} />
        <Route path="change-password" element={<ChangePasswordPage />} />
        <Route path="settings/profile" element={<Navigate to="/my-profile" replace />} />
      </Route>
      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
    </Opening>
  );
}
