import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { GodownStockPage } from "../features/inventory/GodownStockPage.tsx";
import { StockInwardPage } from "../features/inventory/StockInwardPage.tsx";
import { MyStockPage } from "../features/inventory/MyStockPage.tsx";
import { ProductsPage } from "../features/catalogue/ProductsPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ADMIN = { id: id(1), fullName: "Admin", email: null, phone: "9000000001", role: "ADMIN" as const, mustChangePassword: false, permissions: ["inventory:read", "inventory:write", "inventory:approve", "vehicle:manage", "catalogue:read", "product:write"] };
const OFFICE = { ...ADMIN, id: id(2), role: "OFFICE_STAFF" as const, permissions: ["inventory:read", "inventory:write", "catalogue:read", "product:write"] };
const SALES = { ...ADMIN, id: id(3), role: "SALESMAN" as const, permissions: ["stock:mine", "catalogue:read"] };
const CUSTOMER = { ...ADMIN, id: id(4), role: "CUSTOMER" as const, permissions: ["catalogue:read"] };
const mount = (ui: JSX.Element) => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);
const as = (u: typeof ADMIN | typeof OFFICE | typeof SALES | typeof CUSTOMER) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: u });

const row = (over: Record<string, unknown> = {}) => ({
  productId: id(100), productCode: "P-100", productName: "Sample Soap", brand: "Acme", locationId: id(900), location: "Main Godown", piecesPerCase: 9, cases: 2, loosePieces: 3, totalPieces: 21, status: "IN_STOCK", lowStockAt: 9,
  lastMovementAt: "2026-11-14T10:00:00Z", pendingInwardPieces: 0, pendingOutPieces: 0, reservedPieces: 0, damagedPieces: 0, availablePieces: 21, loadedPieces: 0, soldPieces: 0, returnedPieces: 0, openingPieces: 21, remainingPieces: 21, ...over,
});
const prod = (n: number, name: string, over: Record<string, unknown> = {}) => ({
  id: id(n), productCode: `P${n}`, name, description: null, barcode: null, status: "APPROVED", categoryId: null, category: null, brandId: null, brand: null, manufacturerId: null, manufacturer: null, imageFileId: null,
  piecesPerCase: 9, pieceMrp: "10.00", caseMrp: "90.00", retailerCasePrice: "80.00", priceEffectiveFrom: null, hsnCode: null, taxRate: "5.00", packaging: { piecesPerCase: 9, halfCasePieces: 5, quarterCasePieces: 3 },
  pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null, ...over,
});
const summary = { products: 2, outOfStock: 1, low: 0, totalPieces: 21 };
const inward = (over: Record<string, unknown> = {}) => ({
  id: id(500), inwardNumber: "GRN-2611-00001", status: "PENDING", inwardDate: "2026-11-14T10:00:00Z", notes: null, supplierInvoiceNumber: "INV-1", documentFileId: null, supplierId: null, supplier: "Sup", godownId: id(900), godown: "Main Godown",
  submittedBy: id(2), submittedByName: "Office User", approvedBy: null, approvedByName: null, approvedAt: null, decisionNote: null,
  items: [{ productId: id(100), productCode: "P-100", productName: "Sample Soap", piecesPerCase: 9, cases: 2, loosePieces: 3, totalPieces: 21, unitCost: "20.0000" }], ...over,
});

beforeEach(() => { cleanup(); as(ADMIN); });
afterEach(() => vi.restoreAllMocks());

