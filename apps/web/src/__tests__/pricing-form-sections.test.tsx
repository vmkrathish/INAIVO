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
  manufacturerId: null, manufacturer: null, imageFileId: null, piecesPerCase: 9, pieceMrp: "30.00", caseMrp: "270.00", retailerCasePrice: null, distributorCasePrice: null,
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

describe("admin pricing form", () => {
  it("separates MRP, the retail selling price and the agency purchase cost into labelled blocks", async () => {
    mount(product());
    const retail = await screen.findByTestId("price-retail"), cost = screen.getByTestId("price-cost"), mrp = screen.getByTestId("price-mrp");
    expect(within(retail).getByText(/A\. Retail Selling Price/)).toBeTruthy(); expect(within(retail).getByText(/Charged to the retailer/)).toBeTruthy();
    expect(within(retail).getByLabelText("Retailer selling price per case")).toBeTruthy();
    expect(within(cost).getByText(/B\. Agency Purchase Cost/)).toBeTruthy(); expect(within(cost).getByText(/Administrator only/)).toBeTruthy();
    expect(within(cost).getByLabelText("Distributor purchase cost per case")).toBeTruthy();
    expect(within(mrp).getByLabelText("Total case MRP")).toHaveProperty("readOnly", true);
    expect(within(retail).queryByLabelText("Distributor purchase cost per case")).toBeNull();   // never adjacent or in the same block
    expect(within(retail).getByText("Price not yet approved")).toBeTruthy();
  });

  it("calculates the piece selling price from the retailer price and warns when both prices are the same amount", async () => {
    mount(product());
    const retail = await screen.findByTestId("price-retail");
    fireEvent.change(within(retail).getByLabelText("Retailer selling price per case"), { target: { value: "220" } });
    await waitFor(() => expect((within(retail).getByLabelText("Selling price per piece (calculated)") as HTMLInputElement).value).toBe("24.44"));
    fireEvent.change(within(screen.getByTestId("price-cost")).getByLabelText("Distributor purchase cost per case"), { target: { value: "220" } });
    expect(await screen.findByText(/are the same amount/)).toBeTruthy();
  });

  it("saving a price first asks the administrator to confirm each price type, and sends nothing until they do", async () => {
    const calls = mount(product());
    const retail = await screen.findByTestId("price-retail");
    fireEvent.change(within(retail).getByLabelText("Retailer selling price per case"), { target: { value: "220" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    const dlg = await screen.findByText("Confirm the prices");
    expect(dlg).toBeTruthy();
    expect(screen.getByText(/The retailer pays the agency/)).toBeTruthy(); expect(screen.getByText(/The agency pays its supplier/)).toBeTruthy();
    expect(calls.some(c => c.method === "PUT" && c.url.includes("/pricing"))).toBe(false);
    fireEvent.click(screen.getByRole("button", { name: "Confirm and save" }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT" && c.url.includes("/pricing"))).toBe(true));
    const sent = JSON.parse(calls.find(c => c.url.includes("/pricing"))!.body!);
    expect(sent.retailerCasePrice).toBe("220"); expect(sent.distributorCasePrice).toBeNull();   // the amount lands in the retailer field only
  });

  it("office staff never get a purchase cost field", async () => {
    asRole("OFFICE_STAFF", ["product:write", "product:read"]);
    mount(product({ retailerCasePrice: "220.00" }));
    await screen.findByText("Pricing");
    expect(screen.queryByTestId("price-cost")).toBeNull(); expect(screen.queryByLabelText("Distributor purchase cost per case")).toBeNull();
  });
});
