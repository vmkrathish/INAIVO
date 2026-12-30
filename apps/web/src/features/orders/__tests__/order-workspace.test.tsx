import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes, useLocation } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { Guard } from "../../../app.tsx";
import { CreateBillPage } from "../CreateBillPage.tsx";
import { ShopPage } from "../ShopPage.tsx";
import { stockText } from "../OrderWorkspace.tsx";
import { z } from "zod";
import { CatalogueItem } from "@inaivo/contracts";
import { wholeCatalogue } from "../../invoices/ProductCarousel.tsx";

// The multi-product workflow: select SEVERAL products first, then enter cases and loose pieces for all of them in one table, review the server's amounts, Submit Order.
// Nothing here may invoice, take a payment, choose a vehicle, reserve or deduct stock, or send a price.

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const HILL = { id: U(2), customerCode: "CUS-0002", shopName: "Hill Shop", ownerName: "Mani", city: "Kallakurichi", phone: "9000000002" };
const mk = (n: number, name: string, per: number, price: string, over: Record<string, unknown> = {}) => ({ productId: U(n), productCode: `P-${n}`, name, brand: "Acme", imageFileId: null, priced: true, casePieces: per, caseLabel: "Case",
  availability: "AVAILABLE", orderablePieces: 1000, units: [{ id: U(n + 1), unitCode: "CASE", displayName: "Case", pieceQuantity: per, unitPrice: price }, { id: U(n + 2), unitCode: "PIECE", displayName: "Piece", pieceQuantity: 1, unitPrice: "10.00" }], ...over });
const CATALOGUE = [mk(10, "Club Soda", 12, "120.00"), mk(20, "Mango Juice", 24, "480.00"), mk(30, "Gone Cola", 12, "100.00", { availability: "OUT_OF_STOCK", orderablePieces: 0 })];

