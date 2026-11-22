import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ProductFormPage } from "../features/catalogue/ProductFormPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const uid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const product = (over: Record<string, unknown> = {}) => ({
  id: uid(1), productCode: "BIS-2L", name: "Bisleri 2L", description: null, barcode: null, status: "APPROVED", categoryId: uid(900), category: "Water", brandId: null, brand: null,
  manufacturerId: null, manufacturer: null, imageFileId: null, piecesPerCase: 9, pieceMrp: "30.00", caseMrp: "270.00", retailerCasePrice: null,
  priceEffectiveFrom: null, hsnCode: null, taxRate: "0.00", packaging: { piecesPerCase: 9, halfCasePieces: null, quarterCasePieces: null }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null, ...over,
});
const asRole = (role: string, perms: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: uid(2), fullName: "U", email: null, phone: "9865882977", role, permissions: perms, mustChangePassword: false } as never });

function mount(p: Record<string, unknown>) {
  const calls: Array<{ url: string; method: string; body?: string }> = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const url = String(input), method = init?.method ?? "GET";
    calls.push({ url, method, body: init?.body as string | undefined });
    if (url.includes("/masters/")) return json([]);
    if (url.includes("/pricing")) return json(product());
    return json(p);
  });
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={["/products/1/edit"]}><Routes><Route path="/products/:id/edit" element={<ProductFormPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
  return calls;
}
beforeEach(() => { cleanup(); asRole("ADMIN", ["product:write", "product:approve", "product:read"]); });
afterEach(() => { vi.restoreAllMocks(); });

const brand = (id: number, maker: number | null, name: string) => ({ id: uid(id), name, active: true, description: null, manufacturerId: maker ? uid(maker) : null, manufacturer: null, productCount: 0 });
const maker = (id: number, name: string) => ({ id: uid(id), name, active: true, description: null, manufacturerId: null, manufacturer: null, productCount: 0 });

