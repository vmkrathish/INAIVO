import { useCallback, useEffect, useState } from "react";
import { Navigate, Route, Routes, useLocation } from "react-router-dom";
import { UserOut } from "@inaivo/contracts";
import { api, ApiError, NETWORK_MESSAGE } from "./lib/api.ts";
import { isSessionVerified, markSessionVerified } from "./lib/session.ts";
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

const MIN_SPLASH_MS = 450;

/** Start-up session check. A saved session is verified with /auth/me (refreshing the token if needed). A temporary network failure keeps the saved
 *  session and offers Retry; only a real "no longer valid" answer from the server sends the person to sign in. */
function useSessionCheck(): { state: "checking" | "ok" | "offline" | "none"; retry: () => void } {
  const token = useAuth(s => s.accessToken), setUser = useAuth(s => s.setUser);
  const [state, setState] = useState<"checking" | "ok" | "offline" | "none">(!token ? "none" : isSessionVerified() ? "ok" : "checking");
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (!token) { setState("none"); return; }
    if (isSessionVerified()) { setState("ok"); return; }
    let live = true; const started = Date.now(); setState("checking");
    api("/auth/me", {}, UserOut).then(u => { setUser(u); return true; }).catch((e: unknown) => {
      if (e instanceof ApiError && (e.isNetwork || e.status >= 500 || e.status === 429)) return "offline" as const;
      return e instanceof ApiError && e.status === 403 ? true : false;   // 403 = must change password: the session is fine
    }).then(r => {
      const wait = Math.max(0, MIN_SPLASH_MS - (Date.now() - started));
      setTimeout(() => { if (!live) return; if (r === "offline") setState("offline"); else if (r) { markSessionVerified(); setState("ok"); } else setState("none"); }, wait);
    });
    return () => { live = false; };
  }, [token, attempt, setUser]);
  return { state, retry: useCallback(() => setAttempt(a => a + 1), []) };
}

/** Signed in, and not stuck on a temporary password: otherwise the only place to go is the change-password page. */
function Protected() {
  const user = useAuth(s => s.user), loc = useLocation(), { state, retry } = useSessionCheck();
  if (state === "checking") return <Splash message="Checking your session" />;
  if (state === "offline") return (
    <div className="x-splash"><div className="x-splash-lockup"><img src="/brand/inaivo-logo-128.png" alt="INAIVO" width={72} height={72} /><div className="x-splash-name">INAIVO</div></div>
      <div className="x-splash-offline" role="alert"><p>{NETWORK_MESSAGE}</p><Button onClick={retry} icon="refresh">Retry</Button></div></div>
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
        <Route path="approvals" element={<ApprovalsPage />} />
        <Route path="agency" element={<AgencyPage />} />
        <Route path="change-password" element={<ChangePasswordPage />} />
        <Route path="settings/profile" element={<Navigate to="/agency" replace />} />
      </Route>
      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
  );
}
