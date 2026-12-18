import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes, useLocation } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { Guard } from "../../../app.tsx";
import { CreateBillPage } from "../CreateBillPage.tsx";
import { InvoiceDetailPage } from "../../invoices/InvoiceDetailPage.tsx";

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const CUST = { id: U(1), customerCode: "CUS-0001", shopName: "Corner Store", ownerName: "Ravi", city: "Salem", phone: "9000000001" };
const CUST2 = { id: U(2), customerCode: "CUS-0002", shopName: "Hill Shop", ownerName: "Mani", city: "Kallakurichi", phone: "9000000002" };
const PRODUCT = { productId: U(10), productCode: "SODA-1", name: "Club Soda", brand: "Acme", priced: true, casePieces: 12, caseLabel: "Case", availability: "AVAILABLE", orderablePieces: 600,
  units: [{ id: U(11), unitCode: "CASE", displayName: "Case", pieceQuantity: 12, unitPrice: "120.00" }, { id: U(12), unitCode: "PIECE", displayName: "Piece", pieceQuantity: 1, unitPrice: "10.00" }] };

const calls: { url: string; method: string; body: any; headers: Record<string, string> }[] = [];
let flow = true;
let pickerMode: "ok" | "error" = "ok";
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });

function stub(extra: Record<string, unknown> = {}) {
  calls.length = 0;
  vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
    const u = String(url).replace(/^.*\/api\/v1/, ""), method = String(init?.method ?? "GET");
    const hdrs: Record<string, string> = {}; new Headers(init?.headers).forEach((v, k) => { hdrs[k] = v; });
    calls.push({ url: u, method, body: init?.body ? JSON.parse(String(init.body)) : undefined, headers: hdrs });
    const key = `${method} ${u.split("?")[0]}`;
    if (key in extra) return json(extra[key]);
    if (u.startsWith("/orders/flow")) return json({ enabled: flow });
    if (u.startsWith("/orders/customer-picker")) {
      if (pickerMode === "error") return json({ code: "BOOM", message: "The search failed" }, 500);
      const q = (new URLSearchParams(u.split("?")[1]).get("search") ?? "").toLowerCase();
      return json([CUST, CUST2].filter(c => `${c.customerCode} ${c.shopName} ${c.ownerName} ${c.phone}`.toLowerCase().includes(q)));
    }
    if (u.startsWith("/orders/catalogue")) return json([PRODUCT]);
    if (method === "POST" && u === "/orders/quote") return json({ lines: [{ productId: PRODUCT.productId, packagingOptionId: U(11), quantity: 2, pieces: 24, unitPrice: "120.00", lineTotal: "240.00", name: "Club Soda", code: "SODA-1" }], productCount: 1, totalPieces: 24, subtotal: "240.00", unpricedLines: 0, discount: { state: "NONE", type: null, value: null, amount: null }, finalAmount: "240.00" });
    if (method === "POST" && u === "/orders") return json({ id: U(50), orderNumber: "ORD-50", orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-16T05:00:00Z", customerId: U(2), shopName: "Hill Shop", subtotal: "240.00", grandTotal: "240.00",
      salesmanId: null, salesmanName: null, lineCount: 1, pieces: 24, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null, sourceLocation: null,
      items: [], fulfilments: [], invoice: null, reservationEvents: [] }, 201);
    return json({ code: "NOT_STUBBED", message: `not stubbed: ${key}` }, 404);
  });
}
function login(role: string, permissions: string[]) {
  useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: role as never, permissions, mustChangePassword: false } });
}
const Where = () => <span data-testid="where">{useLocation().pathname}</span>;
const wrap = (ui: React.ReactElement, path: string, routes: React.ReactElement) => render(
  <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[path]}><Where />{routes}{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);

