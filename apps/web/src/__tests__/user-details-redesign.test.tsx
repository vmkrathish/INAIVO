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
const ADMIN = viewer("ADMIN", ["user:read", "user:update", "user:update:customer", "user:reset-password"]);
const OFFICE = viewer("OFFICE_STAFF", ["user:read", "user:update:customer"]);
const READER = viewer("OFFICE_STAFF", ["user:read"]);
const base = { id: UID, fullName: "Person One", phone: "9876543210", email: null, status: "ACTIVE", lastLoginAt: null, createdAt: "2026-01-01T00:00:00Z", mustChangePassword: false, passwordChangedAt: null, shopName: null, routeName: null, avatarFileId: null };
const staff = (role: Role, over: Record<string, unknown> = {}) => ({ ...base, role, customer: null, salesman: null, ...over });
const customer = (over: Record<string, unknown> = {}, c: Record<string, unknown> = {}) => ({ ...base, role: "CUSTOMER", shopName: "Corner Shop", salesman: null, customer: { shopName: "Corner Shop", ownerName: "Owner O", gstin: null, address: "1 Lane", city: "Town", postalCode: "600001", phone: "9000000002", routeId: null, routeName: null, creditLimit: "25000.00", status: "ACTIVE", latitude: null, longitude: null, ...c }, ...over });
let detail: Record<string, unknown>;

beforeEach(() => {
  cleanup(); localStorage.clear(); useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: ADMIN });
  vi.spyOn(globalThis, "fetch").mockImplementation(async url => {
    const path = new URL(String(url), "http://x").pathname.replace("/api/v1", "");
    if (path === `/users/${UID}`) return json(detail);
    if (path.endsWith("/discount-policy")) return json({ type: "NONE", value: "0" });
    if (path === "/customers") return json({ items: [{ id: "other-shop", shopName: "Corner Shop" }, { id: "this-shop", shopName: "Corner Shop" }] });
    if (path === "/customers/other-shop") return json({ userId: "someone-else", customerCode: "CUS-100000000001" });
    if (path === "/customers/this-shop") return json({ userId: UID, customerCode: "CUS-100000000002" });
    return json({ code: "NOT_FOUND", message: "x" }, 404);
  });
});
afterEach(() => vi.restoreAllMocks());

const show = (who: ReturnType<typeof viewer>, d: Record<string, unknown>) => {
  useAuth.setState({ user: who }); detail = d;
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[`/users/${UID}`]}><Routes><Route path="/users/:id" element={<UserDetailPage />} /><Route path="*" element={<div>elsewhere</div>} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
  return screen.findByTestId("user-header");
};
const actions = () => within(screen.getByTestId("user-actions"));

