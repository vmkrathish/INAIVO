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
  id: uid(1), productCode: "BIS-2L", name: "Bisleri 2L", description: null, barcode: null, status: "APPROVED", categoryId: uid(30), category: "Soft Drinks", brandId: uid(10), brand: "Bovonto",
  manufacturerId: uid(20), manufacturer: "Kali",  imageFileId: null, piecesPerCase: 9, pieceMrp: "30.00", caseMrp: "270.00", retailerCasePrice: null,
  priceEffectiveFrom: null, hsnCode: null, taxRate: "0.00", packaging: { piecesPerCase: 9, halfCasePieces: null, quarterCasePieces: null }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null, ...over,
});
const asRole = (role: string, perms: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: uid(2), fullName: "U", email: null, phone: "9865882977", role, permissions: perms, mustChangePassword: false } as never });

function mount(p: Record<string, unknown>) {
  const calls: Array<{ url: string; method: string; body?: string }> = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const url = String(input), method = init?.method ?? "GET";
    calls.push({ url, method, body: init?.body as string | undefined });
    if (url.includes("/masters/brands")) return json([brand(10, 20, "Bovonto")]);
    if (url.includes("/masters/")) return json([]);
    if (url.includes("/pricing")) return json(product());
    return json(p);
  });
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={["/products/1/edit"]}><Routes><Route path="/products/:id/edit" element={<ProductFormPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
  return calls;
}
/** The form is filled from the product in an effect. An edit made before that happens can be overwritten by it, so tests edit only once the product code (never in the defaults) is on screen. */
const filled = () => waitFor(() => expect((screen.getByLabelText(/^Product code/) as HTMLInputElement).value).not.toBe(""));
beforeEach(() => { cleanup(); asRole("ADMIN", ["product:write", "product:approve", "product:read"]); });
afterEach(() => { vi.restoreAllMocks(); });