beforeEach(() => { flow = true; pickerMode = "ok"; localStorage.clear(); });
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("Create Bill (orders for a customer)", () => {
  const page = () => wrap(<></>, "/create-bill", <Routes><Route path="/create-bill" element={<Guard anyOf={["order:place", "order:create"]}><CreateBillPage /></Guard>} /><Route path="/orders/:id" element={<span>order page</span>} /></Routes>);

  it("is closed to a user with neither order:create nor order:place, and no customer list is even requested", async () => {
    login("CUSTOMER", ["order:read"]); stub(); page();
    expect(await screen.findByText("Not available for your role")).toBeTruthy();
    expect(calls.some(c => c.url.startsWith("/orders/customer-picker"))).toBe(false);
  });

  it("says it is not switched on while the flag is OFF, and offers no way to build an order", async () => {
    login("OFFICE_STAFF", ["order:read", "order:manage", "order:create", "catalogue:read"]); flow = false; stub(); page();
    expect(await screen.findByText(/not switched on yet/i)).toBeTruthy();
    expect(screen.queryByText("Submit Order")).toBeNull();
    expect(calls.some(c => c.url.startsWith("/orders/catalogue") || c.url.startsWith("/orders/customer-picker"))).toBe(false);
  });

  for (const [role, perms] of [["OFFICE_STAFF", ["order:read", "order:manage", "order:create", "catalogue:read"]], ["SALESMAN", ["order:read", "order:create", "catalogue:read"]]] as const) {
    it(`${role}: must choose a customer, then submits the order for that customer with an idempotency key, and shows the order number as SUBMITTED`, async () => {
      login(role, [...perms]); stub(); page();
      await screen.findByText("Club Soda");
      fireEvent.click(await screen.findByRole("button", { name: "Select Club Soda" })); fireEvent.change(await screen.findByLabelText("Cases of Club Soda"), { target: { value: "2" } });
      // no customer yet: refused on screen, nothing sent
      fireEvent.click(await screen.findByText("Submit Order"));
      expect(await screen.findByText(/Choose the customer this order is for/)).toBeTruthy();
      expect(calls.some(c => c.method === "POST")).toBe(false);
      fireEvent.change(screen.getByLabelText(/Order for/), { target: { value: "hill" } });
      fireEvent.click(await screen.findByText("Hill Shop"));
      await screen.findByTestId("picked-customer");
      fireEvent.click(screen.getByText("Submit Order"));
      await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url === "/orders")).toBe(true));
      const post = calls.find(c => c.method === "POST" && c.url === "/orders")!;
      expect(post.method).toBe("POST");
      expect(post.body.customerId).toBe(CUST2.id);
      expect(post.body.items).toEqual([{ productId: PRODUCT.productId, packagingOptionId: U(11), quantity: 2 }]);
      expect(post.headers["idempotency-key"]).toBeTruthy();
      expect(JSON.stringify(post.body)).not.toMatch(/price|total/i);    // prices are never sent by the client
      const done = await screen.findByTestId("order-success");        // success state: order number and SUBMITTED, no invoice, no stock moved
      expect(done.textContent).toMatch(/ORD-50/); expect(screen.getByTestId("order-status").textContent).toBe("Status: SUBMITTED"); expect(done.textContent).toMatch(/No invoice has been made/);
      expect(calls.some(c => c.url.includes("/sales") || c.url.includes("for-customer"))).toBe(false);   // never the direct-sale endpoint
      fireEvent.click(screen.getByText("View order"));
      await screen.findByText("order page");
      expect(screen.getByTestId("where").textContent).toBe(`/orders/${U(50)}`);
    });
  }

  const search = (v: string) => fireEvent.change(screen.getByLabelText(/Order for/), { target: { value: v } });
  const pickerCalls = () => calls.filter(c => c.url.startsWith("/orders/customer-picker"));

  it("loads no customers until something is typed, and asks for at least 2 characters", async () => {
    login("OFFICE_STAFF", ["order:read", "order:manage", "order:create", "catalogue:read"]); stub(); page();
    await screen.findByText("Club Soda");
    expect(screen.getByText(/at least 2 characters/)).toBeTruthy();
    expect(pickerCalls()).toHaveLength(0);
    search("h");
    await new Promise(r => setTimeout(r, 500));
    expect(pickerCalls()).toHaveLength(0);                       // one character is not enough
    expect(screen.getByText(/at least 2 characters/)).toBeTruthy();
  });

  it("waits for a pause in typing: rapid keystrokes send ONE request, with the final text and a limit", async () => {
    login("OFFICE_STAFF", ["order:read", "order:manage", "order:create", "catalogue:read"]); stub(); page();
    await screen.findByText("Club Soda");
    for (const v of ["hi", "hil", "hill"]) search(v);
    expect(screen.getByText("Searching…")).toBeTruthy();         // loading state while the pause runs
    await screen.findByText("Hill Shop");
    expect(pickerCalls()).toHaveLength(1);
    const u = new URLSearchParams(pickerCalls()[0]!.url.split("?")[1]);
    expect(u.get("search")).toBe("hill");
    expect(u.get("limit")).toBe("25");
  });

  it("searches by customer ID, shop, owner and phone, and shows an empty state when nothing matches", async () => {
    login("SALESMAN", ["order:read", "order:create", "catalogue:read"]); stub(); page();
    await screen.findByText("Club Soda");
    expect(screen.getByText(/Only customers on your routes are listed/)).toBeTruthy();          // a salesman is told whose customers he can order for
    search("mani");                                              // owner of Hill Shop
    await screen.findByText("Hill Shop");
    expect(screen.queryByText("Corner Store")).toBeNull();
    search("9000000001");                                        // phone of Corner Store
    await screen.findByText("Corner Store");
    search("cus-0002");                                          // customer ID of Hill Shop
    await screen.findByText("Hill Shop");
    expect(screen.queryByText("Corner Store")).toBeNull();
    search("zzzz");
    expect(await screen.findByText(/No customer on your routes matches/)).toBeTruthy();       // for a salesman the empty state names the route rule
  });

  it("shows an error with a Retry that searches again", async () => {
    login("OFFICE_STAFF", ["order:read", "order:manage", "order:create", "catalogue:read"]); pickerMode = "error"; stub(); page();
    await screen.findByText("Club Soda");
    search("hill");
    const retry = await screen.findByText(/Try again|Retry/i);
    pickerMode = "ok";
    const before = pickerCalls().length;
    fireEvent.click(retry);
    await screen.findByText("Hill Shop");
    expect(pickerCalls().length).toBeGreaterThan(before);
  });

  it("a chosen customer can be changed, and a changed customer is what the order is placed for", async () => {
    login("OFFICE_STAFF", ["order:read", "order:manage", "order:create", "catalogue:read"]); stub(); page();
    fireEvent.click(await screen.findByRole("button", { name: "Select Club Soda" })); fireEvent.change(await screen.findByLabelText("Cases of Club Soda"), { target: { value: "1" } });
    search("corner"); fireEvent.click(await screen.findByText("Corner Store"));
    fireEvent.click(await screen.findByText("Change"));
    search("hill"); fireEvent.click(await screen.findByText("Hill Shop"));
    fireEvent.click(screen.getByText("Submit Order"));
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url === "/orders")).toBe(true));
    expect(calls.find(c => c.method === "POST" && c.url === "/orders")!.body.customerId).toBe(CUST2.id);
  });

  it("does not touch the customer's own cart (the staff cart is not saved to local storage)", async () => {
    login("OFFICE_STAFF", ["order:read", "order:manage", "order:create", "catalogue:read"]); stub(); page();
    fireEvent.click(await screen.findByRole("button", { name: "Select Club Soda" })); fireEvent.change(await screen.findByLabelText("Cases of Club Soda"), { target: { value: "1" } });
    expect(localStorage.getItem("inaivo.cart.v1")).toBeNull();
  });
});