describe("user details redesign", () => {
  it("customer: header with role and status, account and shop groups, and fallbacks instead of blanks", async () => {
    await show(ADMIN, customer());
    expect(screen.getByTestId("user-role").textContent).toBe("Customer");
    const acc = within(screen.getByTestId("account-info")), shop = within(screen.getByTestId("shop-info"));
    expect(acc.getByText("Person One")).toBeTruthy(); expect(acc.getByText("Not provided")).toBeTruthy();   // no email
    expect(acc.getByText("Never")).toBeTruthy();
    expect(shop.getByText("Owner O")).toBeTruthy(); expect(shop.getByText("Not provided")).toBeTruthy();     // no GSTIN
    expect(shop.getByText("Not assigned")).toBeTruthy(); expect(shop.getByText("1 Lane, Town 600001")).toBeTruthy();
    expect(screen.getByTestId("shop-info").className).toMatch(/t-purple/); expect(screen.getByTestId("account-info").className).toMatch(/t-blue/);
  });

  it("a customer shows Customer ID (their own shop code, even when two shops share a name); staff keep User ID", async () => {
    await show(ADMIN, customer());
    const acc = within(screen.getByTestId("account-info"));
    expect(await acc.findByText("CUS-100000000002")).toBeTruthy();
    expect(acc.getByText("Customer ID")).toBeTruthy(); expect(acc.queryByText("User ID")).toBeNull(); expect(acc.queryByText(UID)).toBeNull();
    cleanup();
    await show(ADMIN, staff("OFFICE_STAFF"));
    expect(screen.getByText("User ID")).toBeTruthy(); expect(screen.queryByText("Customer ID")).toBeNull();
  });

  for (const role of ["ADMIN", "OFFICE_STAFF", "SALESMAN"] as const) {
    it(`${role} profile shows no shop information and invents nothing`, async () => {
      await show(ADMIN, staff(role, role === "SALESMAN" ? { salesman: { routeMode: "NONE", activeRouteCount: null, routeId: null, routeName: null, vehicleId: null, vehicleRegistration: null, vehicleName: null } } : {}));
      expect(screen.queryByTestId("shop-info")).toBeNull(); expect(screen.queryByText("Shop location")).toBeNull(); expect(screen.queryByTestId("discount-policy")).toBeNull();
      expect(screen.getByTestId("account-info")).toBeTruthy();
      if (role === "SALESMAN") expect(screen.getByTestId("assignments").textContent).toMatch(/No route assigned/);   // routeMode NONE: nothing is invented
    });
  }

  const sales = (salesman: Record<string, unknown>) => staff("SALESMAN", { salesman: { routeMode: "NONE", activeRouteCount: null, routeId: null, routeName: null, vehicleId: null, vehicleRegistration: null, vehicleName: null, ...salesman } });
  it("route access ALL shows All Routes and how many routes that covers today", async () => {
    await show(ADMIN, sales({ routeMode: "ALL", activeRouteCount: 3 }));
    expect(screen.getByTestId("assignments").textContent).toMatch(/All Routes.*3 now/);
  });
  it("route access SPECIFIC shows that one route as the limit, never All Routes", async () => {
    await show(ADMIN, sales({ routeMode: "SPECIFIC", routeId: "00000000-0000-4000-8000-0000000000a1", routeName: "Route A" }));
    expect(screen.getByTestId("assignments").textContent).toMatch(/Specific route.*Route A.*only/); expect(screen.getByTestId("assignments").textContent).not.toMatch(/All Routes/);
  });
  it("a salesman with no route assigned says so, never All Routes", async () => {
    await show(ADMIN, sales({}));
    expect(screen.getByTestId("assignments").textContent).toMatch(/No route assigned/); expect(screen.getByTestId("assignments").textContent).not.toMatch(/All Routes/);
  });
  it("an empty Owner or GSTIN reads Not provided instead of a blank cell", async () => {
    await show(ADMIN, customer({}, { ownerName: "", gstin: "" }));
    const shop = within(screen.getByTestId("shop-info"));
    expect(shop.getAllByText("Not provided").length).toBeGreaterThanOrEqual(2);
  });
  it("click-to-call: a valid number is a tel: link labelled Call <number>; the displayed number is unchanged", async () => {
    await show(ADMIN, customer({ phone: "+91 98765 43210" }));
    const a = within(screen.getByTestId("account-info")).getByRole("link", { name: "Call +91 98765 43210" }) as HTMLAnchorElement;
    expect(a.getAttribute("href")).toBe("tel:+919876543210"); expect(a.textContent).toBe("+91 98765 43210"); expect(a.querySelector("svg")).not.toBeNull();
  });
  it("click-to-call: plain 10 digits keep no plus; invalid and missing numbers stay plain text", async () => {
    await show(ADMIN, customer());
    expect(within(screen.getByTestId("account-info")).getByRole("link", { name: "Call 9876543210" }).getAttribute("href")).toBe("tel:9876543210");
    cleanup(); await show(ADMIN, customer({ phone: "call me later" }));
    expect(within(screen.getByTestId("account-info")).queryByRole("link", { name: /Call/ })).toBeNull();
    expect(within(screen.getByTestId("account-info")).getByText("call me later")).toBeTruthy();
    cleanup(); await show(ADMIN, customer({ phone: "" }));
    expect(within(screen.getByTestId("account-info")).queryByRole("link", { name: /Call/ })).toBeNull();
    expect(within(screen.getByTestId("account-info")).getAllByText("Not recorded").length).toBeGreaterThan(0);
  });
  it("the call link is keyboard reachable and never auto-dials", async () => {
    await show(ADMIN, customer());
    const a = screen.getByRole("link", { name: /Call 9876543210/ }); a.focus(); expect(document.activeElement).toBe(a); expect(a.className).toMatch(/x-tel/);
  });

  it("admin sees Edit, Reset password and Deactivate for another person", async () => {
    await show(ADMIN, customer());
    expect(actions().getByRole("link", { name: /Edit/ })).toBeTruthy(); expect(actions().getByRole("button", { name: /Reset password/ })).toBeTruthy(); expect(actions().getByRole("button", { name: "Deactivate" })).toBeTruthy();
  });
  it("office staff may edit a customer but not reset passwords; a read-only user sees no actions", async () => {
    await show(OFFICE, customer());
    expect(actions().getByRole("link", { name: /Edit/ })).toBeTruthy(); expect(actions().queryByRole("button", { name: /Reset password/ })).toBeNull();
    cleanup(); await show(OFFICE, staff("SALESMAN"));
    expect(actions().queryByRole("link", { name: /Edit/ })).toBeNull();
    cleanup(); await show(READER, customer());
    expect(actions().queryByRole("link", { name: /Edit/ })).toBeNull(); expect(actions().queryByRole("button", { name: /Reset|Deactivate|Activate/ })).toBeNull();
  });
  it("you cannot reset or deactivate yourself", async () => {
    await show(ADMIN, staff("ADMIN", { id: ME }));
    expect(actions().queryByRole("button", { name: /Reset password|Deactivate/ })).toBeNull(); expect(actions().getByRole("link", { name: /Edit/ })).toBeTruthy();
  });
  it("Reset password still opens the dialog and an inactive account shows the warning and Activate", async () => {
    await show(ADMIN, customer({ status: "INACTIVE" }));
    expect(screen.getByTestId("inactive-banner").textContent).toMatch(/cannot sign in/); expect(actions().getByRole("button", { name: "Activate" })).toBeTruthy();
    fireEvent.click(actions().getByRole("button", { name: /Reset password/ }));
    await waitFor(() => expect(screen.getByRole("dialog", { name: /Reset password for Person One/ })).toBeTruthy());
  });
});