describe("Godown stock", () => {
  it("shows cases, loose pieces, total and status, and filters on the server", async () => {
    const urls: string[] = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => {
      urls.push(String(input));
      return json({ items: [row(), row({ productId: id(101), productName: "Empty Item", cases: 0, loosePieces: 0, totalPieces: 0, status: "OUT_OF_STOCK" })], total: 2, summary });
    });
    mount(<GodownStockPage />);
    const r = (await screen.findByText("Sample Soap")).closest("article")!;
    expect(within(r).getByText("In stock")).toBeTruthy();
    const tile = (k: string) => r.querySelector(`.x-sc-tile--${k}`)!.textContent;
    expect(tile("phys")).toContain("Physical Stock2 cases+ 3 pieces21 pieces");   // units are always spelled out: cases, loose pieces, total
    expect(screen.getByText(/Physical Stock is the total quantity present, Reserved Stock is held for confirmed customer orders/)).toBeTruthy();   // the plain-language note under the heading
    expect(screen.getByText("What do Physical, Reserved and Available mean?")).toBeTruthy(); expect(screen.getAllByText(/Available Stock/).length).toBeGreaterThan(0);
    expect(r.querySelector(".x-sc-tile--phys")).toBeTruthy(); expect(r.querySelector(".x-sc-tile--res")).toBeTruthy(); expect(r.querySelector(".x-sc-tile--avail")).toBeTruthy();   // three distinct treatments
    expect(tile("res")).toContain("Reserved Stock0 pieces"); expect(r.textContent).not.toContain("Damaged");     // damaged shows only when there is some
    expect(screen.getByText("Out of stock", { selector: "span.x-badge" })).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: /^Low/ }));
    await waitFor(() => expect(urls.some(u => u.includes("status=LOW"))).toBe(true));
  });

  it("is category-wise: category chips with counts filter the list on the server and the category is shown per product", async () => {
    const urls: string[] = [];
    const cats = [{ id: id(701), name: "Beverages", products: 2, totalPieces: 21, low: 0, outOfStock: 1 }, { id: id(702), name: "Snacks", products: 1, totalPieces: 5, low: 0, outOfStock: 0 }];
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => {
      urls.push(String(input));
      return json({ items: [row({ categoryId: id(701), category: "Beverages" })], total: 1, summary, categories: cats });
    });
    mount(<GodownStockPage />);
    const r = (await screen.findByText("Sample Soap")).closest("article")!;
    expect(within(r).getByText("Beverages")).toBeTruthy();
    fireEvent.click(await screen.findByRole("button", { name: /^Snacks/ }));
    await waitFor(() => expect(urls.some(u => u.includes(`categoryId=${id(702)}`))).toBe(true));
  });

  it("explains an empty godown and offers retry on an error", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ items: [], total: 0, summary: { products: 0, outOfStock: 0, low: 0, totalPieces: 0 } }));
    mount(<GodownStockPage />);
    expect(await screen.findByText("No stock yet")).toBeTruthy();
    cleanup(); vi.restoreAllMocks();
    let fail = true;
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => (fail ? json({ code: "INTERNAL", message: "Boom" }, 500) : json({ items: [row()], total: 1, summary })));
    mount(<GodownStockPage />);
    const retry = await screen.findByRole("button", { name: /retry|try again/i });
    fail = false; fireEvent.click(retry);
    expect(await screen.findByText("Sample Soap")).toBeTruthy();
  });
});

