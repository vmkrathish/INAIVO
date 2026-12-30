import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { DashboardPage } from "../features/dashboard/DashboardPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const asAdmin = () => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: "00000000-0000-4000-8000-000000000002", fullName: "Test Admin", email: null, phone: "9865882977", role: "ADMIN", permissions: ["dashboard:read", "product:approve", "product:write", "inventory:read"], mustChangePassword: false } as never });

const dash = (products: Record<string, number>, sales: Record<string, unknown>) => ({
  products: { total: 57, approved: 51, pending: 0, inactive: 6, rejected: 0, ...products }, people: { customers: 12, officeStaff: 3, salesmen: 2, admins: 3 },
  stock: { godownPieces: 0, godownCases: 0, godownLoosePieces: 0, lowStockThresholdCases: 2, lowStockCount: 0, lowStock: [], byCategory: [] },
  approvals: { products: 0, prices: 0, changeRequests: 0, stockInwards: 0, total: 0 },
  sales: { hasData: true, orders: 1, payments: 0, invoicedTotal: "1090.00", collectedTotal: "0.00", ...sales }, bestSellers: [], recentActivity: [],
});

const mount = (d: unknown) => {
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input) => String(input).includes("/notifications") ? json({ unread: 0, items: [] }) : String(input).includes("/dashboard") ? json(d) : json({ pending: 0 }));
  asAdmin();
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><DashboardPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
};

beforeEach(() => cleanup());
afterEach(() => vi.restoreAllMocks());

describe("Dashboard labels say exactly what they count", () => {
  it("labels the invoice figure as issued invoices and shows drafts separately as not counted", async () => {
    mount(dash({}, { draftCount: 2, draftTotal: "1839.00" }));
    fireEvent.click(await screen.findByRole("button", { name: "Overall" }));
    expect(await screen.findByText("Invoiced (issued invoices)")).toBeTruthy();
    expect(screen.queryByText("Invoiced")).toBeNull();
    expect(screen.getByTestId("draft-note").textContent).toContain("Not counted: 2 draft invoices");
    expect(screen.getByTestId("draft-note").textContent).toContain("1,839");
  });

  it("shows no draft note when there are no drafts", async () => {
    mount(dash({}, { draftCount: 0, draftTotal: "0.00" }));
    fireEvent.click(await screen.findByRole("button", { name: "Overall" }));
    await screen.findByText("Invoiced (issued invoices)");
    expect(screen.queryByTestId("draft-note")).toBeNull();
  });

  it("separates all, approved and inactive products", async () => {
    mount(dash({}, {}));
    expect(await screen.findByText("All products")).toBeTruthy();
    expect(screen.getByText("51 approved · 6 inactive · 0 pending · 0 rejected")).toBeTruthy();
    expect(screen.getByText("Approved products")).toBeTruthy();
    expect(screen.queryByText("Active products")).toBeNull();
  });
});
