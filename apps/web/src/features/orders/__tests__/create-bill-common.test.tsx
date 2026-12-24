import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes, useLocation } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { Guard } from "../../../app.tsx";
import { Layout } from "../../layout/Layout.tsx";
import { CreateBillPage } from "../CreateBillPage.tsx";
import { ShopPage } from "../ShopPage.tsx";
import { OrderDetailPage, OrdersPage } from "../OrdersPage.tsx";
import { PERMS } from "../../../__tests__/perm-fixtures.ts";

// B2: ONE Create Bill screen for all four roles. It submits an ORDER through POST /orders; it never calls POST /sales, never takes a price or a discount from the person, and shows
// what the server quoted. These tests drive the real page against a stubbed API and check what was sent.

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const CUST = { id: U(1), customerCode: "CUS-0001", shopName: "Corner Store", ownerName: "Ravi", city: "Salem", phone: "9000000001" };
const CUST2 = { id: U(2), customerCode: "CUS-0002", shopName: "Hill Shop", ownerName: "Mani", city: "Kallakurichi", phone: "9000000002" };
const P1 = { productId: U(10), productCode: "SODA-1", name: "Club Soda", brand: "Acme", priced: true, casePieces: 12, caseLabel: "Case", availability: "AVAILABLE", orderablePieces: 600,
  units: [{ id: U(11), unitCode: "CASE", displayName: "Case", pieceQuantity: 12, unitPrice: "120.00" }, { id: U(12), unitCode: "PIECE", displayName: "Piece", pieceQuantity: 1, unitPrice: "10.00" }] };
const P2 = { productId: U(20), productCode: "JUICE-1", name: "Mango Juice", brand: "Acme", priced: true, casePieces: 24, caseLabel: "Case", availability: "AVAILABLE", orderablePieces: 900,
  units: [{ id: U(21), unitCode: "CASE", displayName: "Case", pieceQuantity: 24, unitPrice: "480.00" }, { id: U(22), unitCode: "PIECE", displayName: "Piece", pieceQuantity: 1, unitPrice: "20.00" }] };

vi.setConfig({ testTimeout: 20_000 });   // the search debounce and a loaded machine make these screen-level tests slower than the 5s default

type Call = { url: string; method: string; body: any; headers: Record<string, string> };
const calls: Call[] = [];
let flow = true, discount: any = { state: "NONE", type: null, value: null, amount: null }, orderPost: () => Response, hideMoney = false;
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const orderOut = (over: Record<string, unknown> = {}) => ({ id: U(50), orderNumber: "ORD-2612-00050", orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-16T05:00:00Z", customerId: U(2), shopName: "Hill Shop",
  subtotal: "240.00", grandTotal: "240.00", salesmanId: null, salesmanName: null, lineCount: 1, pieces: 24, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null,
  sourceLocation: null, items: [], fulfilments: [], invoice: null, reservationEvents: [], ...over });