vi.setConfig({ testTimeout: 20_000 });
const calls: { url: string; method: string; body: any; headers: Record<string, string> }[] = [];
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
let submits = 0;
let drafts: any[] = [];   // the server's order_drafts, in memory
let keepDrafts = false;
const stub2keep = () => { keepDrafts = true; stub(); keepDrafts = false; };
function stub() {
  calls.length = 0; submits = 0; if (!keepDrafts) drafts = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
    const u = String(url).replace(/^.*\/api\/v1/, ""), method = String(init?.method ?? "GET"), path = u.split("?")[0]!;
    const hdrs: Record<string, string> = {}; new Headers(init?.headers).forEach((v, k) => { hdrs[k] = v; });
    calls.push({ url: u, method, body: init?.body ? JSON.parse(String(init.body)) : undefined, headers: hdrs });
    if (path === "/orders/flow") return json({ enabled: true });
    if (path === "/orders/customer-picker") return json([HILL]);
    if (path === "/orders/catalogue") { const q = (new URLSearchParams(u.split("?")[1]).get("search") ?? "").toLowerCase(); return json(CATALOGUE.filter(p => `${p.name} ${p.productCode}`.toLowerCase().includes(q))); }
    if (method === "POST" && path === "/orders/quote") {
      const lines = (JSON.parse(String(init!.body)).items as any[]).map(i => { const p = CATALOGUE.find(x => x.productId === i.productId)!, un = p.units.find(x => x.id === i.packagingOptionId)!;
        return { productId: i.productId, packagingOptionId: i.packagingOptionId, quantity: i.quantity, pieces: i.quantity * un.pieceQuantity, unitPrice: un.unitPrice, lineTotal: (i.quantity * Number(un.unitPrice)).toFixed(2), name: p.name, code: p.productCode }; });
      const sub = lines.reduce((a, l) => a + Number(l.lineTotal), 0);
      return json({ lines, productCount: new Set(lines.map(l => l.productId)).size, totalPieces: lines.reduce((a, l) => a + l.pieces, 0), subtotal: sub.toFixed(2), unpricedLines: 0, discount: { state: "NONE", type: null, value: null, amount: null }, finalAmount: sub.toFixed(2) });
    }
    if (method === "POST" && path === "/orders") { submits++; return json({ id: U(50), orderNumber: "ORD-2612-00077", orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-17T05:00:00Z", customerId: HILL.id, shopName: "Hill Shop",
      subtotal: "1000.00", grandTotal: "1000.00", salesmanId: null, salesmanName: null, lineCount: 2, pieces: 48, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null, sourceLocation: null, items: [], fulfilments: [], invoice: null, reservationEvents: [] }, 201); }
    if (path === "/order-drafts" && method === "GET") return json(drafts.filter(d => d.status === "DRAFT").map(({ lines, ...d }) => ({ ...d, pieces: lines.reduce((n: number, l: any) => n + l.quantity * l.unitPieces, 0) })));
    if (path === "/order-drafts" && method === "POST") {
      const b = JSON.parse(String(init!.body)), d = { id: U(70 + drafts.length), status: "DRAFT", rev: 1, customerId: b.customerId ?? null, shopName: b.customerId ? "Hill Shop" : null, customerCode: b.customerId ? "CUS-0002" : null, notes: b.notes ?? null, orderId: null, orderNumber: null,
        createdAt: "2026-12-18T05:00:00Z", updatedAt: "2026-12-18T05:00:00Z", submittedAt: null, lineCount: b.items.length, blocker: null, lines: b.items.map((i: any) => { const p = CATALOGUE.find(x => x.productId === i.productId)!, un = p.units.find(x => x.id === i.packagingOptionId)!; return { ...i, productCode: p.productCode, productName: p.name, unitCode: un.unitCode, unitName: un.displayName, unitPieces: un.pieceQuantity }; }) };
      drafts.push(d); return json(d, 201);
    }
    const dm = path.match(/^\/order-drafts\/([^/]+)(\/submit)?$/);
    if (dm) {
      const d = drafts.find(x => x.id === dm[1]);
      if (!d) return json({ code: "NOT_FOUND", message: "Draft not found" }, 404);
      if (dm[2] && method === "POST") { submits++; d.status = "SUBMITTED"; return json({ id: U(50), orderNumber: "ORD-2612-00078", orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-18T05:00:00Z", customerId: HILL.id, shopName: "Hill Shop", subtotal: "1000.00", grandTotal: "1000.00", salesmanId: null, salesmanName: null, lineCount: 2, pieces: 48, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null, sourceLocation: null, items: [], fulfilments: [], invoice: null, reservationEvents: [], replayed: false }, 201); }
      if (method === "GET") return json(d);
      if (method === "PUT") { const b = JSON.parse(String(init!.body)); Object.assign(d, { rev: d.rev + 1, customerId: b.customerId ?? null, notes: b.notes ?? null, lineCount: b.items.length, lines: b.items.map((i: any) => { const p = CATALOGUE.find(x => x.productId === i.productId)!, un = p.units.find(x => x.id === i.packagingOptionId)!; return { ...i, productCode: p.productCode, productName: p.name, unitCode: un.unitCode, unitName: un.displayName, unitPieces: un.pieceQuantity }; }) }); return json(d); }
      if (method === "DELETE") { d.status = "DISCARDED"; return new Response(null, { status: 204 }); }
    }
    return json({ code: "NOT_STUBBED", message: `not stubbed: ${method} ${path}` }, 404);
  });
}
const login = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: role as never, permissions, mustChangePassword: false } });
const Where = () => <span data-testid="where">{useLocation().pathname}</span>;
const open = (path: string) => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[path]}><Where />
  <Routes><Route path="/create-bill" element={<Guard anyOf={["order:place", "order:create"]}><CreateBillPage /></Guard>} /><Route path="/shop" element={<Guard anyOf={["order:place"]}><ShopPage /></Guard>} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
const STAFF = ["order:read", "order:manage", "order:create", "catalogue:read"], SALES = ["order:read", "order:create", "catalogue:read"], CUSTOMER = ["order:read", "order:place", "catalogue:read"];
const select = async (name: string) => fireEvent.click(await screen.findByLabelText(new RegExp(`^(Select|Add) ${name}$`)));
const qty = async (name: string, cases: string, loose?: string) => { fireEvent.change(await screen.findByLabelText(`Cases of ${name}`), { target: { value: cases } }); if (loose !== undefined) fireEvent.change(screen.getByLabelText(`Loose pieces of ${name}`), { target: { value: loose } }); };
const pickShop = async () => { fireEvent.change(screen.getByLabelText(/Order for/), { target: { value: "hill" } }); fireEvent.click(await screen.findByText("Hill Shop")); await screen.findByTestId("picked-customer"); };
const POSTS = () => calls.filter(c => c.method === "POST" && c.url === "/orders");