describe("Stock inward approval", () => {
  const list = (items: unknown[]) => ({ items, total: items.length });
  const rowOf = (o: Record<string, unknown> = {}) => ({ id: id(500), inwardNumber: "GRN-2611-00001", status: "PENDING", inwardDate: "2026-11-14T10:00:00Z", supplierInvoiceNumber: "INV-1", supplier: "Sup", submittedBy: id(2), submittedByName: "Office User", approvedAt: null, itemCount: 1, totalPieces: 21, ...o });

  it("an administrator approves someone else's inward exactly once and the lists refresh", async () => {
    const posts: string[] = []; let status = "PENDING";
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const u = String(input);
      if (init?.method === "POST" && u.includes("/decision")) { posts.push(String(init.body)); status = "APPROVED"; return json(inward({ status })); }
      if (u.includes("/inventory/inwards/")) return json(inward({ status }));
      return json(list([rowOf({ status })]));
    });
    mount(<StockInwardPage />);
    fireEvent.click(await screen.findByRole("button", { name: "GRN-2611-00001" }));
    const approve = await screen.findByRole("button", { name: /Approve and add to stock/ });
    fireEvent.click(approve);
    expect(posts).toEqual([]);                                                       // nothing is sent until the consequences are confirmed
    expect(await screen.findByText(/cannot be undone/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Yes, approve" }));
    await waitFor(() => expect(posts).toEqual([JSON.stringify({ approve: true })]));
    await waitFor(() => expect(screen.queryByRole("button", { name: /Approve and add to stock/ })).toBeNull());
    expect(posts.length).toBe(1);
  });

  it("an administrator can approve the inward they entered, after a confirmation that names both roles; office staff never see the buttons", async () => {
    const posts: string[] = []; let status = "PENDING";
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const u = String(input);
      if (init?.method === "POST" && u.includes("/decision")) { posts.push(String(init.body)); status = "APPROVED"; return json(inward({ submittedBy: ADMIN.id, submittedByName: "Admin", status })); }
      return String(input).includes("/inventory/inwards/") ? json(inward({ submittedBy: ADMIN.id, submittedByName: "Admin", status })) : json(list([rowOf({ submittedBy: ADMIN.id, status })]));
    });
    mount(<StockInwardPage />);
    fireEvent.click(await screen.findByRole("button", { name: "GRN-2611-00001" }));
    expect(screen.queryByText(/someone else must approve/)).toBeNull();
    expect(await screen.findByRole("button", { name: "Reject" })).toBeTruthy();                                  // both actions are separate buttons
    fireEvent.click(await screen.findByRole("button", { name: /Approve and add to stock/ }));
    expect(await screen.findByText(/recorded as both the person who entered it and the person who approved it/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Yes, approve" }));
    await waitFor(() => expect(posts).toEqual([JSON.stringify({ approve: true })]));
    expect(posts.length).toBe(1);
    cleanup(); as(OFFICE);
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => (String(input).includes("/inventory/inwards/") ? json(inward()) : json(list([rowOf()]))));
    mount(<StockInwardPage />);
    fireEvent.click(await screen.findByRole("button", { name: "GRN-2611-00001" }));
    await screen.findByText("Sample Soap");
    expect(screen.queryByRole("button", { name: /Approve and add to stock/ })).toBeNull();
    expect(screen.queryByRole("button", { name: "Reject" })).toBeNull();
  });

  it("a rejection needs a reason", async () => {
    const posts: string[] = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const u = String(input);
      if (init?.method === "POST") { posts.push(String(init.body)); return json(inward({ status: "REJECTED" })); }
      return u.includes("/inventory/inwards/") ? json(inward()) : json(list([rowOf()]));
    });
    mount(<StockInwardPage />);
    fireEvent.click(await screen.findByRole("button", { name: "GRN-2611-00001" }));
    fireEvent.click(await screen.findByRole("button", { name: "Reject" }));
    const dialog = within(screen.getByRole("dialog", { name: "Reject this stock inward?" }));
    const confirm = dialog.getByRole("button", { name: "Reject" });
    expect((confirm as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(dialog.getByLabelText(/Reason/), { target: { value: "Wrong goods" } });
    fireEvent.click(confirm);
    await waitFor(() => expect(posts).toEqual([JSON.stringify({ approve: false, note: "Wrong goods" })]));
  });

  it("a new inward is checked before anything is sent, then sends cases and loose pieces", async () => {
    as(OFFICE);
    const posts: unknown[] = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const u = String(input);
      if (init?.method === "POST" && u.endsWith("/inventory/inwards")) { posts.push(JSON.parse(String(init.body))); return json(inward(), 201); }
      if (u.includes("/products")) return json([prod(100, "Sample Soap")]);
      if (u.includes("/suppliers")) return json([]);
      if (u.includes("/inventory/inwards/")) return json(inward());
      return json(list([]));
    });
    mount(<StockInwardPage />);
    fireEvent.click((await screen.findAllByRole("button", { name: /New stock inward/ }))[0]!);
    fireEvent.click(await screen.findByRole("button", { name: "Submit for approval" }));
    expect(await screen.findByText(/Choose a product for line 1/)).toBeTruthy();
    expect(posts.length).toBe(0);
    const select = await screen.findByLabelText("Product 1");
    await waitFor(() => expect(within(select).getAllByRole("option").length).toBeGreaterThan(1));
    fireEvent.change(select, { target: { value: id(100) } });
    fireEvent.change(screen.getByLabelText("Cases"), { target: { value: "2" } });
    fireEvent.change(screen.getByLabelText("Loose pieces"), { target: { value: "3" } });
    expect(await screen.findByText(/21 pieces/)).toBeTruthy();   // 2 x 9 + 3
    fireEvent.click(screen.getByRole("button", { name: "Submit for approval" }));
    await waitFor(() => expect(posts.length).toBe(1));
    expect(posts[0]).toMatchObject({ items: [{ productId: id(100), cases: 2, loose: 3 }] });
  });
});

