import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { UserDetailPage } from "../features/users/UserDetailPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

vi.mock("../components/map/ShopLocationMap.tsx", () => ({ default: () => <div data-testid="shop-map" /> }));

const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
const UID = "33333333-3333-4333-8333-333333333333", ME = "00000000-0000-4000-8000-000000000001";
type Role = "ADMIN" | "OFFICE_STAFF" | "SALESMAN" | "CUSTOMER";
const viewer = (role: Role, permissions: string[], id = ME) => ({ id, fullName: "Viewer", email: null, phone: "9000000000", role, mustChangePassword: false, permissions });
const ADMIN = viewer("ADMIN", ["user:read", "user:update", "user:create:staff"]);
const OFFICE = viewer("OFFICE_STAFF", ["user:read", "user:update:customer"]);
const READER = viewer("OFFICE_STAFF", ["user:read"]);
const base = { id: UID, fullName: "Person One", phone: "9876543210", email: null, status: "ACTIVE", lastLoginAt: null, createdAt: "2026-01-01T00:00:00Z", mustChangePassword: false, passwordChangedAt: null, shopName: null, routeName: null, avatarFileId: null };
const staff = (role: Role, over: Record<string, unknown> = {}) => ({ ...base, role, customer: null, salesman: null, ...over });
const customer = (over: Record<string, unknown> = {}, c: Record<string, unknown> = {}) => ({ ...base, role: "CUSTOMER", shopName: "Corner Shop", salesman: null, customer: { shopName: "Corner Shop", ownerName: "Owner O", gstin: null, address: "1 Lane", city: "Town", postalCode: "600001", phone: "9000000002", routeId: null, routeName: null, creditLimit: "25000.00", status: "ACTIVE", latitude: null, longitude: null, ...c }, ...over });
let detail: Record<string, unknown>;
let history: unknown = { items: [] };

beforeEach(() => {
  cleanup(); localStorage.clear(); useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: ADMIN });
  vi.spyOn(globalThis, "fetch").mockImplementation(async url => {
    const path = new URL(String(url), "http://x").pathname.replace("/api/v1", "");
    if (path === `/users/${UID}`) return json(detail);
    if (path === "/users/" + UID + "/history") return json(history);
    if (path.endsWith("/discount-policy")) return json({ type: "NONE", value: "0" });
    return json({ code: "NOT_FOUND", message: "x" }, 404);
  });
});
afterEach(() => vi.restoreAllMocks());

const show = (who: ReturnType<typeof viewer>, d: Record<string, unknown>) => {
  useAuth.setState({ user: who }); detail = d;
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[`/users/${UID}`]}><Routes><Route path="/users/:id" element={<UserDetailPage />} /><Route path="*" element={<div>elsewhere</div>} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
  return screen.findByTestId("user-header");
};

const ITEMS = { items: [
  { id: "h2", action: "user.updated", label: "Details changed", createdAt: "2026-02-02T10:00:00Z", actorName: "Asha Admin", fields: ["fullName", "status"] },
  { id: "h1", action: "user.created", label: "Account created", createdAt: "2026-01-01T10:00:00Z", actorName: "Asha Admin", fields: [] },
] };

describe("account history on User Details", () => {
  it("shows who did what, with field names only", async () => {
    history = ITEMS;
    await show(ADMIN, staff("OFFICE_STAFF"));
    const card = within(await screen.findByTestId("account-history"));
    expect(await card.findByText("Account created")).toBeTruthy();
    expect(card.getByText(/Details changed/).parentElement!.textContent).toContain("name, status");
    expect(card.getAllByText(/Asha Admin/).length).toBe(2);
  });
  it("says so when nothing is recorded", async () => {
    history = { items: [] };
    await show(ADMIN, staff("OFFICE_STAFF"));
    expect(await within(await screen.findByTestId("account-history")).findByText("No recorded changes yet.")).toBeTruthy();
  });
  it("is not offered to anyone who cannot create staff", async () => {
    history = ITEMS;
    await show(OFFICE, staff("SALESMAN"));
    expect(screen.queryByTestId("account-history")).toBeNull();
  });
});