const quoteOut = (body: any) => {
  const lines = (body.items as any[]).map(i => { const p = [P1, P2].find(x => x.productId === i.productId)!, u = p.units.find(x => x.id === i.packagingOptionId)!; const pieces = i.quantity * u.pieceQuantity;
    return { productId: i.productId, packagingOptionId: i.packagingOptionId, quantity: i.quantity, pieces, ...(hideMoney ? {} : { unitPrice: u.unitPrice, lineTotal: (i.quantity * Number(u.unitPrice)).toFixed(2) }), name: p.name, code: p.productCode }; });
  const sub = lines.reduce((a, l: any) => a + Number(l.lineTotal ?? 0), 0);
  return { lines, productCount: new Set(lines.map(l => l.productId)).size, totalPieces: lines.reduce((a, l) => a + l.pieces, 0), ...(hideMoney ? {} : { subtotal: sub.toFixed(2) }), unpricedLines: 0, discount,
    ...(hideMoney ? {} : { finalAmount: (discount.state === "DEFAULT_APPLIES" ? sub - Number(discount.amount) : sub).toFixed(2) }) };
};
function stub() {
  calls.length = 0;
  vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
    const u = String(url).replace(/^.*\/api\/v1/, ""), method = String(init?.method ?? "GET");
    const hdrs: Record<string, string> = {}; new Headers(init?.headers).forEach((v, k) => { hdrs[k] = v; });
    calls.push({ url: u, method, body: init?.body ? JSON.parse(String(init.body)) : undefined, headers: hdrs });
    const path = u.split("?")[0]!;
    if (path === "/orders/flow") return json({ enabled: flow });
    if (path === "/orders/customer-picker") { const q = (new URLSearchParams(u.split("?")[1]).get("search") ?? "").toLowerCase(); return json([CUST, CUST2].filter(c => `${c.customerCode} ${c.shopName} ${c.ownerName} ${c.phone}`.toLowerCase().includes(q))); }
    if (path === "/orders/catalogue") return json([P1, P2]);
    if (method === "POST" && path === "/orders/quote") return json(quoteOut(JSON.parse(String(init!.body))));
    if (method === "POST" && path === "/orders") return orderPost();
    if (method === "GET" && path === "/orders") { const row = (o: Record<string, unknown>) => { if (hideMoney) { delete o.grandTotal; delete o.subtotal; } return o; };   // the server strips money from every salesman response
      return json({ items: [row(orderOut({ status: "SUBMITTED" })), row(orderOut({ id: U(51), orderNumber: "ORD-2612-00051", status: "CONFIRMED" }))], total: 2 }); }
    return json({ code: "NOT_STUBBED", message: `not stubbed: ${method} ${path}` }, 404);
  });
}
const login = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: role as never, permissions, mustChangePassword: false } });
const Where = () => <span data-testid="where">{useLocation().pathname}</span>;
const wrap = (routes: React.ReactElement, path = "/create-bill") => render(
  <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[path]}><Where />{routes}</MemoryRouter></ToastProvider></QueryClientProvider>);
// Staff open Create Bill; a customer opens their own Shop (Create Bill sends a customer to /shop).
const bill = () => wrap(<Routes><Route path="/create-bill" element={<Guard anyOf={["order:place", "order:create"]}><CreateBillPage /></Guard>} /><Route path="/shop" element={<Guard anyOf={["order:place"]}><ShopPage /></Guard>} /><Route path="/orders/:id" element={<span>order page</span>} /></Routes>,
  useAuth.getState().user?.role === "CUSTOMER" ? "/shop" : "/create-bill");
const POSTS = () => calls.filter(c => c.method === "POST" && c.url === "/orders");
const STAFF = ["order:read", "order:manage", "order:create", "order:cancel", "catalogue:read"];
const SALES = ["order:read", "order:create", "catalogue:read"];
const CUSTOMER = ["order:read", "order:place", "order:cancel", "catalogue:read"];
const addProduct = async (name: string, cases?: string, pieces?: string) => {
  // The workspace is multi-select: select the product card, then type its quantities in the cart table.
  fireEvent.click(await screen.findByLabelText(new RegExp(`^(Select|Add) ${name}$`)));
  if (cases !== undefined) fireEvent.change(await screen.findByLabelText(`Cases of ${name}`), { target: { value: cases } });
  if (pieces !== undefined) fireEvent.change(screen.getByLabelText(`Loose pieces of ${name}`), { target: { value: pieces } });
};
const pick = async (text: string, shop: string) => { fireEvent.change(screen.getByLabelText(/Order for/), { target: { value: text } }); fireEvent.click(await screen.findByText(shop)); await screen.findByTestId("picked-customer"); };