beforeEach(() => localStorage.clear());
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("Create Bill: select several products first, then quantities", () => {
  for (const [role, perms] of [["ADMIN", STAFF], ["OFFICE_STAFF", STAFF], ["SALESMAN", SALES]] as const) {
    it(`${role}: two products are selected before any quantity is typed, then both go in ONE order as SUBMITTED`, async () => {
      login(role, [...perms]); stub(); open("/create-bill");
      await select("Club Soda"); await select("Mango Juice");                               // no quantity has been entered yet
      expect(screen.getAllByTestId("cart-row")).toHaveLength(2);
      expect(screen.getAllByTestId("product-card").filter(c => c.getAttribute("data-selected") === "true")).toHaveLength(2);
      expect(screen.getByText(/2 selected/)).toBeTruthy();
      await qty("Club Soda", "2", "3"); await qty("Mango Juice", "1");
      await pickShop();
      await waitFor(() => expect(screen.getByTestId("quote-final").textContent).toMatch(/750\.00/));      // 2 x 120 + 3 x 10 + 1 x 480, all priced by the server
      fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
      await waitFor(() => expect(POSTS()).toHaveLength(1));
      const post = POSTS()[0]!;
      expect(post.body.customerId).toBe(HILL.id);
      expect(post.body.items).toEqual([{ productId: U(10), packagingOptionId: U(11), quantity: 2 }, { productId: U(10), packagingOptionId: U(12), quantity: 3 }, { productId: U(20), packagingOptionId: U(21), quantity: 1 }]);
      expect(post.headers["idempotency-key"]).toBeTruthy();
      expect(JSON.stringify(post.body)).not.toMatch(/price|total|discount|amount/i);
      expect((await screen.findByTestId("order-status")).textContent).toBe("Status: SUBMITTED");
      expect(calls.some(c => /invoice|payment|vehicle|reserv|\/sales/.test(c.url))).toBe(false);
    });
  }

  it("the cart shows pieces per case, the converted total and the server's line total for each product; a product can be removed", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    await select("Club Soda"); await select("Mango Juice"); await pickShop();
    await qty("Club Soda", "2", "3"); await qty("Mango Juice", "1");
    const rows = screen.getAllByTestId("cart-row");
    expect(within(rows[0]!).getByText(/1 case = 12 pieces/)).toBeTruthy();
    expect(within(rows[0]!).getByTestId("row-pieces").textContent).toMatch(/27/);
    await waitFor(() => expect(within(rows[0]!).getByTestId("line-total").textContent).toMatch(/270\.00/));       // 2 x 120 + 3 x 10, both from the server's lines
    expect(within(rows[1]!).getByTestId("row-pieces").textContent).toMatch(/24/);
    fireEvent.click(screen.getByRole("button", { name: "Remove Mango Juice" }));
    expect(screen.getAllByTestId("cart-row")).toHaveLength(1);
    expect((screen.getByRole("button", { name: "Select Mango Juice" }) as HTMLButtonElement).disabled).toBe(false);                 // and it is selectable again
  });

  it("Create Bill: Select adds a product once and reads Selected; the card never increments; search and removal behave", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    await select("Club Soda");
    const picked = () => screen.getByRole("button", { name: "Club Soda selected" }) as HTMLButtonElement;
    expect(picked().disabled).toBe(true); expect(picked().textContent).toBe("Selected ✓");
    fireEvent.click(picked());
    expect(screen.getAllByTestId("cart-row")).toHaveLength(1);
    expect((screen.getByLabelText("Cases of Club Soda") as HTMLInputElement).value).toBe("");
    fireEvent.change(screen.getByPlaceholderText(/Search by product name/), { target: { value: "zzz" } });
    expect(screen.queryAllByTestId("product-card")).toHaveLength(0);
    fireEvent.change(screen.getByPlaceholderText(/Search by product name/), { target: { value: "" } });
    expect(picked().disabled).toBe(true);
    fireEvent.click(screen.getByRole("button", { name: "Remove Club Soda" }));
    expect(screen.queryByTestId("cart-row")).toBeNull();
    expect((screen.getByRole("button", { name: "Select Club Soda" }) as HTMLButtonElement).disabled).toBe(false);
  });

  it("a search that hides a selected product does not drop it from the cart", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    await select("Club Soda"); await qty("Club Soda", "1");
    fireEvent.change(screen.getByPlaceholderText(/Search by product name/), { target: { value: "mango" } });
    await select("Mango Juice");
    expect(screen.getAllByTestId("cart-row")).toHaveLength(2);
    expect((screen.getByLabelText("Cases of Club Soda") as HTMLInputElement).value).toBe("1");
  });

  it("an out-of-stock product cannot be selected for a customer's order; a product with no quantity cannot be submitted", async () => {
    login("CUSTOMER", CUSTOMER); stub(); open("/shop");
    expect((await screen.findByRole("button", { name: "Select Gone Cola" }) as HTMLButtonElement).disabled).toBe(true);
    await select("Club Soda");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    expect(await screen.findByText(/Club Soda: Enter cases or loose pieces/)).toBeTruthy();
    expect(POSTS()).toHaveLength(0);
  });

  it("no invoice, payment or vehicle control exists anywhere in the ordering workflow (the only draft is an ORDER draft)", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    await select("Club Soda"); await qty("Club Soda", "1"); await pickShop();
    const text = document.body.textContent ?? "";
    expect(text).not.toMatch(/Payment received|Payment method|Issue invoice|Select vehicle|Vehicle|Save as invoice draft/i);
    expect(screen.getAllByRole("button", { name: /submit order/i })).toHaveLength(1);              // the one primary action
  });

  it("a double click on Submit Order sends one request", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    await select("Club Soda"); await qty("Club Soda", "1"); await pickShop();
    await waitFor(() => expect(screen.getByTestId("quote-final")).toBeTruthy());
    const b = screen.getByRole("button", { name: "Submit Order" }); fireEvent.click(b); fireEvent.click(b);
    await screen.findByTestId("order-success");
    expect(submits).toBe(1);
  });

  it("shows the four steps, a sticky mobile cart bar with the count and server total, and a success page with the order number", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    expect((await screen.findByLabelText("Order steps")).textContent).toMatch(/Customer.*Products.*Quantities.*Review & submit/);
    await select("Club Soda"); await qty("Club Soda", "1"); await pickShop();
    await waitFor(() => expect(screen.getByTestId("sticky-bar").textContent).toMatch(/1 product.*120/));
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    expect((await screen.findByTestId("order-success")).textContent).toMatch(/ORD-2612-00077/);
  });
});

