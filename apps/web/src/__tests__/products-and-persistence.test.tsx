import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { AgencyPage } from "../features/agency/AgencyPage.tsx";
import { ProductsPage } from "../features/catalogue/ProductsPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const uid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const product = (n: number, over: Record<string, unknown> = {}) => ({
  id: uid(n), productCode: `SRS-${n}`, name: `Bisleri Water ${n}L`, description: null, barcode: null, status: "APPROVED", categoryId: uid(900), category: "Water", brandId: uid(901), brand: "Bisleri",
  manufacturerId: null, manufacturer: null, imageFileId: null, piecesPerCase: 12, pieceMrp: "20.00", caseMrp: "240.00", retailerCasePrice: "210.00", distributorCasePrice: "200.00",
  priceEffectiveFrom: null, hsnCode: null, taxRate: "0.00", packaging: { piecesPerCase: 12, halfCasePieces: null, quarterCasePieces: null }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null, ...over,
});
const asAdmin = (perms: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: uid(1), fullName: "M Kumar", email: null, phone: "9865882977", role: "ADMIN", permissions: perms, mustChangePassword: false } });
const mountProducts = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter><ProductsPage /></MemoryRouter></QueryClientProvider>);

beforeEach(() => { cleanup(); asAdmin(["product:write", "product:read"]); });
afterEach(() => { vi.useRealTimers(); vi.restoreAllMocks(); });

describe("products screen: every state ends", () => {
  it("success: shows a card per product with code, status and the retailer price", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => String(input).includes("/masters/") ? json([]) : json([product(1), product(2, { retailerCasePrice: null, status: "PENDING" })]));
    mountProducts();
    expect(await screen.findByText("Bisleri Water 1L")).toBeTruthy();
    expect(screen.getByText("SRS-1")).toBeTruthy();
    expect(screen.getByText("₹210.00")).toBeTruthy();
    expect(screen.getByText("Price not yet approved")).toBeTruthy();   // the product with no retailer price yet
    expect(screen.getByText("2 products")).toBeTruthy();
    expect(screen.queryByRole("status")).toBeNull();                   // the loader is gone
  });

  it("empty: a clear empty state, not a spinner", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => String(input).includes("/masters/") ? json([]) : json([]));
    mountProducts();
    expect(await screen.findByText("No products yet")).toBeTruthy();
    expect(screen.getByRole("link", { name: /Add the first product/ })).toBeTruthy();
  });

  it("server error: shows the error with a retry that recovers", async () => {
    let fail = true;
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => String(input).includes("/masters/") ? json([]) : fail ? json({ code: "BOOM", message: "The server had a problem" }, 500) : json([product(1)]));
    mountProducts();
    expect(await screen.findByRole("alert")).toBeTruthy();
    fail = false;
    fireEvent.click(screen.getByRole("button", { name: /Try again|Retry/ }));
    expect(await screen.findByText("Bisleri Water 1L")).toBeTruthy();
  });

  it("an unreachable server ends in an error, never an endless spinner", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => { if (String(input).includes("/masters/")) return json([]); throw new TypeError("Failed to fetch"); });
    mountProducts();
    expect((await screen.findAllByText(/Unable to connect/)).length).toBeGreaterThan(0);
  });

  it("a slow server: the loader explains the wait, then offers Try again", async () => {
    vi.useFakeTimers();
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => (String(input).includes("/masters/") ? json([]) : new Promise<Response>(() => undefined)));
    mountProducts();
    await act(async () => { await vi.advanceTimersByTimeAsync(1000); });
    expect(screen.getByText(/Loading/)).toBeTruthy();
    await act(async () => { await vi.advanceTimersByTimeAsync(7000); });
    expect(screen.getByText(/taking longer than usual/)).toBeTruthy();
    await act(async () => { await vi.advanceTimersByTimeAsync(12000); });
    expect(screen.getByRole("button", { name: /Try again/ })).toBeTruthy();
  });
});

describe("agency profile: save, reload, persistence", () => {
  const base = { legalName: "SRS Agency", displayName: "SRS Agency", gstin: "33BBUPK9981Q1ZC", addressLine1: "D.no 101, Vayakkadhu", addressLine2: null, locality: null, city: "Salem", district: "Salem", state: "Tamil Nadu", postalCode: "637301",
    countryCode: "IN", phone: "9865882977", email: "srsagenciesandco@gmail.com", invoicePrefix: "INV", invoiceFooter: null, timezone: "Asia/Kolkata", currencyCode: "INR", taxEnabled: true, ownerName: "M Kumar", logoFileId: null, updatedAt: "2026-11-14T00:00:00Z" };
  let stored: Record<string, unknown>;
  beforeEach(() => {
    stored = { ...base }; asAdmin(["agency:read", "agency:write"]);
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const url = String(input);
      if (url.includes("/capabilities")) return json({ routeScope: true, shopLocation: true, agencyAddressDetail: true });
      if (url.includes("/agency/profile") && init?.method === "PUT") { stored = { ...stored, ...JSON.parse(String(init.body)) }; return json(stored); }
      if (url.includes("/agency/profile")) return json(stored);
      return json({}, 404);
    });
  });
  const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><AgencyPage /></MemoryRouter></ToastProvider></QueryClientProvider>);

  it("loads the saved values, saves a change, and shows it again after a reload", async () => {
    const first = mount();
    const owner = await screen.findByLabelText(/Proprietor name/) as HTMLInputElement;
    expect(owner.value).toBe("M Kumar");
    expect((screen.getByLabelText(/Phone number/) as HTMLInputElement).value).toBe("9865882977");
    fireEvent.change(screen.getByLabelText(/District/), { target: { value: "Namakkal" } });
    fireEvent.change(screen.getByLabelText(/Invoice number prefix/), { target: { value: "srs" } });
    fireEvent.click(screen.getByRole("button", { name: /Save profile/ }));
    await waitFor(() => expect(stored.district).toBe("Namakkal"));
    expect(stored.city).toBe("Salem");                                // City is no longer edited: the stored value is kept
    expect(stored.invoicePrefix).toBe("SRS");
    expect(stored.ownerName).toBe("M Kumar");                          // untouched values are kept
    first.unmount();                                                   // "reload": a brand-new page and cache
    mount();
    await screen.findByLabelText(/District/);
    expect((screen.getByLabelText(/District/) as HTMLInputElement).value).toBe("Namakkal");
    expect((screen.getByLabelText(/Invoice number prefix/) as HTMLInputElement).value).toBe("SRS");
    expect(screen.getByTestId("invoice-preview").querySelector("code")!.textContent).toMatch(/^SRS-\d{2}-\d{2}-\d{4}-001$/);
  });

  it("the example sits in its own full-width block, outside the currency field", async () => {
    mount();
    const currency = await screen.findByLabelText(/Currency/);
    const preview = screen.getByTestId("invoice-preview");
    expect(preview.contains(currency)).toBe(false);
    expect(currency.closest(".x-field")?.contains(preview)).toBe(false);
    expect(preview.className).toContain("x-invoice-preview");
  });
});
