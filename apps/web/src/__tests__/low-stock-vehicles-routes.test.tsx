import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { SettingsPage } from "../features/settings/SettingsPage.tsx";
import { GodownStockPage } from "../features/inventory/GodownStockPage.tsx";
import { VehiclesPage } from "../features/inventory/VehiclesPage.tsx";
import { RoutesPage } from "../features/routes/RoutesPage.tsx";
import { useAuth } from "../lib/auth-store.ts";

/** Vehicles page, Routes for salesmen, and the low-stock default / per-product override. MOCKED API, nothing is changed. */
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const as = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, role, permissions } as never });
let calls: { url: string; method: string; body?: string }[] = [];
const serve = (fn: (url: string, method: string) => unknown) => vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
  const url = String(input), method = init?.method ?? "GET"; calls.push({ url, method, body: typeof init?.body === "string" ? init.body : undefined });
  const r = fn(url, method); return r === null || r === undefined ? json({ code: "NOT_FOUND", message: "no" }, 404) : json(r);
});
const mount = (ui: React.ReactNode) => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider><MemoryRouter>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);
beforeEach(() => { cleanup(); calls = []; vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined })); });
afterEach(async () => { cleanup(); await new Promise(r => setTimeout(r, 30)); vi.unstubAllGlobals(); vi.restoreAllMocks(); useAuth.setState({ accessToken: null, refreshToken: null, user: null }); });

describe("Vehicles & Loading", () => {
  it.each([["ADMIN", ["inventory:read", "inventory:write", "vehicle:manage", "dispatch:manage"]], ["OFFICE_STAFF", ["inventory:read", "inventory:write"]]])("%s: no Merge Bills & Prepare Route Dispatch button; Vehicles and Loading requests stay", async (role, perms) => {
    as(role, perms as string[]); serve(u => (u.includes("/inventory/vehicles") ? [] : u.includes("/inventory/loads") ? { items: [], total: 0, limit: 1, offset: 0 } : {}));
    mount(<VehiclesPage />);
    expect(await screen.findByText("Vehicles & Loading")).toBeTruthy();
    expect(screen.queryByText(/Merge Bills/i)).toBeNull(); expect(screen.queryByText(/Prepare Route Dispatch/i)).toBeNull();
    expect(screen.queryByRole("link", { name: /Merge|Route Dispatch/i })).toBeNull();
    expect(screen.getByText("Vehicles")).toBeTruthy(); expect(screen.getByText("Loading requests")).toBeTruthy();
    if (role === "ADMIN") expect(screen.getAllByRole("button", { name: /Add (the first )?vehicle/ }).length).toBeGreaterThan(0);
  });
});

describe("Routes for salesmen", () => {
  const route = { id: id(5), name: "Salem North", code: "SN", description: null, active: true, stopCount: 2, customerCount: 3 };
  it("a salesman sees every active route, with no salesman assignment or edit controls", async () => {
    as("SALESMAN", ["route:read"]); serve(u => (u.endsWith("/routes") ? [route] : []));
    mount(<RoutesPage />);
    expect(await screen.findByRole("heading", { name: "Routes" })).toBeTruthy();
    expect(await screen.findByText("Salem North")).toBeTruthy();
    expect(screen.queryByText(/Salesman/i)).toBeNull();
    expect(screen.queryByRole("button", { name: /New route|Edit|Assign|Remove/ })).toBeNull();
    expect(calls.some(c => c.method !== "GET")).toBe(false);
  });
});