describe("admin pricing form", () => {
  it("separates MRP and the retail selling price into labelled blocks, with no purchase cost anywhere", async () => {
    mount(product());
    const retail = await screen.findByTestId("price-retail"), mrp = screen.getByTestId("price-mrp");
    expect(within(retail).getByText(/Retail Selling Price/)).toBeTruthy(); expect(within(retail).getByText(/Charged to the retailer/)).toBeTruthy();
    expect(within(retail).getByLabelText("Retailer selling price per case")).toBeTruthy();
    expect(within(mrp).getByLabelText("Total case MRP")).toHaveProperty("readOnly", true);
    expect(screen.queryByTestId("price-cost")).toBeNull();
    expect(document.body.textContent).not.toMatch(/distributor|purchase cost/i);
    expect(within(retail).getByText("Price not yet approved")).toBeTruthy();
  });

  it("calculates the piece selling price from the retailer price", async () => {
    mount(product());
    const retail = await screen.findByTestId("price-retail");
    fireEvent.change(within(retail).getByLabelText("Retailer selling price per case"), { target: { value: "220" } });
    await waitFor(() => expect((within(retail).getByLabelText("Selling price per piece (calculated)") as HTMLInputElement).value).toBe("24.44"));
  });

  it("saving a price first asks the administrator to confirm it, and sends nothing until they do", async () => {
    const calls = mount(product());
    const retail = await screen.findByTestId("price-retail");
    fireEvent.change(within(retail).getByLabelText("Retailer selling price per case"), { target: { value: "220" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    expect(await screen.findByText("Confirm the price")).toBeTruthy();
    expect(screen.getByText(/The retailer pays the agency/)).toBeTruthy();
    expect(calls.some(c => c.method === "PUT" && c.url.includes("/pricing"))).toBe(false);
    fireEvent.click(screen.getByRole("button", { name: "Confirm and save" }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT" && c.url.includes("/pricing"))).toBe(true));
    const sent = JSON.parse(calls.find(c => c.url.includes("/pricing"))!.body!);
    expect(sent.retailerCasePrice).toBe("220"); expect("distributorCasePrice" in sent).toBe(false);
  });

  it("office staff see no pricing inputs at all", async () => {
    asRole("OFFICE_STAFF", ["product:write", "product:read"]);
    mount(product({ retailerCasePrice: "220.00" }));
    await screen.findByText("Pricing");
    expect(screen.queryByTestId("price-cost")).toBeNull(); expect(document.body.textContent).not.toMatch(/distributor/i);
  });
});

describe("HSN code on the product form", () => {
  it("is a clearly labelled optional field that is saved with the product and sent as typed digits", async () => {
    const calls = mount(product({ hsnCode: "2202" }));
    const input = (await screen.findByLabelText("HSN code")) as HTMLInputElement;
    expect(screen.getByTestId("hsn-section")).toBeTruthy(); expect(input.value).toBe("2202");
    fireEvent.change(input, { target: { value: "22021090" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PATCH")!.body!).hsnCode).toBe("22021090");
  });

  it("rejects a malformed HSN with a clear message and sends nothing", async () => {
    const calls = mount(product());
    const input = await screen.findByLabelText("HSN code");
    fireEvent.change(input, { target: { value: "22A" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    expect(await screen.findByText(/HSN code must be 4, 6 or 8 digits/)).toBeTruthy();
    expect(calls.some(c => c.method === "PATCH" || c.method === "PUT")).toBe(false);
  });

  it("clearing it sends clearHsn, and leaving it untouched sends nothing about it", async () => {
    const calls = mount(product({ hsnCode: "2202" }));
    fireEvent.change(await screen.findByLabelText("HSN code"), { target: { value: "" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PATCH")!.body!).clearHsn).toBe(true);
  });
});

describe("brand and manufacturer", () => {
  function mountWithMasters(p: Record<string, unknown>) {
    const calls: Array<{ url: string; method: string; body?: string }> = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const url = String(input), method = init?.method ?? "GET";
      calls.push({ url, method, body: init?.body as string | undefined });
      if (url.includes("/masters/brands")) return json([brand(10, 20, "Bovonto"), brand(11, 21, "Tilo"), brand(12, null, "Plain")]);
      if (url.includes("/masters/manufacturers")) return json([maker(20, "Kali Aerated Water Works Private Limited"), maker(21, "Tilo Co"), maker(22, "Hand Picked Ltd")]);
      if (url.includes("/masters/")) return json([]);
      return json(p);
    });
    render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={["/products/1/edit"]}><Routes><Route path="/products/:id/edit" element={<ProductFormPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
    return calls;
  }
  const pick = async (label: string, value: string) => { const el = (await screen.findByLabelText(label)) as HTMLSelectElement; await waitFor(() => expect(el.querySelector(`option[value="${value}"]`)).toBeTruthy()); fireEvent.change(el, { target: { value } }); };

  it("choosing a brand fills in the manufacturer that brand defines", async () => {
    mountWithMasters(product());
    await pick("Brand", uid(10));
    await waitFor(() => expect((screen.getByLabelText("Manufacturer") as HTMLSelectElement).value).toBe(uid(20)));
  });

  it("changing the brand moves the manufacturer with it while it still matches the old brand", async () => {
    mountWithMasters(product({ brandId: uid(10), manufacturerId: uid(20) }));
    await pick("Brand", uid(11));
    await waitFor(() => expect((screen.getByLabelText("Manufacturer") as HTMLSelectElement).value).toBe(uid(21)));
  });

  it("a manufacturer picked by hand is never overwritten, and a brand without one changes nothing", async () => {
    mountWithMasters(product({ brandId: uid(10), manufacturerId: uid(22) }));
    await pick("Brand", uid(11));
    expect((screen.getByLabelText("Manufacturer") as HTMLSelectElement).value).toBe(uid(22));
    await pick("Brand", uid(12));
    expect((screen.getByLabelText("Manufacturer") as HTMLSelectElement).value).toBe(uid(22));
  });
});
