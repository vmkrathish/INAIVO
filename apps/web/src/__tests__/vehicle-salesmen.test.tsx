import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { VehiclesPage } from "../features/inventory/VehiclesPage.tsx";
import { VehicleHistoryPage } from "../features/inventory/VehicleHistoryPage.tsx";
import { useAuth } from "../lib/auth-store.ts";

/** Several salesmen per vehicle and the day-by-day vehicle history. MOCKED API with fictional data. */
const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const as = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: id(1), fullName: "T", email: null, phone: "9000000000", mustChangePassword: false, role, permissions } as never });
let calls: { url: string; method: string; body?: string }[] = [];
const serve = (fn: (url: string) => unknown) => vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
  const url = String(input); calls.push({ url, method: init?.method ?? "GET", body: typeof init?.body === "string" ? init.body : undefined }); return json(fn(url));
});
const show = (ui: React.ReactNode, at = "/") => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[at]}>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);
beforeEach(() => { cleanup(); calls = []; vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined })); });
afterEach(async () => { cleanup(); await new Promise(r => setTimeout(r, 30)); vi.unstubAllGlobals(); vi.restoreAllMocks(); useAuth.setState({ accessToken: null, refreshToken: null, user: null }); });

const vehicle = { id: id(10), registrationNumber: "TN 30 AB 1234", vehicleName: "Tempo 1", active: true, locationId: id(11), salesmanId: id(2), salesmanName: "Asha, Bala", salesmen: [{ id: id(2), name: "Asha" }, { id: id(3), name: "Bala" }], totalPieces: 0, productCount: 0 };
const man = (n: number, fullName: string) => ({ id: id(n), fullName, email: null, phone: "900000000" + n, role: "SALESMAN", status: "ACTIVE", lastLoginAt: null, mustChangePassword: false, createdAt: "2026-01-01T00:00:00Z" });

describe("vehicle salesmen", () => {
  it("shows every salesman and saves the whole chosen set", async () => {
    as("ADMIN", ["inventory:read", "vehicle:manage"]);
    serve(u => u.includes("/users?") ? { items: [man(2, "Asha"), man(3, "Bala"), man(4, "Chitra")], total: 3, limit: 200, offset: 0, countsByRole: {} } : u.includes("/salesmen") ? vehicle : u.includes("/inventory/loads") ? { items: [], total: 0 } : [vehicle]);
    show(<VehiclesPage />);
    expect(await screen.findByText("Asha")).toBeTruthy(); expect(screen.getByText("Bala")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: /Assign salesmen/ }));
    fireEvent.click(await screen.findByRole("checkbox", { name: /Bala/ }));
    fireEvent.click(await screen.findByRole("checkbox", { name: /Chitra/ }));
    fireEvent.click(screen.getByRole("button", { name: "Save assignment" }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT")).toBe(true));
    const put = calls.find(c => c.method === "PUT")!;
    expect(put.url).toContain(`/inventory/vehicles/${id(10)}/salesmen`);
    expect(JSON.parse(put.body!).salesmanIds).toEqual([id(2), id(4)]);
  });

  it("history says a figure is not available rather than zero", async () => {
    as("SALESMAN", ["stock:mine", "order:read"]);
    serve(() => ({ vehicle: { id: id(10), vehicleName: "Tempo 1", registrationNumber: "TN 30" }, salesmen: [{ id: id(2), name: "Asha" }], days: [{ date: "2026-12-20",
      summary: { openingPieces: 0, loadedPieces: 24, unloadedPieces: 0, soldPieces: null, closingPieces: null, dispatchBilledPieces: 12, complimentaryPieces: 0 }, loads: [], orders: [],
      bills: [{ invoiceId: id(20), invoiceNumber: "INV-1", orderId: null, orderNumber: null, shop: "Alpha Stores", dispatchId: id(21), dispatchNumber: "DSP-1", status: "DELIVERED", salesman: "Asha", items: [{ name: "Cola", pieces: 25, perCase: 12, complimentary: false }] }] }] }));
    show(<Routes><Route path="/vehicles/:id/history" element={<VehicleHistoryPage />} /></Routes>, `/vehicles/${id(10)}/history`);
    expect(await screen.findByText("Alpha Stores")).toBeTruthy();
    expect(screen.getAllByText("Not available")).toHaveLength(2);
    expect(screen.getByText("2 cases + 1 pcs")).toBeTruthy();
    expect(screen.queryByText(/₹/)).toBeNull();
  });
});