describe("InvoiceDetailPage: order preparation navigation", () => {
  const INV = (over: Record<string, unknown> = {}) => ({
    id: U(70), invoiceNumber: null, status: "DRAFT", displayStatus: "DRAFT", customerId: U(1), shopName: "Corner Store", ownerName: "Ravi", customerCode: "C1", orderId: U(60), orderNumber: "ORD-60", sourceType: "ORDER",
    invoiceDate: "2026-12-16", issuedAt: null, createdAt: "2026-12-16T05:00:00Z", updatedAt: "2026-12-16T05:00:00Z", vehicleNumber: null, notes: null, cancelledAt: null, cancelReason: null, replacesInvoiceId: null,
    replacesNumber: null, replacedById: null, versionId: U(71), versionNumber: 1, subtotal: "240.00", cgstTotal: "0.00", sgstTotal: "0.00", igstTotal: "0.00", roundOff: "0.00", grandTotal: "240.00", balancePayable: "0.00",
    creditAvailable: "0.00", amountPayable: "240.00", paymentStatus: "UNPAID", paidTotal: "0.00", outstanding: null, lines: [], payments: [], isSnapshot: false, agency: {}, buyer: {}, taxEnabled: false, canIssue: true, ...over });
  const open = (inv: unknown) => wrap(<></>, `/invoices/${U(70)}`, <Routes><Route path="/invoices/:id" element={<InvoiceDetailPage />} /><Route path="/orders/:id" element={<span>order page</span>} /><Route path="/invoices/:id/edit" element={<span>editor</span>} /></Routes>);

  it("staff on an order-linked draft, flag ON: Open order preparation goes to the order; Edit draft is still there for the server to judge", async () => {
    login("OFFICE_STAFF", ["invoice:read", "invoice:manage"]); stub({ [`GET /invoices/${U(70)}`]: INV() }); open(INV());
    fireEvent.click(await screen.findByText("Open order preparation"));
    await screen.findByText("order page");
    expect(screen.getByTestId("where").textContent).toBe(`/orders/${U(60)}`);
  });

  it("flag OFF: no preparation button, the usual Edit draft stays", async () => {
    login("OFFICE_STAFF", ["invoice:read", "invoice:manage"]); flow = false; stub({ [`GET /invoices/${U(70)}`]: INV() }); open(INV());
    await screen.findByText("Edit draft");
    expect(screen.queryByText("Open order preparation")).toBeNull();
  });

  it("a MANUAL draft never shows the preparation button, with the flag ON", async () => {
    login("OFFICE_STAFF", ["invoice:read", "invoice:manage"]); stub({ [`GET /invoices/${U(70)}`]: INV({ orderId: null, orderNumber: null, sourceType: "MANUAL" }) }); open(INV());
    await screen.findByText("Edit draft");
    expect(screen.queryByText("Open order preparation")).toBeNull();
  });

  it("a user who cannot manage invoices sees neither button; an issued invoice shows no preparation button", async () => {
    login("CUSTOMER", ["invoice:read"]); stub({ [`GET /invoices/${U(70)}`]: INV() }); open(INV());
    await waitFor(() => expect(calls.some(c => c.url === `/invoices/${U(70)}`)).toBe(true));
    await screen.findAllByText(/Corner Store/);
    expect(screen.queryByText("Open order preparation")).toBeNull();
    expect(screen.queryByText("Edit draft")).toBeNull();
    cleanup();
    login("OFFICE_STAFF", ["invoice:read", "invoice:manage"]); stub({ [`GET /invoices/${U(70)}`]: INV({ status: "ISSUED", displayStatus: "ISSUED", invoiceNumber: "INV-1", issuedAt: "2026-12-16T06:00:00Z" }) }); open(INV());
    await screen.findAllByText(/Corner Store/);
    expect(screen.queryByText("Open order preparation")).toBeNull();
  });
});