describe("customer Shop is separate from staff Create Bill", () => {
  it("a customer orders for their own account from /shop: no customer is chosen, none is sent, several products go in one order", async () => {
    login("CUSTOMER", CUSTOMER); stub(); open("/shop");
    expect(screen.getByLabelText("Order steps").textContent).not.toMatch(/Customer/);
    expect(screen.queryByLabelText(/Order for/)).toBeNull();
    await select("Club Soda"); await select("Mango Juice"); await qty("Club Soda", "1"); await qty("Mango Juice", "2");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    await waitFor(() => expect(POSTS()).toHaveLength(1));
    expect(POSTS()[0]!.body.customerId).toBeUndefined();
    expect(POSTS()[0]!.body.items).toHaveLength(2);
    expect(calls.some(c => c.url.startsWith("/orders/customer-picker"))).toBe(false);
    expect((await screen.findByTestId("order-status")).textContent).toBe("Status: SUBMITTED");
    expect(screen.getByText("My Orders")).toBeTruthy();
  });

  it("a customer who opens Create Bill is sent to their Shop, and a salesman cannot open the Shop", async () => {
    login("CUSTOMER", CUSTOMER); stub(); open("/create-bill");
    await waitFor(() => expect(screen.getByTestId("where").textContent).toBe("/shop"));
    cleanup(); useAuth.getState().clear(); login("SALESMAN", SALES); stub(); open("/shop");
    expect(screen.queryByRole("button", { name: "Select Club Soda" })).toBeNull();
  });

  it("the customer's cart is remembered between visits and emptied after the order", async () => {
    login("CUSTOMER", CUSTOMER); stub(); open("/shop");
    await select("Club Soda"); await qty("Club Soda", "2");
    cleanup(); stub(); open("/shop");
    expect((await screen.findByLabelText("Cases of Club Soda") as HTMLInputElement).value).toBe("2");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    await screen.findByTestId("order-success");
    expect(JSON.parse(localStorage.getItem(`inaivo.shop.v2.${U(99)}`) ?? "{}")).toEqual({});
  });
  it("a cart never shows up for a different signed-in account on the same browser", async () => {
    login("CUSTOMER", CUSTOMER); stub(); open("/shop");
    await select("Club Soda"); await qty("Club Soda", "2");
    cleanup(); useAuth.getState().clear();
    login("CUSTOMER", CUSTOMER); useAuth.setState({ user: { ...useAuth.getState().user!, id: U(98) } }); stub(); open("/shop");
    await select("Club Soda");
    expect((await screen.findByLabelText("Cases of Club Soda") as HTMLInputElement).value).toBe("");
    cleanup(); useAuth.getState().clear(); login("CUSTOMER", CUSTOMER); stub(); open("/shop");
    expect((await screen.findByLabelText("Cases of Club Soda") as HTMLInputElement).value).toBe("2");
  });
  it("matching products sit in one sideways-scrolling row, and each card shows code, brand, pieces per case, approved case price and stock in cases and pieces", async () => {
    login("CUSTOMER", CUSTOMER); stub(); open("/shop");
    const row = await screen.findByTestId("product-scroller");
    expect(row.className).toContain("x-hscroll");
    expect(within(row).getAllByTestId("product-card")).toHaveLength(3);
    const card = within(row).getAllByTestId("product-card")[0]!;
    expect(within(card).getByText("Code: P-10")).toBeTruthy();
    expect(within(card).getByText("Brand: Acme")).toBeTruthy();
    expect(within(card).getByText("12 pieces per case")).toBeTruthy();
    expect(card.textContent).toContain("Approved case price: ₹120.00");
    expect(within(card).getByTestId("card-stock").textContent).toBe("Available to order: 83 cases + 4 pieces (1,000 pieces)");
    expect(screen.queryByRole("button", { name: /^Add/ })).toBeNull();
    expect(screen.queryByText(/complementary/i)).toBeNull();
  });

  it("the same Select control selects and deselects, never creating a second cart line", async () => {
    login("CUSTOMER", CUSTOMER); stub(); open("/shop");
    await select("Club Soda");
    expect(screen.getAllByLabelText("Cases of Club Soda")).toHaveLength(1);
    fireEvent.click(await screen.findByRole("button", { name: "Deselect Club Soda" }));
    await waitFor(() => expect(screen.queryByLabelText("Cases of Club Soda")).toBeNull());
    await select("Club Soda"); await select("Mango Juice");
    expect(screen.getAllByLabelText(/^Cases of /)).toHaveLength(2);
  });

  it("stockText reads cases first and keeps the piece total", () => {
    expect(stockText(12480, 12)).toBe("1,040 cases (12,480 pieces)");
    expect(stockText(12, 12)).toBe("1 case (12 pieces)");
    expect(stockText(5, null)).toBe("5 pieces");
  });
  it("Save as draft sends the cart to /order-drafts (no prices), creates no order, and shows the draft in the list", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    await select("Club Soda"); await qty("Club Soda", "2", "3"); await pickShop();
    fireEvent.click(screen.getByRole("button", { name: "Save as draft" }));
    await screen.findByTestId("draft-banner");
    const post = calls.find(c => c.method === "POST" && c.url === "/order-drafts")!;
    expect(post.body.customerId).toBe(HILL.id);
    expect(post.body.items).toEqual([{ productId: U(10), packagingOptionId: U(11), quantity: 2 }, { productId: U(10), packagingOptionId: U(12), quantity: 3 }]);
    expect(JSON.stringify(post.body)).not.toMatch(/price|total|discount/i);
    expect(post.headers["idempotency-key"]).toBeTruthy();
    expect(POSTS()).toHaveLength(0);                                                                   // nothing was ordered
    expect((await screen.findAllByTestId("draft-row")).length).toBe(1);
    fireEvent.click(screen.getByRole("button", { name: "Save draft" }));                                // saving again updates the same draft
    await waitFor(() => expect(calls.some(c => c.method === "PUT" && c.url === `/order-drafts/${U(70)}`)).toBe(true));
    expect(drafts).toHaveLength(1);
    expect(calls.find(c => c.method === "PUT")!.body.rev).toBe(1);
  });

  it("saving a draft needs at least one quantity, and sends nothing without it", async () => {
    login("CUSTOMER", CUSTOMER); stub(); open("/shop");
    await select("Club Soda");
    fireEvent.click(screen.getByRole("button", { name: "Save as draft" }));
    expect(await screen.findByText(/Enter a quantity for at least one product/)).toBeTruthy();
    expect(calls.some(c => c.url === "/order-drafts" && c.method === "POST")).toBe(false);
  });

  it("a saved draft can be reopened with its customer and quantities, edited, and submitted as the order through the draft endpoint", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    await select("Club Soda"); await qty("Club Soda", "2", "3"); await pickShop();
    fireEvent.click(screen.getByRole("button", { name: "Save as draft" })); await screen.findByTestId("draft-banner");
    cleanup(); stub2keep();                                                                              // a fresh screen: the cart is gone, the draft is on the server
    open("/create-bill");
    fireEvent.click(await screen.findByRole("button", { name: /^Open draft/ }));
    expect((await screen.findByLabelText("Cases of Club Soda") as HTMLInputElement).value).toBe("2");
    expect((screen.getByLabelText("Loose pieces of Club Soda") as HTMLInputElement).value).toBe("3");
    expect(await screen.findByTestId("picked-customer")).toBeTruthy();
    await qty("Club Soda", "4");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    await screen.findByTestId("order-success");
    const put = calls.find(c => c.method === "PUT")!, sub = calls.find(c => c.method === "POST" && c.url.endsWith("/submit"))!;
    expect(put.body.items[0].quantity).toBe(4);                                                         // the edit is saved, then that revision is submitted
    expect(sub.body.rev).toBe(2);
    expect(POSTS()).toHaveLength(0);                                                                    // never through the plain order endpoint
    expect(drafts[0].status).toBe("SUBMITTED");
  });

  it("a draft can be discarded from the list", async () => {
    login("CUSTOMER", CUSTOMER); stub(); open("/shop");
    await select("Club Soda"); await qty("Club Soda", "1");
    fireEvent.click(screen.getByRole("button", { name: "Save as draft" })); await screen.findByTestId("draft-banner");
    fireEvent.click(await screen.findByRole("button", { name: /^Discard draft/ }));
    await waitFor(() => expect(calls.some(c => c.method === "DELETE")).toBe(true));
    await waitFor(() => expect(screen.queryByTestId("draft-row")).toBeNull());
  });
  it("a draft that cannot be submitted explains why, keeps its quantities and its Submit Order stays disabled", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    await select("Club Soda"); await qty("Club Soda", "2", "3"); await pickShop();
    fireEvent.click(screen.getByRole("button", { name: "Save as draft" })); await screen.findByTestId("draft-banner");
    drafts[0].blocker = { code: "CUSTOMER_INACTIVE", message: "This customer is no longer active, so the draft cannot be submitted. It is kept as it is." };
    cleanup(); stub2keep(); open("/create-bill");
    expect(await screen.findByTestId("draft-row-blocker")).toBeTruthy();
    fireEvent.click(await screen.findByRole("button", { name: /^Open draft/ }));
    expect(await screen.findByTestId("draft-blocker")).toBeTruthy();
    expect((await screen.findByLabelText("Cases of Club Soda") as HTMLInputElement).value).toBe("2");
    expect((screen.getByRole("button", { name: "Submit Order" }) as HTMLButtonElement).disabled).toBe(true);
    expect(calls.some(c => c.url.endsWith("/submit"))).toBe(false);
  });
});