beforeEach(() => { flow = true; hideMoney = false; discount = { state: "NONE", type: null, value: null, amount: null }; orderPost = () => json(orderOut(), 201); localStorage.clear(); });
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("Create Bill: the four roles", () => {
  for (const [role, perms] of [["ADMIN", STAFF], ["OFFICE_STAFF", STAFF], ["SALESMAN", SALES]] as const) {
    it(`${role} picks a customer and submits an ORDER through POST /orders (never /sales), with a key and no price`, async () => {
      login(role, [...perms]); stub(); bill();
      await addProduct("Club Soda", "2");
      await pick("hill", "Hill Shop");
      fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
      await waitFor(() => expect(POSTS()).toHaveLength(1));
      const post = POSTS()[0]!;
      expect(post.body.customerId).toBe(CUST2.id);
      expect(post.body.items).toEqual([{ productId: P1.productId, packagingOptionId: U(11), quantity: 2 }]);
      expect(post.headers["idempotency-key"]).toBeTruthy();
      expect(JSON.stringify(post.body)).not.toMatch(/price|total|discount|amount/i);
      const ok = await screen.findByTestId("order-success");
      expect(ok.textContent).toMatch(/ORD-2612-00050/);
      expect(screen.getByTestId("order-status").textContent).toBe("Status: SUBMITTED");
      expect(calls.some(c => /\/sales|invoice|reserv/.test(c.url))).toBe(false);      // no direct sale, no invoice, no reservation at creation
    });
  }

  it("CUSTOMER orders for their own account: no customer search, and no customerId is ever sent", async () => {
    login("CUSTOMER", CUSTOMER); stub(); bill();
    expect(await screen.findByText("Club Soda")).toBeTruthy();
    expect(screen.queryByLabelText(/Order for/)).toBeNull();
    expect(calls.some(c => c.url.startsWith("/orders/customer-picker"))).toBe(false);
    await addProduct("Club Soda", "1");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    await waitFor(() => expect(POSTS()).toHaveLength(1));
    expect(POSTS()[0]!.body.customerId).toBeUndefined();
    expect(await screen.findByTestId("order-success")).toBeTruthy();
  });

  it("a user with no order permission is refused, and nothing is requested", async () => {
    login("CUSTOMER", ["order:read"]); stub(); bill();
    expect(await screen.findByText("Not available for your role")).toBeTruthy();
    expect(calls.some(c => c.url.startsWith("/orders/catalogue"))).toBe(false);
  });

  it("staff cannot submit without a customer: refused on screen, nothing sent", async () => {
    login("OFFICE_STAFF", STAFF); stub(); bill();
    await addProduct("Club Soda", "1");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    expect(await screen.findByText(/Choose the customer this order is for/)).toBeTruthy();
    expect(POSTS()).toHaveLength(0);
  });
});

describe("Create Bill: customer search, product rows and quantities", () => {
  it("finds a customer by ID, shop, owner and phone (debounced, 2 characters minimum)", async () => {
    login("OFFICE_STAFF", STAFF); stub(); bill();
    await screen.findByText("Club Soda");
    const search = (v: string) => fireEvent.change(screen.getByLabelText(/Order for/), { target: { value: v } });
    search("h"); await new Promise(r => setTimeout(r, 450));
    expect(calls.filter(c => c.url.startsWith("/orders/customer-picker"))).toHaveLength(0);
    for (const [q, shop, other] of [["cus-0002", "Hill Shop", "Corner Store"], ["hill", "Hill Shop", "Corner Store"], ["ravi", "Corner Store", "Hill Shop"], ["9000000002", "Hill Shop", "Corner Store"]] as const) {
      search(q); await screen.findByText(shop); expect(screen.queryByText(other), q).toBeNull();
    }
  });

  it("several product rows go in one order; cases and loose pieces become separate lines with the product's own pack size, and the pieces total is shown", async () => {
    login("OFFICE_STAFF", STAFF); stub(); bill();
    await addProduct("Club Soda", "2", "6");       // 2 cases of 12 + 6 pieces = 30 pieces
    await addProduct("Mango Juice", "1");           // 1 case of 24
    await pick("hill", "Hill Shop");
    const sum = await screen.findByTestId("order-summary");
    await waitFor(() => expect(within(sum).getByTestId("quote-subtotal").textContent).toMatch(/780/));   // 2 cases x 120 + 6 pieces x 10 + 1 case x 480
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    await waitFor(() => expect(POSTS()).toHaveLength(1));
    const items = POSTS()[0]!.body.items as { productId: string; packagingOptionId: string; quantity: number }[];
    expect(items).toHaveLength(3);
    expect(items.filter(i => i.productId === P1.productId).map(i => [i.packagingOptionId, i.quantity]).sort()).toEqual([[U(11), 2], [U(12), 6]]);
    expect(items.find(i => i.productId === P2.productId)).toMatchObject({ packagingOptionId: U(21), quantity: 1 });
  });
});