describe("Settings: global low-stock default", () => {
  const item = (v: number) => ({ key: "inventory.low_stock_cases", group: "Inventory", label: "Low-stock warning threshold (cases)", help: "The DEFAULT warning level", kind: "int", default: 10, min: 5, max: 20, applied: true, value: v, isDefault: v === 10 });
  const data = (v: number, canEdit = true) => ({ canEdit, groups: ["Inventory"], items: [item(v)] });
  it("offers exactly 5 to 20 cases, shows the current value and saves the chosen whole number", async () => {
    as("ADMIN", ["settings:read", "settings:write"]);
    serve((_u, m) => (m === "PUT" ? data(15) : data(10)));
    mount(<SettingsPage />);
    const sel = (await screen.findByTestId("low-stock-select")) as HTMLSelectElement;
    expect(Array.from(sel.options).map(o => o.value)).toEqual(Array.from({ length: 16 }, (_, i) => String(i + 5)));
    expect(sel.options[0].text).toBe("5 cases"); expect(sel.options[15].text).toBe("20 cases"); expect(sel.value).toBe("10");
    fireEvent.change(sel, { target: { value: "15" } });
    fireEvent.click(screen.getByRole("button", { name: /Save changes/ }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PUT")!.body!).values).toEqual({ "inventory.low_stock_cases": 15 });
  });
  it("office staff can read the value but not change it", async () => {
    as("OFFICE_STAFF", ["settings:read"]); serve(() => data(8, false)); mount(<SettingsPage />);
    const sel = (await screen.findByTestId("low-stock-select")) as HTMLSelectElement;
    expect(sel.value).toBe("8"); expect(sel.disabled).toBe(true);
    expect(screen.queryByRole("button", { name: /Save changes/ })).toBeNull();
  });
});

describe("Godown stock: default vs custom threshold", () => {
  const row = (over: Record<string, unknown> = {}) => ({ productId: id(100), productCode: "COKE125", productName: "Coca-Cola Original 1.25L", brand: null, locationId: id(900), location: "Main Godown", piecesPerCase: 12, cases: 100, loosePieces: 0, totalPieces: 1200, status: "IN_STOCK",
    lowStockAt: 144, lowStockCustom: false, lastMovementAt: "2026-11-14T10:00:00Z", pendingInwardPieces: 0, pendingOutPieces: 0, reservedPieces: 0, damagedPieces: 0, availablePieces: 1200, loadedPieces: 0, soldPieces: 0, returnedPieces: 0, openingPieces: 0, remainingPieces: 1200, ...over });
  const list = (r: unknown) => ({ items: [r], total: 1, summary: { products: 1, outOfStock: 0, low: 0, totalPieces: 1200, lowStockDefaultCases: 12 }, categories: [] });

  it("a product with no level of its own says Default, and the dialog explains it and has no Use default button", async () => {
    as("ADMIN", ["inventory:read", "inventory:write"]); serve(() => list(row())); mount(<GodownStockPage />);
    const r = (await screen.findByText("Coca-Cola Original 1.25L")).closest("article")!;
    expect(r.textContent).toContain("Alert threshold: 12 cases (144 pieces)");
    expect(within(r).getByTestId("alert-source").textContent).toBe("Default");
    fireEvent.click(within(r).getByRole("button", { name: "Alert level" }));
    const src = (await screen.findByTestId("threshold-source")).textContent!;
    expect(src).toMatch(/default of 12 cases = 144 pieces for this product \(12 per case\)/i);
    expect(screen.queryByRole("button", { name: "Use default" })).toBeNull();
  });

  it("a custom level says Custom, and Use default clears it with an empty request", async () => {
    as("ADMIN", ["inventory:read", "inventory:write"]); serve((_u, m) => (m === "PUT" ? {} : list(row({ lowStockAt: 36, lowStockCustom: true }))));
    mount(<GodownStockPage />);
    const r = (await screen.findByText("Coca-Cola Original 1.25L")).closest("article")!;
    expect(within(r).getByTestId("alert-source").textContent).toBe("Custom"); expect(r.textContent).toContain("Alert threshold: 3 cases (36 pieces)");
    fireEvent.click(within(r).getByRole("button", { name: "Alert level" }));
    expect((await screen.findByTestId("threshold-source")).textContent).toMatch(/Custom level.*replaces the default of 12 cases \(144 pieces for this product\) here only/i);
    fireEvent.click(screen.getByRole("button", { name: "Use default" }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT")).toBe(true));
    const put = calls.find(c => c.method === "PUT")!; expect(put.url).toContain("/inventory/products/" + id(100) + "/low-stock"); expect(JSON.parse(put.body ?? "{}")).toEqual({});
  });

  it("a read-only role sees the source but has no edit or Use default control", async () => {
    as("OFFICE_STAFF", ["inventory:read"]); serve(() => list(row({ lowStockCustom: true, lowStockAt: 36 }))); mount(<GodownStockPage />);
    const r = (await screen.findByText("Coca-Cola Original 1.25L")).closest("article")!;
    expect(within(r).getByTestId("alert-source").textContent).toBe("Custom");
    expect(within(r).queryByRole("button", { name: "Alert level" })).toBeNull(); expect(screen.queryByRole("button", { name: "Use default" })).toBeNull();
  });
});