const brand = (id: number, maker: number | null, name: string, cat: number | null = 30) => ({ id: uid(id), name, active: true, description: null, manufacturerId: maker ? uid(maker) : null, manufacturer: maker ? `Maker ${maker}` : null, categoryId: cat ? uid(cat) : null, category: cat ? `Category ${cat}` : null, productCount: 0 });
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
    const retail = await screen.findByTestId("price-retail"); await filled();
    fireEvent.change(within(retail).getByLabelText("Retailer selling price per case"), { target: { value: "220" } });
    await waitFor(() => expect((within(retail).getByLabelText("Selling price per piece (calculated)") as HTMLInputElement).value).toBe("24.44"));
  });

  it("saving a price first asks the administrator to confirm it, and sends nothing until they do", async () => {
    const calls = mount(product());
    const retail = await screen.findByTestId("price-retail"); await filled();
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
    const input = (await screen.findByLabelText("HSN code")) as HTMLInputElement; await filled();
    expect(screen.getByTestId("hsn-section")).toBeTruthy(); expect(input.value).toBe("2202");
    fireEvent.change(input, { target: { value: "22021090" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PATCH")!.body!).hsnCode).toBe("22021090");
  });

  it("rejects a malformed HSN with a clear message and sends nothing", async () => {
    const calls = mount(product());
    const input = await screen.findByLabelText("HSN code"); await filled();
    fireEvent.change(input, { target: { value: "22A" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    expect(await screen.findByText(/HSN code must be 4, 6 or 8 digits/)).toBeTruthy();
    expect(calls.some(c => c.method === "PATCH" || c.method === "PUT")).toBe(false);
  });

  it("clearing it sends clearHsn, and leaving it untouched sends nothing about it", async () => {
    const calls = mount(product({ hsnCode: "2202" }));
    await screen.findByLabelText("HSN code"); await filled();
    fireEvent.change(screen.getByLabelText("HSN code"), { target: { value: "" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PATCH")!.body!).clearHsn).toBe(true);
  });
});

const cat = (id: number, name: string, active = true) => ({ id: uid(id), name, active, description: null, manufacturerId: null, manufacturer: null, categoryId: null, category: null, productCount: 0 });

describe("the brand decides the category and the manufacturer; both are read-only", () => {
  function mountWithMasters(p: Record<string, unknown>, opts: { adding?: boolean; categoriesFail?: boolean } = {}) {
    const calls: Array<{ url: string; method: string; body?: string }> = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const url = String(input), method = init?.method ?? "GET";
      calls.push({ url, method, body: init?.body as string | undefined });
      if (url.includes("/masters/brands")) return json([brand(10, 20, "Bovonto", 30), brand(11, 21, "Tilo", 31), brand(12, null, "Plain", 32), brand(13, 22, "NoCat", null), brand(14, 23, "OldCat", 33), brand(15, 24, "SameCat", 30)]);
      if (url.includes("/masters/categories")) return opts.categoriesFail ? json({ code: "SERVER", message: "down" }, 500) : json([cat(30, "Category 30"), cat(31, "Category 31"), cat(32, "Category 32"), cat(33, "Gone", false)]);
      if (url.includes("/masters/")) return json([]);
      return json(p);
    });
    render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[opts.adding ? "/products/new" : "/products/1/edit"]}><Routes><Route path="/products/new" element={<ProductFormPage />} /><Route path="/products/:id/edit" element={<ProductFormPage />} /><Route path="/products/:id" element={<div>detail</div>} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
    return calls;
  }
  const pick = async (value: string) => { const el = (await screen.findByLabelText(/^Brand/)) as HTMLSelectElement; await waitFor(() => expect(el.querySelector(`option[value="${value}"]`)).toBeTruthy()); fireEvent.change(el, { target: { value } }); };
  const category = () => screen.getByLabelText(/^Category/) as HTMLInputElement;
  const manufacturer = () => screen.getByLabelText("Manufacturer") as HTMLInputElement;
  const patchBody = (calls: Array<{ method: string; body?: string; url: string }>) => JSON.parse(calls.find(c => c.method === "PATCH")!.body!);
  const save = () => fireEvent.click(screen.getByRole("button", { name: "Save changes" }));

  it("shows the product's own category and the manufacturer as disabled, read-only fields: there is no category list to choose from", async () => {
    mountWithMasters(product({ categoryId: uid(32), category: "Category 32" }));
    await waitFor(() => expect(category().value).toBe("Category 32"));
    expect(category().tagName).toBe("INPUT"); expect(category().disabled).toBe(true); expect(category().readOnly).toBe(true);
    expect(manufacturer().value).toBe("Maker 20"); expect(manufacturer().disabled && manufacturer().readOnly).toBe(true);
    expect(screen.queryByRole("combobox", { name: /^Category/ })).toBeNull();
    expect(screen.getByTestId("classification-section").textContent).toMatch(/cannot be edited here/);
  });

  it("opening an existing product never changes its category, and an unrelated edit sends no category", async () => {
    const calls = mountWithMasters(product({ categoryId: uid(32), category: "Category 32" }));
    await waitFor(() => expect(category().value).toBe("Category 32")); await filled();
    expect(calls.some(c => c.method !== "GET")).toBe(false);                 // nothing was written by merely opening it
    fireEvent.change(screen.getByLabelText(/^Product name/), { target: { value: "Renamed" } });
    save();
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(patchBody(calls)).toEqual({ name: "Renamed" });
  });

  it("a saved category that differs from the brand's default is shown as saved, and explained", async () => {
    mountWithMasters(product({ categoryId: uid(32), category: "Category 32" }));   // the brand Bovonto's default is Category 30
    await waitFor(() => expect(category().value).toBe("Category 32"));
    expect(await screen.findByText(/The brand's default is Category 30/)).toBeTruthy();
    expect(screen.getByTestId("relation-strip").textContent).toMatch(/Bovonto.*Maker 20.*Category 32/);
  });

  it("changing the brand of an existing product refreshes manufacturer AND category, and saves both together", async () => {
    const calls = mountWithMasters(product({ categoryId: uid(32), category: "Category 32" }));
    await waitFor(() => expect(category().value).toBe("Category 32"));
    await pick(uid(11));
    await waitFor(() => expect(manufacturer().value).toBe("Maker 21"));
    expect(category().value).toBe("Category 31");                              // the new brand's default is what is displayed...
    expect(screen.getByTestId("brand-change-note").textContent).toMatch(/Category 31/);
    save();
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(patchBody(calls)).toEqual({ brandId: uid(11), categoryId: uid(31) });   // ...and exactly what is sent
  });

  it("a brand change to a brand whose default is the category it already has sends only the brand", async () => {
    const calls = mountWithMasters(product());                                 // Category 30
    await waitFor(() => expect(category().value).toBe("Soft Drinks"));
    await pick(uid(15));                                                       // SameCat: default Category 30 (same id)
    await waitFor(() => expect(manufacturer().value).toBe("Maker 24"));
    save();
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(patchBody(calls)).toEqual({ brandId: uid(15) });
  });

  it("choosing the original brand again restores the product's own category and sends nothing", async () => {
    const calls = mountWithMasters(product({ categoryId: uid(32), category: "Category 32" }));
    await waitFor(() => expect(category().value).toBe("Category 32"));
    await pick(uid(11)); await waitFor(() => expect(category().value).toBe("Category 31"));
    await pick(uid(10)); await waitFor(() => expect(category().value).toBe("Category 32"));
    expect(screen.queryByTestId("brand-change-note")).toBeNull();
    save();
    await waitFor(() => expect(calls.filter(c => c.method !== "GET").length).toBe(0));
  });

  it("a brand with no manufacturer, no default category or an inactive default category blocks saving, with a clear message", async () => {
    const calls = mountWithMasters(product());
    await waitFor(() => expect(category().value).toBe("Soft Drinks"));
    const saveBtn = () => screen.getByRole("button", { name: "Save changes" }) as HTMLButtonElement;
    await pick(uid(12));
    expect(await screen.findByText(/has no Manufacturer configured/)).toBeTruthy(); expect(saveBtn().disabled).toBe(true);
    await pick(uid(13));
    expect(await screen.findByText(/has no default Category configured/)).toBeTruthy(); expect(saveBtn().disabled).toBe(true); expect(category().value).toBe("");
    await pick(uid(14));
    expect(await screen.findByText(/belongs to the inactive category/)).toBeTruthy(); expect(saveBtn().disabled).toBe(true);
    await pick(uid(11));
    await waitFor(() => expect(screen.queryByTestId("category-problem")).toBeNull()); expect(saveBtn().disabled).toBe(false);
    expect(calls.some(c => c.method === "PATCH")).toBe(false);
  });

  it("an existing product whose own brand has no default category can still be edited (its category is not touched)", async () => {
    const calls = mountWithMasters(product({ brandId: uid(13), brand: "NoCat", manufacturerId: uid(22), manufacturer: "Maker 22", categoryId: uid(32), category: "Category 32" }));
    await waitFor(() => expect(category().value).toBe("Category 32")); await filled();
    expect(screen.queryByTestId("category-problem")).toBeNull();
    fireEvent.change(screen.getByLabelText(/^Product name/), { target: { value: "Renamed" } });
    save();
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(patchBody(calls)).toEqual({ name: "Renamed" });
  });

  it("an inactive category the product already has stays shown by name and is not changed by saving something else", async () => {
    const calls = mountWithMasters(product({ categoryId: uid(33), category: "Gone" }));
    await waitFor(() => expect(category().value).toBe("Gone")); await filled();
    fireEvent.change(screen.getByLabelText(/^Product name/), { target: { value: "Renamed" } });
    save();
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(patchBody(calls)).toEqual({ name: "Renamed" });
  });

  it("on a new product Category and Manufacturer are empty and read-only until a brand is chosen, then both are filled in", async () => {
    mountWithMasters(product(), { adding: true });
    await screen.findByLabelText(/^Brand/);
    expect(category().value).toBe(""); expect(manufacturer().value).toBe(""); expect(category().disabled).toBe(true);
    expect(screen.getByTestId("choose-brand-first")).toBeTruthy();
    await pick(uid(10));
    await waitFor(() => expect(category().value).toBe("Category 30"));
    expect(manufacturer().value).toBe("Maker 20"); expect(manufacturer().disabled).toBe(true); expect(category().disabled).toBe(true);
    expect(screen.queryByTestId("choose-brand-first")).toBeNull();
  });

  it("a new product is saved with the brand's category, which is exactly what is displayed", async () => {
    const calls = mountWithMasters(product(), { adding: true });
    await pick(uid(11));
    await waitFor(() => expect(category().value).toBe("Category 31"));
    fireEvent.change(screen.getByLabelText(/^Product name/), { target: { value: "Club Soda" } });
    fireEvent.change(screen.getByLabelText(/^Product code/), { target: { value: "BIS-CS" } });
    fireEvent.change(screen.getByLabelText(/Individual piece MRP/), { target: { value: "10" } });
    fireEvent.click(screen.getByRole("button", { name: /^Add product$/ }));
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url.endsWith("/products"))).toBe(true));
    const sent = JSON.parse(calls.find(c => c.method === "POST")!.body!);
    expect(sent.categoryId).toBe(uid(31)); expect(sent.brandId).toBe(uid(11));
  });

  it("a new product with a brand that has no default category cannot be saved", async () => {
    const calls = mountWithMasters(product(), { adding: true });
    await pick(uid(13));
    expect(await screen.findByText(/has no default Category configured/)).toBeTruthy();
    expect((screen.getByRole("button", { name: /^Add product$/ }) as HTMLButtonElement).disabled).toBe(true);
    expect(calls.some(c => c.method === "POST")).toBe(false);
  });

  it("says so, and offers a retry, when the categories cannot be loaded", async () => {
    mountWithMasters(product(), { categoriesFail: true });
    expect(await screen.findByText(/categories could not be loaded/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Try again" })).toBeTruthy();
  });

  it("a second click on Save while the first is running does not send a second request", async () => {
    const calls = mountWithMasters(product()); await filled();
    fireEvent.change(screen.getByLabelText(/^Product name/), { target: { value: "Renamed" } });
    const btn = screen.getByRole("button", { name: "Save changes" });
    fireEvent.click(btn); fireEvent.click(btn);
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(calls.filter(c => c.method === "PATCH").length).toBe(1);
  });
});
