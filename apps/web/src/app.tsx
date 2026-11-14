import { useEffect } from "react";
import { Navigate, Route, Routes, useLocation } from "react-router-dom";
import { UserOut } from "@inaivo/contracts";
import { api } from "./lib/api.ts";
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

/** Signed in, and not stuck on a temporary password: otherwise the only place to go is the change-password page. */
function Protected() {
  const token = useAuth(s => s.accessToken), user = useAuth(s => s.user), setUser = useAuth(s => s.setUser), loc = useLocation();
  useEffect(() => { if (token) api("/auth/me", {}, UserOut).then(setUser).catch(() => { /* a 401 already cleared the session */ }); }, [token, setUser]);
  if (!token || !user) return <Navigate to="/sign-in" replace />;
  if (user.mustChangePassword && loc.pathname !== "/change-password") return <Navigate to="/change-password" replace />;
  return user.mustChangePassword ? <ChangePasswordPage forced /> : <Layout />;
}

export function App() {
  return (
    <Routes>
      <Route path="/sign-in" element={<SignInPage />} />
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
