import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { InvoiceEditorPage } from "../features/invoices/InvoiceEditorPage.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const U = "00000000-0000-4000-8000-0000000000";
const id = (n: number) => `${U}${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const OFFICE = { role: "OFFICE_STAFF", permissions: ["invoice:read", "invoice:manage", "invoice:share", "order:read", "agency:read"] };
const ADMIN = { role: "ADMIN", permissions: [...OFFICE.permissions, "invoice:cancel"] };
const CUSTOMER = { role: "CUSTOMER", permissions: ["invoice:read", "invoice:share", "order:read"] };
const as = (u: { role: string; permissions: string[] }) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, ...u } as never });
const qc = () => new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } });
const mount = (ui: React.ReactNode, at = "/") => render(<QueryClientProvider client={qc()}><ToastProvider><MemoryRouter initialEntries={[at]}>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);

const AGENCY = { displayName: "SRS Agencies", legalName: "SRS Agencies", addressLine1: "Vayakkadu", city: "Sankagiri", state: "Tamil Nadu", postalCode: "637301", phone: "9865882977", email: "srs@example.com", gstin: "33BBUPK9981Q1ZC", fssaiNumber: null, upiId: "kumarsrs2977@oksbi", invoiceDeclaration: "We certify the goods are as described." };
import { reconcile } from "../lib/qty.ts";


let calls: { url: string; method: string; body?: string }[] = [];
const serve = (handler: (url: string, method: string, body?: string) => unknown) => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
  const url = String(u), method = init?.method ?? "GET", body = typeof init?.body === "string" ? init.body : undefined;
  calls.push({ url, method, body });
  const r = handler(url, method, body);
  return json(r ?? { code: "NOT_FOUND", message: "no" }, r ? 200 : 404);
});
beforeEach(() => {
  cleanup(); localStorage.clear(); calls = [];
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
  vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ code: "NOT_FOUND", message: "no" }, 404));
});
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

const SHOP = { id: id(20), shopName: "Sri Venkateswara Super Market and General Stores Annex", ownerName: "Venkatesan Ramasamy", customerCode: "CUS-100000000123", phone: "9876543210", city: "Salem", routeId: id(31), routeName: "Salem North", routeCode: "R001" };
const FILE = id(77);
const PRODUCT = { productId: id(10), productCode: "COKE125", name: "Coca-Cola Original Taste 1.25 Litre Pet Bottle", hsnCode: null, piecesPerCase: 12, ratePerCase: "480.00", brand: "Coca-Cola", imageFileId: FILE, sellablePieces: 600 };
const NOPIC = { ...PRODUCT, productId: id(11), productCode: "SPR125", name: "Sprite 1.25 Litre", brand: "Coca-Cola", imageFileId: null };
const ROUTES = [{ id: id(31), name: "Salem North", code: "R001", active: true, stopCount: 0, customerCount: 1, salesmanNames: [] }, { id: id(32), name: "Attur", code: "R002", active: true, stopCount: 0, customerCount: 0, salesmanNames: [] }, { id: id(33), name: "Closed", code: "R003", active: false, stopCount: 0, customerCount: 0, salesmanNames: [] }];
const VEHICLES = [{ id: id(41), registrationNumber: "TN 30 AB 1234", vehicleName: "Tata Ace", active: true, locationId: null, salesmanId: null, salesmanName: null, totalPieces: 0, productCount: 0 },
  { id: id(42), registrationNumber: "TN 30 ZZ 9999", vehicleName: "Retired Van", active: false, locationId: null, salesmanId: null, salesmanName: null, totalPieces: 0, productCount: 0 }];
const handler = (u: string) => u.includes("/invoices/lookup/customers") ? [SHOP] : u.includes("/invoices/lookup/products") ? [PRODUCT, NOPIC] : u.includes("/routes") ? ROUTES : u.includes("/inventory/vehicles") ? VEHICLES : null;
const mountNew = () => { as(OFFICE); serve(handler); return mount(<Routes><Route path="/invoices/new" element={<InvoiceEditorPage />} /></Routes>, "/invoices/new"); };
const lookups = () => calls.filter(c => c.url.includes("/invoices/lookup/customers"));

describe("Create Bill: shop search", () => {
  it("shows no shops (and fetches none) until something is typed", async () => {
    mountNew(); await screen.findByTestId("shop-hint");
    expect(screen.queryByRole("list", { name: "Shops" })).toBeNull(); expect(screen.queryByText(/Sri Venkateswara/)).toBeNull(); expect(lookups()).toHaveLength(0);
    expect((await screen.findByLabelText("Route") as HTMLSelectElement).textContent).toMatch(/All Routes/);
  });
  it.each([["shop name", "venkateswara"], ["owner name", "ramasamy"], ["phone", "98765"], ["customer ID", "CUS-100000000123"]])("searches by %s", async (_n, term) => {
    mountNew(); fireEvent.change(await screen.findByLabelText("Find a shop"), { target: { value: term } });
    expect(await screen.findByRole("button", { name: /Sri Venkateswara/ })).toBeTruthy();
    await waitFor(() => expect(new URL(lookups().at(-1)!.url, "http://x").searchParams.get("search")).toBe(term));
  });
  it("sends the route with the search, lists only active routes, and Clear resets both", async () => {
    mountNew();
    const route = await screen.findByLabelText("Route") as HTMLSelectElement;
    await waitFor(() => expect(Array.from(route.options).map(o => o.textContent)).toEqual(expect.arrayContaining(["All Routes", "Salem North (R001)", "Attur (R002)"])));
    expect(Array.from(route.options).some(o => /Closed/.test(o.textContent ?? ""))).toBe(false);
    fireEvent.change(screen.getByLabelText("Find a shop"), { target: { value: "sri" } });
    await screen.findByRole("button", { name: /Sri Venkateswara/ });
    expect(new URL(lookups().at(-1)!.url, "http://x").searchParams.get("routeId")).toBeNull();            // All Routes
    fireEvent.change(route, { target: { value: id(31) } });
    await waitFor(() => { const p = new URL(lookups().at(-1)!.url, "http://x").searchParams; expect([p.get("search"), p.get("routeId")]).toEqual(["sri", id(31)]); });
    fireEvent.click(screen.getByRole("button", { name: "Clear" }));
    await waitFor(() => expect(screen.getByTestId("shop-hint")).toBeTruthy());
    expect((screen.getByLabelText("Find a shop") as HTMLInputElement).value).toBe(""); expect((screen.getByLabelText("Route") as HTMLSelectElement).value).toBe("");
  });
  it("shows the chosen shop as a labelled summary (name, contact, phone, ID, route) that can wrap", async () => {
    mountNew(); fireEvent.change(await screen.findByLabelText("Find a shop"), { target: { value: "sri" } });
    fireEvent.click(await screen.findByRole("button", { name: /Sri Venkateswara/ }));
    const card = await screen.findByTestId("shop-summary");
    expect(within(card).getByText(SHOP.shopName)).toBeTruthy();
    for (const [label, value] of [["Contact / owner", "Venkatesan Ramasamy"], ["Phone", "9876543210"], ["Customer ID", "CUS-100000000123"], ["Route", "Salem North (R001)"]]) {
      const dt = within(card).getByText(label); expect(dt.nextElementSibling?.textContent).toBe(value);
    }
    expect(card.className).toContain("x-shop-card");   // the stylesheet gives it min-width:0 + overflow-wrap so long names wrap normally
    fireEvent.click(within(card).getByRole("button", { name: "Change" }));
    expect(await screen.findByLabelText("Find a shop")).toBeTruthy(); expect(screen.queryByTestId("shop-summary")).toBeNull();
  });
});

describe("Create Bill: vehicle", () => {
  it("lists active vehicles with names, offers No vehicle, never creates a vehicle", async () => {
    mountNew();
    const field = await screen.findByLabelText("Vehicle"); expect(field.textContent).toBe("No vehicle"); fireEvent.click(field);
    const list = await screen.findByRole("listbox", { name: "Vehicles" });
    await waitFor(() => expect(within(list).getByText("TN 30 AB 1234")).toBeTruthy());
    expect(within(list).getByText("Tata Ace")).toBeTruthy(); expect(within(list).queryByText("TN 30 ZZ 9999")).toBeNull(); expect(within(list).getByText("No vehicle")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Search vehicles"), { target: { value: "ace" } });
    expect(within(list).getAllByRole("option")).toHaveLength(2);   // No vehicle + the matching one
    fireEvent.click(within(list).getByRole("option", { name: /TN 30 AB 1234/ }));
    await waitFor(() => expect(screen.getByLabelText("Vehicle").textContent).toBe("TN 30 AB 1234 · Tata Ace"));
    fireEvent.click(screen.getByLabelText("Vehicle"));
    fireEvent.click(within(await screen.findByRole("listbox", { name: "Vehicles" })).getByRole("option", { name: "No vehicle" }));
    await waitFor(() => expect(screen.getByLabelText("Vehicle").textContent).toBe("No vehicle"));
    expect(calls.filter(c => c.method !== "GET")).toHaveLength(0);
  });
});

describe("Create Bill: product cards", () => {
  it("shows the stored picture request, a neutral fallback without one, full details and two distinct buttons", async () => {
    mountNew(); fireEvent.change(await screen.findByLabelText("Add a product"), { target: { value: "litre" } });
    const hits = await screen.findAllByTestId("product-hit"); expect(hits).toHaveLength(2);
    expect(within(hits[0]!).getByText(PRODUCT.name)).toBeTruthy();
    expect(within(hits[0]!).getByText(/COKE125 · Coca-Cola · 12 pieces per case/)).toBeTruthy();
    expect(within(hits[0]!).getByText(/Approved Rs\.480\.00 per case · 50 cases \(600 pieces\) in the godown/)).toBeTruthy();
    await waitFor(() => expect(calls.some(c => (c.url + (c.body ?? "")).includes(FILE))).toBe(true));   // the real stored file is requested
    expect(within(hits[1]!).queryByRole("img")).toBeNull();                                                // no dummy picture
    const add = within(hits[0]!).getByRole("button", { name: "Add" }), comp = within(hits[0]!).getByRole("button", { name: /Add as complementary/ });
    expect(add.className).toContain("x-btn-add"); expect(comp.className).toContain("x-btn-comp"); expect(add.className).not.toContain("x-btn-comp");
  });
  it("complementary lines are free and carry no rate", async () => {
    mountNew(); fireEvent.change(await screen.findByLabelText("Add a product"), { target: { value: "sprite" } });
    fireEvent.click((await screen.findAllByRole("button", { name: /Add as complementary/ }))[1]!);
    const lineCard = await screen.findByTestId("invoice-line");
    expect(within(lineCard).getByText(/Complementary/)).toBeTruthy(); expect(within(lineCard).queryByLabelText(/Case rate for/)).toBeNull();
  });
});

describe("Create Bill: the combined Qty field and the godown stock", () => {
  const addCoke = async () => {
    mountNew(); fireEvent.change(await screen.findByLabelText("Add a product"), { target: { value: "coke" } });
    fireEvent.click((await screen.findAllByRole("button", { name: "Add" }))[0]!);
    const q = await screen.findByLabelText("Qty for " + PRODUCT.name) as HTMLInputElement;
    expect(q.value).toBe("1");                                  // a new line starts at one case
    return q;
  };
  const hint = () => screen.getByTestId("qty-hint").textContent;
  it.each([["3", "3 cases = 36 pieces"], ["0.03", "0 cases + 3 pieces = 3 pieces"], ["5.02", "5 cases + 2 pieces = 62 pieces"], ["10.11", "10 cases + 11 pieces = 131 pieces"]])("12 per case: %s reads as %s", async (typed, expected) => {
    const q = await addCoke(); fireEvent.change(q, { target: { value: typed } });
    expect(hint()).toBe(expected); expect(q.value).toBe(typed);   // what was typed is kept exactly
  });
  it.each([["0.12", /fewer than the pack size \(12\)/], ["1.14", /Enter 2\.02 instead/], ["-3", /cannot be negative/], ["0", /greater than zero/], ["1.2.3", /cases\.pieces/], ["abc", /cases\.pieces/], ["", /Enter a quantity/]])("rejects %j with a clear message", async (typed, message) => {
    const q = await addCoke(); fireEvent.change(q, { target: { value: typed } });
    expect(hint()).toMatch(message); expect(q.getAttribute("aria-invalid")).toBe("true");
  });
  it("warns when the quantity is more than the 50 cases (600 pieces) in the godown, and clears when reduced", async () => {
    const q = await addCoke(); fireEvent.change(q, { target: { value: "53" } });
    expect((await screen.findByTestId("qty-hint")).textContent).toBe("Only 50 cases (600 pieces) in the godown");
    expect(screen.getByTestId("invoice-line").className).toContain("bad");
    fireEvent.change(q, { target: { value: "40" } });
    await waitFor(() => expect(hint()).toBe("40 cases = 480 pieces"));
    fireEvent.change(q, { target: { value: "49.11" } });          // 49 cases + 11 pieces = 599 pieces: still within stock
    expect(hint()).toBe("49 cases + 11 pieces = 599 pieces");
    fireEvent.change(q, { target: { value: "50.01" } });          // one piece too many
    expect(hint()).toBe("Only 50 cases (600 pieces) in the godown");
  });
});

describe("shared reconcile()", () => {
  const out = (c: string, l: string, per: number, av?: number) => { const r = reconcile(c, l, per, av); return [Number(r.cases || 0), Number(r.loose || 0), r.message] as const; };
  it.each([[12, "", "13", 1, 1], [12, "", "24", 2, 0], [12, "", "25", 2, 1], [24, "", "456", 19, 0], [40, "", "86", 2, 6], [1, "", "5", 5, 0], [24, "1", "456", 20, 0], [12, "2", "13", 3, 1]])("%i per case, %s cases + %s loose", (per, c, l, ec, el) => {
    expect(out(c, l, per)).toEqual([ec, el, null]);
  });
  it("is idempotent and never loses pieces", () => {
    for (const per of [1, 12, 24, 40]) for (const [c, l] of [["0", "97"], ["3", "55"], ["7", "0"]]) {
      const a = reconcile(c, l, per), b = reconcile(a.cases, a.loose, per);
      expect([b.cases, b.loose]).toEqual([a.cases, a.loose]); expect(Number(a.cases || 0) * per + Number(a.loose || 0)).toBe(Number(c) * per + Number(l));
    }
  });
  it("never produces a negative quantity", () => { const r = reconcile("-3", "-5", 12); expect(Number(r.cases || 0)).toBeGreaterThanOrEqual(0); expect(Number(r.loose || 0)).toBeGreaterThanOrEqual(0); });
  it("keeps a partial case exact and never rounds up", () => {
    expect(out("3", "", 12, 28)).toEqual([2, 4, expect.stringContaining("2 cases + 4 pieces (28 pieces)")]);
    expect(out("50", "", 12, 600)[2]).toBeNull(); expect(out("51", "", 12, 600)).toEqual([50, 0, "Only 50 cases (600 pieces) are available in the godown. Requested quantity exceeds available stock."]);
  });
});
