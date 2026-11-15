import { useCallback, useEffect, useState } from "react";
import { Navigate, Route, Routes, useLocation } from "react-router-dom";
import { NETWORK_MESSAGE } from "./lib/api.ts";
import { checkSession, isSessionVerified } from "./lib/session.ts";
import { Splash } from "./components/BrandLoader.tsx";
import { Button } from "./components/ui.tsx";
import { ForgotPasswordPage } from "./features/auth/ForgotPasswordPage.tsx";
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
import { UserDetailPage } from "./features/users/UserDetailPage.tsx";
import { UserFormPage } from "./features/users/UserFormPage.tsx";
import { ApprovalsPage } from "./features/approvals/ApprovalsPage.tsx";
import { AgencyPage } from "./features/agency/AgencyPage.tsx";
import { GodownStockPage } from "./features/inventory/GodownStockPage.tsx";
import { StockInwardPage } from "./features/inventory/StockInwardPage.tsx";
import { VehiclesPage } from "./features/inventory/VehiclesPage.tsx";
import { MovementsPage } from "./features/inventory/MovementsPage.tsx";
import { AdjustmentsPage } from "./features/inventory/AdjustmentsPage.tsx";
import { ReportsPage } from "./features/inventory/ReportsPage.tsx";
import { MyStockPage } from "./features/inventory/MyStockPage.tsx";
import { MyProfilePage } from "./features/auth/MyProfilePage.tsx";

const MIN_SPLASH_MS = 450;

/** Start-up session check. A saved session is verified with /auth/me (refreshing the token if needed) by one shared, time-limited check (lib/session.ts).
 *  A temporary network failure or timeout keeps the saved session and offers Retry; only a real "no longer valid" answer clears it and sends the person to sign in. */
function useSessionCheck(): { state: "checking" | "ok" | "offline" | "none"; message: string; retry: () => void } {
  const token = useAuth(s => s.accessToken);
  const [state, setState] = useState<"checking" | "ok" | "offline" | "none">(!token ? "none" : isSessionVerified() ? "ok" : "checking");
  const [message, setMessage] = useState(NETWORK_MESSAGE);
  const [attempt, setAttempt] = useState(0);
  const retry = useCallback(() => setAttempt(a => a + 1), []);
  useEffect(() => {
    if (!token) { setState("none"); return; }
    if (isSessionVerified()) { setState("ok"); return; }
    let live = true; const started = Date.now(); setState("checking");
    checkSession().catch(() => ({ status: "offline", message: NETWORK_MESSAGE }) as const).then(r => {
      const wait = Math.max(0, MIN_SPLASH_MS - (Date.now() - started));
      setTimeout(() => {
        if (!live) return;
        if (r.status === "offline") { setMessage(r.message); setState("offline"); } else setState(r.status === "ok" ? "ok" : "none");
      }, wait);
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
  if (state === "checking") return <Splash message="Checking your session" />;
  if (state === "offline") return (
    <div className="x-splash"><div className="x-splash-lockup"><img src="/brand/inaivo-logo-128.png" alt="INAIVO" width={72} height={72} /><div className="x-splash-name">INAIVO</div></div>
      <div className="x-splash-offline" role="alert"><p>{message}</p><Button onClick={retry} icon="refresh">Retry</Button>
        <button className="x-btn ghost sm" style={{ color: "#8fb095" }} onClick={() => useAuth.getState().clear()}>Sign in again</button></div></div>
  );
  if (state === "none" || !user) return <Navigate to="/sign-in" replace />;
  if (user.mustChangePassword && loc.pathname !== "/change-password") return <Navigate to="/change-password" replace />;
  return user.mustChangePassword ? <ChangePasswordPage forced /> : <Layout />;
}

export function App() {
  return (
    <Routes>
      <Route path="/sign-in" element={<SignInPage />} />
      <Route path="/forgot-password" element={<ForgotPasswordPage />} />
      <Route element={<Protected />}>
        <Route index element={<DashboardPage />} />
        <Route path="products" element={<ProductsPage />} />
        <Route path="products/new" element={<ProductFormPage />} />
        <Route path="products/:id" element={<ProductDetailPage />} />
        <Route path="products/:id/edit" element={<ProductFormPage />} />
        <Route path="categories" element={<MastersPage kind="categories" />} />
        <Route path="brands" element={<MastersPage kind="brands" />} />
        <Route path="manufacturers" element={<MastersPage kind="manufacturers" />} />
        <Route path="pricing" element={<PricingPage />} />
        <Route path="users" element={<UsersPage />} />
        <Route path="office-staff" element={<UsersPage role="OFFICE_STAFF" />} />
        <Route path="salesmen" element={<UsersPage role="SALESMAN" />} />
        <Route path="customers" element={<UsersPage role="CUSTOMER" />} />
        <Route path="users/new" element={<UserFormPage />} />
        <Route path="users/:id" element={<UserDetailPage />} />
        <Route path="users/:id/edit" element={<UserFormPage />} />
        <Route path="inventory/stock" element={<GodownStockPage />} />
        <Route path="inventory/inwards" element={<StockInwardPage />} />
        <Route path="inventory/vehicles" element={<VehiclesPage />} />
        <Route path="inventory/movements" element={<MovementsPage />} />
        <Route path="inventory/adjustments" element={<AdjustmentsPage />} />
        <Route path="inventory/reports" element={<ReportsPage />} />
        <Route path="my-stock" element={<MyStockPage />} />
        <Route path="approvals" element={<ApprovalsPage />} />
        <Route path="agency" element={<AgencyPage />} />
        <Route path="my-profile" element={<MyProfilePage />} />
        <Route path="change-password" element={<ChangePasswordPage />} />
        <Route path="settings/profile" element={<Navigate to="/agency" replace />} />
      </Route>
      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
  );
}