describe("Create Bill: prices and discount are the server's", () => {
  it("shows the server's subtotal and final total, and offers no input to enter or change a discount, for any role", async () => {
    for (const [role, perms] of [["ADMIN", STAFF], ["OFFICE_STAFF", STAFF], ["CUSTOMER", CUSTOMER]] as const) {
      cleanup(); useAuth.getState().clear(); login(role, [...perms]); stub(); bill();
      await addProduct("Club Soda", "2");
      if (role !== "CUSTOMER") await pick("hill", "Hill Shop");
      const sum = await screen.findByTestId("order-summary");
      await waitFor(() => expect(within(sum).getByTestId("quote-subtotal").textContent).toMatch(/240/));
      expect(within(sum).getByTestId("quote-final").textContent).toMatch(/240/);
      expect(calls.some(c => c.url === "/orders/quote" && /price|total|discount/i.test(JSON.stringify(c.body))), role).toBe(false);
      expect(screen.queryByLabelText(/discount/i), role).toBeNull();
      expect(screen.queryByRole("spinbutton", { name: /discount/i }), role).toBeNull();
      expect(screen.queryByPlaceholderText(/discount/i), role).toBeNull();
    }
  });

  it("an approved default discount is shown as view-only details with the reduced final total", async () => {
    discount = { state: "DEFAULT_APPLIES", type: "PERCENT", value: "10.00", amount: "24.00" };
    login("OFFICE_STAFF", STAFF); stub(); bill();
    await addProduct("Club Soda", "2"); await pick("hill", "Hill Shop");
    const sum = await screen.findByTestId("order-summary");
    await waitFor(() => expect(within(sum).getByTestId("quote-discount").textContent).toMatch(/10/));
    expect(within(sum).getByTestId("quote-discount").textContent).toMatch(/24/);
    expect(within(sum).getByTestId("quote-final").textContent).toMatch(/216/);
    expect(screen.queryByLabelText(/discount/i)).toBeNull();
  });

  it("a salesman whose quote carries no money still gets a working summary (products and pieces) and can submit", async () => {
    hideMoney = true;
    login("SALESMAN", SALES); stub(); bill();
    await addProduct("Club Soda", "2"); await pick("hill", "Hill Shop");
    const sum = await screen.findByTestId("order-summary");
    await waitFor(() => expect(sum.textContent).toMatch(/24/));      // 24 pieces
    expect(screen.queryByLabelText(/discount/i)).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    expect(await screen.findByTestId("order-success")).toBeTruthy();
  });
});