// Staff bill only priced products (the same rule as New order), and no product is cut off by the server's page size.
describe("Create Bill: price eligibility and a catalogue larger than one page", () => {
  const RAW = { ...mk(40, "Raw Water", 12, "1.00"), priced: false, units: [{ id: U(41), unitCode: "CASE", displayName: "Case", pieceQuantity: 12, unitPrice: null }] };
  beforeEach(() => { CATALOGUE.push(RAW as never); });
  afterEach(() => { CATALOGUE.pop(); });

  for (const [role, perms] of [["ADMIN", STAFF], ["OFFICE_STAFF", STAFF]] as const) {
    it(`${role}: a product without an approved price is shown but cannot be ticked`, async () => {
      login(role, perms); stub(); open("/create-bill");
      const button = await screen.findByRole("button", { name: "Raw Water: No price yet" }) as HTMLButtonElement;
      expect(button.disabled).toBe(true); expect(button.textContent).toBe("No price yet");
    });
  }

  it("a saved draft that holds an unpriced product cannot be submitted", async () => {
    login("OFFICE_STAFF", STAFF); stub(); open("/create-bill");
    await select("Club Soda"); await qty("Club Soda", "1"); await pickShop();
    fireEvent.click(screen.getByRole("button", { name: "Save as draft" })); await screen.findByTestId("draft-banner");
    drafts[0].lines = [{ ...drafts[0].lines[0], productId: RAW.productId, packagingOptionId: U(41), name: "Raw Water", productCode: "P-40" }];   // saved before the price rule applied
    cleanup(); stub2keep(); open("/create-bill");
    fireEvent.click(await screen.findByRole("button", { name: /^Open draft/ }));
    await screen.findByLabelText("Cases of Raw Water");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    expect(await screen.findByText(/Raw Water has no approved price yet/)).toBeTruthy();
    expect(submits).toBe(0);
  });

  it("a quantity above the orderable stock is kept as typed, explained and refused", async () => {
    CATALOGUE.push(mk(60, "Tail Stock", 12, "240.00", { orderablePieces: 30 }) as never);
    try {
      login("ADMIN", STAFF); stub(); open("/create-bill");
      await select("Tail Stock"); await qty("Tail Stock", "3");
      expect((screen.getByLabelText("Cases of Tail Stock") as HTMLInputElement).value).toBe("3");
      expect(screen.getByText("Not enough stock. Requested 3 cases + 0 loose = 36 pieces; available 2 cases + 6 pieces (30 pieces).")).toBeTruthy();
      expect(screen.getByText("Fix the quantities marked above to see the amounts.")).toBeTruthy();
    } finally { CATALOGUE.pop(); }
  });

  it("reads every page, and stops for a server that ignores offset", async () => {
    const all = Array.from({ length: 503 }, (_, i) => mk(1000 + i * 3, `Item ${i}`, 12, "1.00"));
    const asked: string[] = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async url => { const u = String(url); asked.push(u);
      const off = Number(new URLSearchParams(u.split("?")[1]).get("offset") ?? 0); return json(all.slice(off, off + 500)); });
    login("ADMIN", STAFF);
    expect((await wholeCatalogue(z.array(CatalogueItem))).length).toBe(503);
    expect(asked.length).toBe(2);
    asked.length = 0;
    vi.spyOn(globalThis, "fetch").mockImplementation(async url => { asked.push(String(url)); return json(all.slice(0, 500)); });
    expect((await wholeCatalogue(z.array(CatalogueItem))).length).toBe(500);
    expect(asked.length).toBe(2);
  });
});