describe("Stock inward: suppliers", () => {
  const SUP = { id: id(200), name: "Real Beverages Ltd", phone: null, gstin: null };
  const run = (supplierPost: (body: { name: string }) => Response, who = OFFICE, suppliers: unknown[] = [SUP]) => {
    as(who); const posts: { name: string }[] = [];
    let current = [...suppliers];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const u = String(input);
      if (init?.method === "POST" && u.endsWith("/inventory/suppliers")) { const b = JSON.parse(String(init.body)); posts.push(b); const r = supplierPost(b); if (r.status === 201) current = [...current, { id: id(201), name: b.name, phone: null, gstin: null }]; return r; }
      if (u.includes("/products")) return json([prod(100, "Sample Soap")]);
      if (u.includes("/inventory/suppliers")) return json(current);
      return json({ items: [], total: 0 });
    });
    mount(<StockInwardPage />);
    return posts;
  };
  it("lists real suppliers only (the server never sends demo ones) and offers + Add supplier to staff who may enter inwards", async () => {
    run(() => json({}, 201));
    fireEvent.click((await screen.findAllByRole("button", { name: /New stock inward/ }))[0]!);
    const sel = await screen.findByLabelText("Supplier"); await waitFor(() => expect(within(sel).getAllByRole("option").map(o => o.textContent)).toContain("Real Beverages Ltd"));
    expect(screen.queryByText(/\[DEMO\]/)).toBeNull(); expect(screen.getByRole("button", { name: "+ Add supplier" })).toBeTruthy();
  });
  it("adds a supplier in place and selects it at once, without leaving the form", async () => {
    const posts = run(() => json({ id: id(201), name: "Fresh Cola Traders", phone: null, gstin: null }, 201));
    fireEvent.click((await screen.findAllByRole("button", { name: /New stock inward/ }))[0]!);
    fireEvent.click(await screen.findByRole("button", { name: "+ Add supplier" }));
    expect((screen.getByRole("button", { name: "Save supplier" }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("New supplier name"), { target: { value: "  Fresh Cola Traders " } });
    fireEvent.click(screen.getByRole("button", { name: "Save supplier" }));
    await waitFor(() => expect(posts).toEqual([{ name: "Fresh Cola Traders" }]));
    await waitFor(() => expect((screen.getByLabelText("Supplier") as HTMLSelectElement).value).toBe(id(201)));
    expect(screen.queryByLabelText("New supplier name")).toBeNull(); expect(screen.getAllByText("New stock inward").length).toBeGreaterThan(0);   // still on the inward form
  });
  it("a duplicate is refused with the server's message and the form stays open", async () => {
    run(() => json({ code: "SUPPLIER_EXISTS", message: "Real Beverages Ltd is already a supplier" }, 409));
    fireEvent.click((await screen.findAllByRole("button", { name: /New stock inward/ }))[0]!);
    fireEvent.click(await screen.findByRole("button", { name: "+ Add supplier" }));
    fireEvent.change(screen.getByLabelText("New supplier name"), { target: { value: "real beverages ltd" } });
    fireEvent.click(screen.getByRole("button", { name: "Save supplier" }));
    expect(await screen.findByText(/already a supplier/)).toBeTruthy();
  });
  it("staff without inventory:write do not see + Add supplier", async () => {
    as({ ...OFFICE, permissions: ["inventory:read"] });
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ items: [], total: 0 }));
    mount(<StockInwardPage />);
    await screen.findByText("Stock Inward");
    expect(screen.queryByRole("button", { name: "+ Add supplier" })).toBeNull();
  });
});