describe("Create Bill: idempotency and errors", () => {
  it("a failed submit keeps the SAME Idempotency-Key for the retry, so one order results", async () => {
    login("OFFICE_STAFF", STAFF); stub(); let n = 0; orderPost = () => (++n === 1 ? json({ code: "INSUFFICIENT_STOCK", message: "Not enough stock" }, 409) : json(orderOut(), 201));
    bill(); await addProduct("Club Soda", "1"); await pick("hill", "Hill Shop");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    expect(await screen.findByText(/not enough stock/i)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    await waitFor(() => expect(POSTS()).toHaveLength(2));
    expect(POSTS()[1]!.headers["idempotency-key"]).toBe(POSTS()[0]!.headers["idempotency-key"]);
    expect(await screen.findByTestId("order-success")).toBeTruthy();
  });

  it("409 IDEMPOTENCY_KEY_REUSED: says the order was already sent with different items, and the next try uses a NEW key", async () => {
    login("OFFICE_STAFF", STAFF); stub(); let n = 0; orderPost = () => (++n === 1 ? json({ code: "IDEMPOTENCY_KEY_REUSED", message: "Key reused" }, 409) : json(orderOut(), 201));
    bill(); await addProduct("Club Soda", "1"); await pick("hill", "Hill Shop");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    expect(await screen.findByText(/already sent with different items/i)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    await waitFor(() => expect(POSTS()).toHaveLength(2));
    expect(POSTS()[1]!.headers["idempotency-key"]).not.toBe(POSTS()[0]!.headers["idempotency-key"]);
  });

  it("CUSTOMER_REQUIRED and other server refusals are shown, and nothing else is called", async () => {
    login("OFFICE_STAFF", STAFF); stub(); orderPost = () => json({ code: "CUSTOMER_REQUIRED", message: "Choose a customer for this order" }, 400);
    bill(); await addProduct("Club Soda", "1"); await pick("hill", "Hill Shop");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    expect(await screen.findByText(/Choose a customer for this order/)).toBeTruthy();
    expect(screen.queryByTestId("order-success")).toBeNull();
  });

  it("'Create another' returns to an empty builder", async () => {
    login("CUSTOMER", CUSTOMER); stub(); bill(); await addProduct("Club Soda", "1");
    fireEvent.click(screen.getByRole("button", { name: "Submit Order" }));
    await screen.findByTestId("order-success");
    fireEvent.click(screen.getByRole("button", { name: /Order more|Create another/ }));
    expect(await screen.findByText("Club Soda")).toBeTruthy();
    expect((screen.getByRole("button", { name: "Submit Order" }) as HTMLButtonElement).disabled).toBe(true);               // the cart is empty again, so nothing can be submitted
    expect(screen.getByTestId("cart-empty")).toBeTruthy(); expect(POSTS()).toHaveLength(1);
    expect(screen.queryByTestId("quote-subtotal")).toBeNull();
  });
});

describe("Create Bill: feature flag OFF", () => {
  it("staff are told it is not switched on and nothing is requested; the customer's own ordering is unchanged", async () => {
    flow = false; login("SALESMAN", SALES); stub(); bill();
    expect(await screen.findByText(/not switched on yet/i)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Submit Order" })).toBeNull();
    expect(calls.some(c => c.url.startsWith("/orders/catalogue") || c.url.startsWith("/orders/customer-picker"))).toBe(false);
    cleanup(); useAuth.getState().clear(); login("CUSTOMER", CUSTOMER); stub(); bill();
    expect(await screen.findByText("Club Soda")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Submit Order" })).toBeTruthy();
  });
});

describe("navigation and the Orders screen", () => {
  const side = (role: "ADMIN" | "OFFICE_STAFF" | "SALESMAN" | "CUSTOMER", perms: string[]) => { cleanup(); useAuth.getState().clear(); login(role, perms); stub();
    render(<QueryClientProvider client={new QueryClient()}><ToastProvider><MemoryRouter><Layout /></MemoryRouter></ToastProvider></QueryClientProvider>);
    return Array.from(document.querySelectorAll("aside a")).map(a => (a.textContent ?? "").trim()); };

  it("Create Bill is one entry for every role, directly above Orders; Shop is gone; Customer Requests is untouched", () => {
    for (const role of ["ADMIN", "OFFICE_STAFF", "SALESMAN"] as const) {
      const names = side(role, PERMS[role]), i = names.findIndex(n => n.startsWith("Create Bill"));
      expect(i, role).toBeGreaterThan(-1); expect(names[i + 1], role).toMatch(/^Orders/); expect(names.filter(n => n.startsWith("Create Bill")), role).toHaveLength(1);
      expect(names.some(n => /^Shop/.test(n)), role).toBe(false);   // staff have Create Bill, not Shop
      if (role !== "ADMIN") expect(names.some(n => /Customer Requests/.test(n)), role).toBe(true);
    }
    // Create Bill is the FIRST entry of Business Operations for the staff roles; a customer never sees it and gets a Shop and My Orders instead.
    for (const role of ["ADMIN", "OFFICE_STAFF", "SALESMAN"] as const) { const names = side(role, PERMS[role]); expect(names[names.findIndex(n => n.startsWith("Create Bill")) - 1], role).not.toMatch(/Orders/); expect(names.indexOf("Create Bill"), role).toBeGreaterThan(names.findIndex(n => /Customers|Dashboard|Products/.test(n))); }
    const c = side("CUSTOMER", CUSTOMER);
    expect(c.some(n => n.startsWith("Create Bill"))).toBe(false);
    expect(c.findIndex(n => n.startsWith("Shop"))).toBeGreaterThan(-1); expect(c[c.findIndex(n => n.startsWith("Shop")) + 1]).toMatch(/^My Orders/);
  });

  it("a salesman gets his own submitted orders, with no management or cancel action and no money; staff keep the full Orders screen", async () => {
    hideMoney = true; login("SALESMAN", SALES); stub();
    wrap(<Routes><Route path="/orders" element={<OrdersPage />} /></Routes>, "/orders");
    expect(await screen.findByText("Route orders")).toBeTruthy();
    expect(await screen.findByText("ORD-2612-00050")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /cancel order/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /confirm/i })).toBeNull();
    expect(screen.queryByText(/₹/)).toBeNull();                       // a salesman's rows carry no money here
    expect(calls.filter(c => c.url.startsWith("/orders?")).every(c => !/createdBy|discountStatus|preparationStatus/.test(c.url))).toBe(true);   // the staff-only filters are never asked for
    cleanup(); useAuth.getState().clear(); hideMoney = false; login("OFFICE_STAFF", STAFF); stub();
    wrap(<Routes><Route path="/orders" element={<OrdersPage />} /></Routes>, "/orders");
    expect(await screen.findByRole("heading", { name: "Orders" })).toBeTruthy();
  });
});

describe("salesman order list: the shop leads", () => {
  it("shows the shop with its code and route, and the shop name opens the order; the same markup is the phone card", async () => {
    hideMoney = true; login("SALESMAN", SALES); stub();
    const row = { id: U(50), orderNumber: "ORD-2612-00050", orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-16T05:00:00Z", customerId: U(70), shopName: "Hill Shop", customerCode: "CUS-0002",
      routeName: "Hill Route", salesmanId: null, salesmanName: null, lineCount: 1, pieces: 24, fulfilledPieces: 0, invoiceNumber: null };
    (globalThis.fetch as unknown as { mockImplementation: (f: (u: unknown) => Promise<Response>) => void }).mockImplementation(async url => {
      const u = String(url).replace(/^.*\/api\/v1/, "");
      return u.startsWith("/orders/flow") ? json({ enabled: true }) : json({ items: [row], total: 1 });
    });
    wrap(<Routes><Route path="/orders" element={<OrdersPage />} /></Routes>, "/orders");
    const link = await screen.findByRole("link", { name: "Hill Shop" });
    expect(link.getAttribute("href")).toBe(`/orders/${U(50)}`);
    const cell = link.closest("td")!;
    expect(cell.className).toContain("lead");                                   // the card title on a phone (styles.css .x-table.cards)
    expect(cell.textContent).toContain("CUS-0002"); expect(cell.textContent).toContain("Hill Route");
    expect(screen.getAllByRole("columnheader")[0].textContent).toBe("Shop");
    expect(screen.getByRole("table", { name: "Orders" }).className).toContain("cards");
  });
});

describe("order detail as a salesman", () => {
  const salesmanView = () => { const o: Record<string, unknown> = orderOut({ status: "CONFIRMED", salesmanId: U(99), salesmanName: "Tester", createdBy: U(99), createdByName: "Tester", shopName: "Hill Shop", customerCode: "CUS-0002",
    items: [{ id: U(61), productId: U(10), productCode: "SODA-1", productName: "Club Soda", unitName: "Case", unitPieces: 12, orderedQuantity: 2, quantityPieces: 24, fulfilledPieces: 0, unitPrice: "10.0000", preparedPieces: null }] });
    delete o.grandTotal; delete o.subtotal; return o; };   // exactly what the server sends him: no totals, no staff working figures, no default-discount configuration

  it("renders from a money-free response and offers no staff, cancel, discount or invoice action", async () => {
    login("SALESMAN", SALES); stub();
    (globalThis.fetch as unknown as { mockImplementation: (f: (u: unknown, i?: RequestInit) => Promise<Response>) => void }).mockImplementation(async (url, init) => {
      const u = String(url).replace(/^.*\/api\/v1/, ""); calls.push({ url: u, method: String(init?.method ?? "GET"), body: undefined, headers: {} });
      return u.startsWith("/orders/flow") ? json({ enabled: true }) : json(salesmanView());
    });
    wrap(<Routes><Route path="/orders/:id" element={<OrderDetailPage />} /></Routes>, `/orders/${U(50)}`);
    expect(await screen.findByText("ORD-2612-00050")).toBeTruthy();
    expect(screen.getByText("Club Soda")).toBeTruthy();
    for (const name of [/cancel order/i, /confirm and keep stock/i, /record delivery/i, /reject/i, /discount/i, /generate.*invoice/i, /open order preparation/i, /request return/i])
      expect(screen.queryByRole("button", { name }), String(name)).toBeNull();
    expect(screen.queryByText(/default discount/i)).toBeNull();
    expect(screen.queryByText(/margin|cost price|mrp/i)).toBeNull();
    expect(calls.filter(c => c.method !== "GET")).toEqual([]);                       // opening the page changes nothing
  });
});
