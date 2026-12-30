import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, render, screen, within, fireEvent } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { DashboardPage } from "../features/dashboard/DashboardPage.tsx";
import { RankBars, SplitBar, WarnList, activityKind } from "../features/dashboard/dash-kit.tsx";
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
const calls: string[] = [];
const mount = (data: unknown) => {
  calls.length = 0;
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input) => {
    const u = String(input); calls.push(u);
    if (u.includes("/notifications")) return json({ unread: 0, items: [] });
    if (u.includes("/sales/dashboard")) return json({ vehicle: null, today: { sales: 4, pieces: 312 }, stock: { pieces: 0, products: 0 }, closing: null, pendingLoads: 1, recent: [] });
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

describe("administrator dashboard", () => {
  it("leads with Create Bill, groups the KPIs and reads outstanding from the customer summary", async () => {
    as("ADMIN", ADMIN); mount(dash());
    fireEvent.click(await screen.findByRole("button", { name: "Overall" }));
    expect(await screen.findByRole("link", { name: /Create Bill/ })).toBeTruthy();
    expect(screen.getByRole("link", { name: /Create user/ })).toBeTruthy();
    const hero = screen.getByTestId("dash-hero");
    expect(within(hero).getAllByRole("link").map(a => [a.textContent?.trim(), a.getAttribute("href")])).toEqual([["Create Bill", "/create-bill"], ["Create user", "/users/new"]]);
    expect(screen.queryByRole("link", { name: /View orders/ })).toBeNull();
    expect(within(hero).queryByText(/Add product/)).toBeNull();     // "Add product" is no longer the headline action
    for (const g of ["Products and inventory", "Customers and team", "Waiting for a decision"]) expect(screen.getByRole("region", { name: g })).toBeTruthy();
    expect(await screen.findByText("Outstanding balances")).toBeTruthy();
    expect((await screen.findAllByText("₹5,494.00")).length).toBeGreaterThan(0);
    expect((await screen.findAllByText("Customer requests")).length).toBeGreaterThan(0); expect(screen.queryByText("Bill requests to review")).toBeNull();
    expect(screen.queryByText("Product catalogue")).toBeNull();      // the donut is folded into the product KPI
    expect(screen.getByRole("img", { name: "Products by approval status" })).toBeTruthy();
  });
  it("shows full category names and drafts separately, never counted in the invoiced figure", async () => {
    as("ADMIN", ADMIN); mount(dash());
    fireEvent.click(await screen.findByRole("button", { name: "Overall" }));
    expect(await screen.findByText("Dairy, Lassi and Flavoured Milk Beverages (Chilled) in returnable packs")).toBeTruthy();
    expect(screen.getByTestId("draft-note").textContent).toContain("4 draft invoices");
    expect(screen.getByTestId("godown-cases").textContent).toContain("57,398 Cases");
  });
  it("ranks at most the top five products in the order the server sent them, long names included", async () => {
    as("ADMIN", ADMIN);
    mount(dash({ best: [["Bisleri 1L", 96], ["Bisleri 10L Jar (Refundable Deposit Not Included, Sold Only In Cases Of One)", 40], ["Sprite 200 ml", 22], ["Thums Up", 12], ["Maaza", 4]] }));
    const rows = await screen.findAllByLabelText(/^Rank \d$/);
    expect(rows.map(r => r.textContent)).toEqual(["1", "2", "3", "4", "5"]);
    expect(screen.getByText(/Refundable Deposit Not Included/)).toBeTruthy();
  });
  it("has honest empty states when nothing exists yet", async () => {
    as("ADMIN", ADMIN); mount(dash({ empty: true, activity: false }));
    for (const t of ["No sales recorded yet", "No stock recorded yet", "No sales data yet", "No activity yet"]) expect(await screen.findByText(t)).toBeTruthy();
    expect(screen.queryByTestId("draft-note")).toBeNull();
  });
  it("hides what the permissions do not allow: no activity, no request counts, no customer summary, Orders as the fallback action", async () => {
    as("ADMIN", ["dashboard:read", "order:read"]); mount(dash());
    expect(await screen.findByRole("link", { name: /View orders/ })).toBeTruthy();
    expect(screen.queryByText("Recent activity")).toBeNull(); expect(screen.queryByText("Bill requests to review")).toBeNull(); expect(screen.queryByText("Outstanding balances")).toBeNull();
    expect(calls.some(u => u.includes("/requests/counts") || u.includes("/customers"))).toBe(false);
  });
});

describe("office and salesman dashboards keep their boundaries", () => {
  it("office: task-oriented, no administrator data, no admin endpoints", async () => {
    as("OFFICE_STAFF", OFFICE); mount(dash());
    expect((await screen.findAllByText("Customer requests")).length).toBeGreaterThan(0); expect(screen.queryByText("Bill requests to review")).toBeNull();
    expect(within(screen.getByTestId("dash-hero")).getAllByRole("link").map(a => [a.textContent?.trim(), a.getAttribute("href")])).toEqual([["Record stock inward", "/inventory/inwards"], ["Create Bill", "/create-bill"]]);
    for (const t of ["Pending approvals", "Recent activity", "Create user", "Sales and collections", "Top products"]) expect(screen.queryByText(t)).toBeNull();
    expect(calls.some(u => u.endsWith("/dashboard") || u.includes("audit"))).toBe(false);
  });
  it("salesman: field figures only, no money anywhere, no admin or customer-list endpoints", async () => {
    as("SALESMAN", SALES); mount(dash());
    expect(await screen.findByText("Sales today")).toBeTruthy();
    expect(await screen.findByText("312 pieces")).toBeTruthy(); expect(await screen.findByText("Loads waiting")).toBeTruthy();
    expect(screen.getByRole("link", { name: /Create bill/ })).toBeTruthy();
    expect(document.body.textContent).not.toMatch(/₹/);
    for (const t of ["Create invoice", "Create user", "Pending approvals", "Recent activity", "Outstanding balances", "Notifications"]) expect(screen.queryByText(t)).toBeNull();
    expect(calls.some(u => (u.endsWith("/dashboard") && !u.includes("/sales/")) || u.includes("/customers"))).toBe(false);
  });
});

describe("refined visual system", () => {
  it("Quick actions are gone from all three dashboards", async () => {
    for (const [role, perms] of [["ADMIN", ADMIN], ["OFFICE_STAFF", OFFICE], ["SALESMAN", SALES]] as const) {
      cleanup(); as(role, [...perms]); mount(dash());
      await screen.findByTestId("dash-hero");
      expect(screen.queryByText("Quick actions")).toBeNull(); expect(screen.queryByTestId("quick-actions")).toBeNull();
      cleanup(); vi.restoreAllMocks();
    }
  });
  it("every KPI is a tinted card with a coloured icon container, and money owed is red while collected is green", async () => {
    as("ADMIN", ADMIN); mount(dash());
    fireEvent.click(await screen.findByRole("button", { name: "Overall" }));
    const out = (await screen.findByText("Outstanding balances")).closest(".d-kpi")!, col = screen.getByText("Collected").closest(".d-kpi")!, ord = screen.getByText("Pending orders").closest(".d-kpi")!, prod = screen.getByText("All products").closest(".d-kpi")!, appr = screen.getByText("Approved products").closest(".d-kpi")!;
    expect(out.classList.contains("t-red")).toBe(true); expect(col.classList.contains("t-green")).toBe(true); expect(ord.classList.contains("t-teal")).toBe(true);
    expect(prod.classList.contains("t-blue")).toBe(true); expect(appr.classList.contains("t-teal")).toBe(true);   // All and Approved products are told apart by colour
    expect(out.querySelector(".d-kpi-icon svg")).toBeTruthy(); expect(out.querySelector(".d-kpi-hint")).toBeTruthy();
  });
  it("breaks waiting approvals into products, prices, changes and stock inwards, each in amber", async () => {
    as("ADMIN", ADMIN); mount(dash());
    await screen.findByText("Product approvals");
    for (const t of ["Product approvals", "Price approvals", "Pending changes", "Stock inwards", "Customer requests"]) {
      const card = screen.getAllByText(t).map(e => e.closest(".d-kpi")).find(Boolean);
      expect(card && card.classList.contains("t-amber")).toBe(true);
    }
    expect(screen.getByRole("img", { name: "Waiting items by kind" })).toBeTruthy();
  });
  it("sales panel explains that the bars share a scale and outstanding is not invoiced minus collected", async () => {
    as("ADMIN", ADMIN); mount(dash());
    fireEvent.click(await screen.findByRole("button", { name: "Overall" }));
    expect(await screen.findByText(/not invoiced minus collected/)).toBeTruthy();
  });
  it("opens on today and keeps the all-time figures under Overall", async () => {
    as("ADMIN", ADMIN);
    const d = dash() as { sales: Record<string, unknown> };
    d.sales.today = { invoicedTotal: "1250.00", invoices: 2, collectedTotal: "900.00", payments: 3, orders: 4 };
    d.sales.openOrders = { total: 7, waitingApproval: 2, notDelivered: 5 };
    mount(d);
    expect((await screen.findByText("Payments received today")).closest(".d-kpi")!.textContent).toContain("3");
    expect(screen.queryByText("Outstanding balances")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Overall" }));
    expect((await screen.findByText("Pending orders")).closest(".d-kpi")!.textContent).toContain("2 not approved · 5 not delivered");
    expect(screen.queryByText("Payments received today")).toBeNull();
  });
  it("activity colours are decided by the kind of event, deterministically", () => {
    expect(activityKind("added a product").tone).toBe("blue"); expect(activityKind("rejected a price").tone).toBe("red"); expect(activityKind("approved a price").tone).toBe("amber");
    expect(activityKind("submitted a product change for approval").tone).toBe("amber"); expect(activityKind("proposed a price").tone).toBe("green"); expect(activityKind("created a user").tone).toBe("purple");
    expect(activityKind("reset a user's password").tone).toBe("purple"); expect(activityKind("recorded stock inward").tone).toBe("teal"); expect(activityKind("updated the agency profile").tone).toBe("slate");
    expect(activityKind("uploaded a file")).toEqual({ tone: "slate", icon: "upload" }); expect(activityKind("changed the agency logo").tone).toBe("slate");
    expect(activityKind("added a product")).toEqual(activityKind("added a product"));
  });
  it("the timeline renders a coloured marker per event", async () => {
    as("ADMIN", ADMIN); mount(dash());
    const tl = await screen.findByTestId("activity-timeline");
    expect(Array.from(tl.querySelectorAll("li")).map(li => li.getAttribute("data-kind"))).toEqual(["blue", "red"]);
  });
  it("low-stock rows are amber, and red when less than one case is left", () => {
    render(<MemoryRouter><WarnList rows={[{ key: "a", label: "A", value: "30 pcs", severity: "amber", badge: "Low" }, { key: "b", label: "B", value: "5 pcs", severity: "red", badge: "Under one case" }]} /></MemoryRouter>);
    const lis = screen.getByTestId("low-stock-list").querySelectorAll("li"); expect(lis[0].classList.contains("t-amber")).toBe(true); expect(lis[1].classList.contains("t-red")).toBe(true);
  });
  it("SplitBar legends name every part and its count, including empty parts", () => {
    render(<SplitBar label="x" parts={[{ label: "Approved", value: 51, tone: "green" }, { label: "Rejected", value: 0, tone: "red" }]} />);
    expect(screen.getByText("Rejected")).toBeTruthy(); expect(screen.getByText("51")).toBeTruthy();
  });
  it("office shows stock health as real low/finished counts out of the products it stocks", async () => {
    as("OFFICE_STAFF", OFFICE); mount(dash());
    expect(await screen.findByText("Stock health")).toBeTruthy(); expect(screen.getByText("7 of 1 products")).toBeTruthy();
  });
  it("salesman sees stock on the vehicle by product, no money", async () => {
    as("SALESMAN", SALES); mount(dash());
    expect(await screen.findByText("Stock on my vehicle")).toBeTruthy(); expect(document.body.textContent).not.toMatch(/₹/);
  });
});

describe("dashboard kit", () => {
  it("RankBars renders its empty node for no rows and a lone row without ranking issues", () => {
    const { rerender } = render(<RankBars rows={[]} empty={<span>nothing</span>} />); expect(screen.getByText("nothing")).toBeTruthy();
    rerender(<RankBars ranked rows={[{ label: "Only", value: 5 }]} unit=" pcs" />); expect(screen.getByText("5 pcs")).toBeTruthy(); expect(screen.getByLabelText("Rank 1")).toBeTruthy();
  });
});