describe("Create Bill: more than the stock", () => {
  for (const [role, perms] of [["ADMIN", STAFF], ["OFFICE_STAFF", STAFF], ["SALESMAN", SALES]] as const) {
    it(`${role}: the typed quantity is kept, explained, and neither a draft nor an order is sent`, async () => {
      CATALOGUE.push(mk(60, "Tail Stock", 12, "240.00", { orderablePieces: 30 }) as never);
      try {
        login(role, [...perms]); stub(); open("/create-bill");
        await select("Club Soda"); await qty("Club Soda", "1"); await select("Tail Stock"); await qty("Tail Stock", "2", "7");
        await pickShop();
        const wanted = "Not enough stock. Requested 2 cases + 7 loose = 31 pieces; available 2 cases + 6 pieces (30 pieces).";
        fireEvent.click(screen.getByRole("button", { name: "Save as draft" }));
        fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
        expect(screen.getAllByText(new RegExp(wanted.replace(/[+().]/g, "\\$&"))).length).toBeGreaterThan(0);
        expect((screen.getByLabelText("Loose pieces of Tail Stock") as HTMLInputElement).value).toBe("7");
        expect(calls.filter(c => c.method !== "GET" && (c.url === "/orders" || c.url.startsWith("/order-drafts")))).toEqual([]);
      } finally { CATALOGUE.pop(); }
    });
  }
});