describe("Salesman My Stock", () => {
  it("shows only the assigned vehicle's stock", async () => {
    as(SALES);
    const flow = [{ productId: id(1), productCode: "SOAP-1", productName: "Sample Soap", piecesPerCase: 12, loaded: 21, unloaded: 0, sold: 4, returned: 0, damaged: 0, adjusted: 0, currentPieces: 17, committedPieces: 0, availablePieces: 17 }];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (u) => String(u).includes("/my-stock/movements")
      ? json({ items: [{ id: id(5), createdAt: "2026-11-14T10:00:00Z", movementType: "VEHICLE_LOAD_IN", quantityDeltaPieces: 21, referenceType: "VEHICLE_LOAD", productName: "Sample Soap", productCode: "SOAP-1" }], total: 1 })
      : json({
        vehicle: { id: id(700), vehicleName: "Tempo 1", registrationNumber: "TN 01 AA 1", locationId: id(901) },
        items: [row({ location: "Vehicle TN 01 AA 1", loadedPieces: 21, soldPieces: 4, totalPieces: 17, cases: 1, loosePieces: 8, openingPieces: 0 })], summary, recent: [], flow,
      }));
    mount(<MyStockPage />);
    expect(await screen.findByText(/Tempo 1/)).toBeTruthy();
    expect(screen.getAllByText("Sample Soap").length).toBeGreaterThan(0);
    expect(screen.queryByText(/₹|price/i)).toBeNull();
    fireEvent.click(screen.getByRole("tab", { name: /Movement history/ }));
    expect(await screen.findByText("Loaded onto vehicle")).toBeTruthy();
  });

  it("explains when no vehicle is assigned", async () => {
    as(SALES);
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ vehicle: null, items: [], summary: { products: 0, outOfStock: 0, low: 0, totalPieces: 0 }, recent: [], flow: [] }));
    mount(<MyStockPage />);
    expect(await screen.findByText("No vehicle assigned")).toBeTruthy();
  });
});

describe("Customer availability", () => {
  it("shows Available or Out of stock and never a quantity", async () => {
    as(CUSTOMER);
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => (String(input).includes("/inventory/availability")
      ? json([{ productId: id(1), status: "AVAILABLE" }, { productId: id(2), status: "OUT_OF_STOCK" }]) : json([prod(1, "Soap"), prod(2, "Shampoo")])));
    mount(<ProductsPage />);
    await screen.findByText("Soap");
    expect(await screen.findByText("Available")).toBeTruthy();
    expect(screen.getByText("Out of stock")).toBeTruthy();
    expect(document.body.textContent).not.toMatch(/pieces in|on hand|available pieces/i);
  });

  it("staff do not call the availability endpoint", async () => {
    as(OFFICE);
    const urls: string[] = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => { urls.push(String(input)); return json([]); });
    mount(<ProductsPage />);
    await screen.findByText(/No products yet|No products match/);
    expect(urls.some(u => u.includes("/inventory/availability"))).toBe(false);
  });
});

describe("Godown stock and order reservations", () => {
  it("shows how much is reserved for confirmed orders and how much is still available", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ items: [row({ reservedPieces: 6, availablePieces: 15 })], total: 1, summary }));
    mount(<GodownStockPage />);
    const r = (await screen.findByText("Sample Soap")).closest("article")!;
    expect(r.querySelector(".x-sc-tile--res")!.textContent).toContain("Reserved Stock6 pieces");
    expect(r.querySelector(".x-sc-tile--avail")!.textContent).toContain("Available Stock1 case+ 6 pieces15 pieces");
  });
});
