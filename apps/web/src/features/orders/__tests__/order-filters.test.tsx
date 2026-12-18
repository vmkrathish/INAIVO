import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { OrdersPage } from "../OrdersPage.tsx";
import { activeCount, filterParams, NO_FILTERS } from "../OrderFilters.tsx";

// The Orders list filters: each one is sent to the server's existing filter, role by role; dates go as plain yyyy-mm-dd (the server reads them as Asia/Kolkata days).

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const ROW = (n: number) => ({ id: U(n), orderNumber: `ORD-${n}`, orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-16T05:00:00Z", grandTotal: "100.00", customerId: U(50), shopName: `Shop ${n}`, lineCount: 1, pieces: 10, fulfilledPieces: 0, salesmanId: null, salesmanName: null, invoiceNumber: null, invoiceStatus: null });
let flow = true, items: unknown[] = [], listFail = false, calls: string[] = [];
const login = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: role as never, permissions } as never });
const stub = () => { calls = []; vi.spyOn(globalThis, "fetch").mockImplementation(async (url) => {
  const u = String(url).replace(/^.*\/api\/v1/, "");
  if (u.startsWith("/orders/flow")) return json({ enabled: flow });
  if (u.startsWith("/orders?")) { calls.push(u); return listFail ? json({ code: "BOOM", message: "The server could not list orders." }, 500) : json({ items, total: items.length }); }
  return json({ code: "NOT_STUBBED", message: u }, 404);
}); };
const page = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={["/orders"]}><Routes><Route path="/orders" element={<OrdersPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
const STAFF = ["order:read", "order:manage", "order:create"], SALES = ["order:read", "order:create"], CUSTOMER = ["order:read", "order:place"];
const last = () => new URLSearchParams(calls[calls.length - 1].split("?")[1]);
const open = async () => { fireEvent.click(await screen.findByRole("button", { name: /Filters/ })); return screen.findByRole("form", { name: "Order filters" }); };
const type = (label: string, v: string) => fireEvent.change(screen.getByLabelText(label), { target: { value: v } });

beforeEach(() => { vi.setConfig({ testTimeout: 20_000 }); flow = true; listFail = false; items = [ROW(1), ROW(2)]; });
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("Orders filters", { timeout: 30_000 }, () => {
  it("helpers: only set filters are sent, blanks and spaces are dropped", () => {
    expect(filterParams({ ...NO_FILTERS, orderNumber: " ORD-1 ", shop: "  " })).toEqual({ orderNumber: "ORD-1" });
    expect(activeCount({ ...NO_FILTERS, dateFrom: "2026-12-01", origin: "OFFICE" })).toBe(2);
  });

  it("staff see every filter and each one reaches the server's own parameter", async () => {
    login("OFFICE_STAFF", STAFF); stub(); page();
    await screen.findByText("ORD-1");
    await open();
    type("Order number", "ORD-1"); type("Shop", "Hill"); type("From date", "2026-12-01"); type("To date", "2026-12-16");
    type("Delivery", "DELIVERED"); type("Invoice", "ISSUED"); type("Order type", "CUSTOMER_ORDER"); type("Created by", "SALESMAN"); type("Preparation", "PREPARED"); type("Discount", "PENDING_ADMIN_APPROVAL");
    fireEvent.click(screen.getByRole("button", { name: "Apply filters" }));
    await waitFor(() => expect(last().get("orderNumber")).toBe("ORD-1"));
    const q = last();
    expect(Object.fromEntries(q.entries())).toMatchObject({ orderNumber: "ORD-1", shop: "Hill", dateFrom: "2026-12-01", dateTo: "2026-12-16", deliveryStatus: "DELIVERED", invoiceStatus: "ISSUED", orderType: "CUSTOMER_ORDER", origin: "SALESMAN", preparationStatus: "PREPARED", discountStatus: "PENDING_ADMIN_APPROVAL", offset: "0" });
    expect(screen.getByText("10 applied")).toBeTruthy();
  });

  it("nothing is sent until Apply, and Clear removes everything", async () => {
    login("OFFICE_STAFF", STAFF); stub(); page();
    await screen.findByText("ORD-1");
    const before = calls.length;
    await open(); type("Order number", "ORD-2");
    expect(calls.length).toBe(before);
    fireEvent.click(screen.getByRole("button", { name: "Apply filters" }));
    await waitFor(() => expect(last().get("orderNumber")).toBe("ORD-2"));
    fireEvent.click(screen.getByRole("button", { name: "Clear filters" }));
    await waitFor(() => expect(screen.queryByText(/applied/)).toBeNull());      // back to the unfiltered list (react-query serves it from cache, so no new request is needed)
    expect(screen.queryByRole("button", { name: "Clear filters" })).toBeNull();
    expect((screen.getByLabelText("Order number") as HTMLInputElement).value).toBe("");
  });

  it("a backwards date range is refused in the form and nothing is sent", async () => {
    login("OFFICE_STAFF", STAFF); stub(); page();
    await screen.findByText("ORD-1");
    await open(); type("From date", "2026-12-16"); type("To date", "2026-12-01");
    expect(screen.getByText("The start date is after the end date")).toBeTruthy();
    expect((screen.getByRole("button", { name: "Apply filters" }) as HTMLButtonElement).disabled).toBe(true);
    const before = calls.length;
    fireEvent.submit(screen.getByRole("form", { name: "Order filters" }));
    expect(calls.length).toBe(before);
  });

  it("with order preparation off the staff-only source, preparation and discount filters are not offered", async () => {
    flow = false; login("OFFICE_STAFF", STAFF); stub(); page();
    await screen.findByText("ORD-1"); await open();
    expect(screen.queryByLabelText("Created by")).toBeNull(); expect(screen.queryByLabelText("Preparation")).toBeNull(); expect(screen.queryByLabelText("Discount")).toBeNull();
    expect(screen.getByLabelText("Invoice")).toBeTruthy();
  });

  it("a salesman gets only the filters the server allows him: no created-by, preparation, discount or invoice", async () => {
    login("SALESMAN", SALES); stub(); page();
    await screen.findByText("ORD-1"); await open();
    ["Order number", "Shop", "From date", "To date", "Delivery"].forEach(l => expect(screen.getByLabelText(l)).toBeTruthy());
    ["Created by", "Preparation", "Discount", "Invoice", "Order type"].forEach(l => expect(screen.queryByLabelText(l)).toBeNull());
    type("Shop", "Hill"); fireEvent.click(screen.getByRole("button", { name: "Apply filters" }));
    await waitFor(() => expect(last().get("shop")).toBe("Hill"));
    ["origin", "createdBy", "preparationStatus", "discountStatus"].forEach(k => expect(last().has(k)).toBe(false));
  });

  it("a customer gets only order number, dates and delivery", async () => {
    login("CUSTOMER", CUSTOMER); stub(); page();
    await screen.findByText("ORD-1"); await open();
    ["Order number", "From date", "To date", "Delivery"].forEach(l => expect(screen.getByLabelText(l)).toBeTruthy());
    ["Shop", "Created by", "Preparation", "Discount", "Invoice", "Order type"].forEach(l => expect(screen.queryByLabelText(l)).toBeNull());
  });

  it("no match shows a filter-specific empty state, and a failure shows the error with retry", async () => {
    login("OFFICE_STAFF", STAFF); items = []; stub(); page();
    await screen.findByText("No orders here");
    await open(); type("Order number", "ZZZ"); fireEvent.click(screen.getByRole("button", { name: "Apply filters" }));
    await screen.findByText(/No order matches these filters/);
    cleanup(); vi.restoreAllMocks(); listFail = true; stub(); page();
    expect(await screen.findByText(/could not list orders/)).toBeTruthy();
  });
});
