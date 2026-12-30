import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { DashboardPage } from "../features/dashboard/DashboardPage.tsx";

import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const ID = "00000000-0000-4000-8000-000000000002";
const ADMIN = ["dashboard:read", "audit:read", "order:create", "invoice:manage", "invoice:read", "order:read", "user:read:customer", "user:create:staff", "user:create:customer", "product:write", "product:approve", "request:review", "inventory:read", "inventory:write"];
const OFFICE = ["dashboard:read", "user:read:customer", "user:create:customer", "order:create", "invoice:manage", "invoice:read", "order:read", "request:review", "inventory:read", "inventory:write", "product:write"];
const SALES = ["stock:mine", "user:read:customer", "order:read", "request:customer:create", "sale:create", "invoice:read", "closing:read"];
const as = (role: "ADMIN" | "OFFICE_STAFF" | "SALESMAN", permissions: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: ID, fullName: "Test Person", email: null, phone: "9865882977", role, permissions, mustChangePassword: false } as never });

const dash = (o: { empty?: boolean; best?: [string, number][]; activity?: boolean } = {}) => ({
  products: { total: 55, approved: 51, pending: 2, inactive: 1, rejected: 1 }, people: { customers: 90, officeStaff: 3, salesmen: 2, admins: 1 },
  stock: { godownPieces: o.empty ? 0 : 1272003, godownCases: 57398, godownLoosePieces: 111, lowStockThresholdCases: 5, lowStockCount: 0, lowStock: [],
    byCategory: o.empty ? [] : [{ name: "Packaged Drinking Water", pieces: 612000 }, { name: "Dairy, Lassi and Flavoured Milk Beverages (Chilled) in returnable packs", pieces: 7353 }] },
  approvals: { products: 2, prices: 1, changeRequests: 0, stockInwards: 0, total: 3 },
  sales: o.empty ? { hasData: false, orders: 0, payments: 0, invoicedTotal: "0.00", collectedTotal: "0.00" } : { hasData: true, orders: 1, payments: 3, invoicedTotal: "13994.00", draftTotal: "4200.00", draftCount: 4, collectedTotal: "8500.00" },
  bestSellers: (o.best ?? (o.empty ? [] : [["Bisleri 1L", 96], ["Bisleri 10L", 4]])).map(([name, pieces], i) => ({ productId: `00000000-0000-4000-8000-0000000003${i}0`, productCode: `C${i}`, name, pieces })),
  recentActivity: o.activity === false ? null : [{ at: "2026-12-15T07:52:00Z", actor: "Rathish", text: "added a product" }, { at: "2026-12-15T07:30:00Z", actor: "Rathish", text: "rejected a price" }],
});
const R1 = "00000000-0000-4000-8000-0000000000a1", R2 = "00000000-0000-4000-8000-0000000000a2";
const signedIn = as;
const calls: string[] = [];
const mount = (data: unknown) => {
  calls.length = 0;
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input) => {
    const u = String(input); calls.push(u);
    if (u.includes("/notifications")) return json({ unread: 0, items: [] });
    if (u.includes("/sales/dashboard")) return json({ vehicle: null, today: { sales: 4, pieces: 312 }, stock: { pieces: 0, products: 0 }, closing: null, pendingLoads: 1, recent: [] });
    if (u.includes("/routes")) return json([{ id: R1, name: "Salem road", active: true, stopCount: 0, customerCount: 1, salesmanNames: [] }, { id: R2, name: "Old route", active: false, stopCount: 0, customerCount: 0, salesmanNames: [] }]);
    if (u.includes("/dashboard?routeId=")) return json({ ...(data as object), route: { id: R1, name: "Salem road" }, people: { customers: 7, officeStaff: 3, salesmen: 2, admins: 1 } });
    if (u.endsWith("/dashboard")) return json(data);
    if (u.includes("/requests/counts")) return json({ customerRequestsPending: 1 });
    if (u.includes("/customers")) return json({ items: [], total: 90, limit: 1, offset: 0, summary: { activeCustomers: 90, allCustomers: 90, totalOutstanding: "5494.00", totalCredit: "0.00", customersWithDues: 2 } });
    if (u.includes("/inventory/my-stock")) return json({ vehicle: { id: ID, vehicleName: "Tata Ace", registrationNumber: "TN 30 AB 1234", locationId: ID }, items: [], summary: { products: 0, outOfStock: 0, low: 0, totalPieces: 0 }, recent: [], flow: [] });
    if (u.includes("/inventory/stock")) return json({ items: [], total: 0, summary: { products: 1, outOfStock: 3, low: 7, totalPieces: 500, totalCases: 20, totalLoosePieces: 5 }, categories: [] });
    if (u.includes("/inventory/inwards")) return json({ items: [], total: 2 });
    return json({ pending: 0, items: [], total: 0 });
  });
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><DashboardPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
};
beforeEach(() => cleanup());
afterEach(() => vi.restoreAllMocks());

describe("administrator dashboard: route filter", () => {
  it("offers active routes only; choosing one asks for that route's totals and says what is route-scoped", async () => {
    signedIn("ADMIN", ADMIN); mount(dash());
    const sel = await screen.findByLabelText("Dashboard route");
    expect(Array.from(sel.querySelectorAll("option")).map(o => o.textContent)).toEqual(["All routes", "Salem road"]);
    expect(screen.queryByText(/Stock and approvals are company-wide/)).toBeNull();
    fireEvent.click(await screen.findByRole("button", { name: "Overall" }));
    fireEvent.change(sel, { target: { value: R1 } });
    await waitFor(() => expect(calls.some(c => c.includes("/dashboard?routeId=" + R1))).toBe(true));
    expect(await screen.findByText(/Stock and approvals are company-wide/)).toBeTruthy();
    expect((await screen.findAllByText(/for shops on Salem road/)).length).toBe(2);   // the section subtitle and the scope note
    expect(screen.queryByText("Outstanding balances")).toBeNull();
    fireEvent.change(sel, { target: { value: "" } });
    expect(await screen.findByText("Outstanding balances")).toBeTruthy();
  });
});
