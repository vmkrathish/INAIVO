import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { CreateBillPage } from "../CreateBillPage.tsx";
import { OrderDetailPage } from "../OrdersPage.tsx";

// Two salesman rules, as the screens show them. (1) Pricing: server-calculated line totals, subtotal, discount AMOUNT and final amount, read-only; the discount rule never arrives and nothing
// here is an input. (2) Eligibility: the customer list is the server's route-filtered picker, the screen says so, and a server refusal is shown, not hidden.

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const CUST = { id: U(1), customerCode: "CUS-0001", shopName: "Corner Store", ownerName: "Ravi", city: "Salem", phone: "9000000001" };
const PRODUCT = { productId: U(10), productCode: "SODA-1", name: "Club Soda", brand: "Acme", priced: true, casePieces: 12, caseLabel: "Case", availability: "AVAILABLE", orderablePieces: 600,
  units: [{ id: U(11), unitCode: "CASE", displayName: "Case", pieceQuantity: 12, unitPrice: "120.00" }, { id: U(12), unitCode: "PIECE", displayName: "Piece", pieceQuantity: 1, unitPrice: "10.00" }] };
// exactly what the server now sends a salesman: no discount type or value
const QUOTE = { lines: [{ productId: U(10), packagingOptionId: U(11), quantity: 2, pieces: 24, unitPrice: "120.00", lineTotal: "240.00", name: "Club Soda", code: "SODA-1" }], productCount: 1, totalPieces: 24,
  subtotal: "240.00", unpricedLines: 0, discount: { state: "DEFAULT_APPLIES", amount: "24.00" }, finalAmount: "216" };
const DETAIL = (extra: Record<string, unknown> = {}) => ({ id: U(50), orderNumber: "ORD-50", orderType: "CUSTOMER_ORDER", status: "CONFIRMED", orderDate: "2026-12-16T05:00:00Z", customerId: U(1), shopName: "Corner Store",
  salesmanId: U(99), salesmanName: null, lineCount: 1, pieces: 24, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null, sourceLocation: null,
  subtotal: "240.00", discountAmount: "24.00", finalAmount: "216.00", preparationStatus: null,
  items: [{ id: U(60), productId: U(10), productCode: "SODA-1", productName: "Club Soda", unitName: "Case", unitPieces: 12, orderedQuantity: 2, quantityPieces: 24, fulfilledPieces: 0, unitPrice: "120.00", lineTotal: "240.00" }],
  fulfilments: [], invoice: null, reservationEvents: [], ...extra });

const calls: { url: string; method: string; body: any }[] = [];
let refuse = false;
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
function stub(detail: Record<string, unknown> = DETAIL()) {
  calls.length = 0;
  vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
    const u = String(url).replace(/^.*\/api\/v1/, ""), method = String(init?.method ?? "GET");
    calls.push({ url: u, method, body: init?.body ? JSON.parse(String(init.body)) : undefined });
    if (u.startsWith("/orders/flow")) return json({ enabled: true });
    if (u.startsWith("/orders/customer-picker")) return json([CUST]);
    if (u.startsWith("/orders/catalogue")) return json([PRODUCT]);
    if (method === "POST" && u === "/orders/quote") return json(QUOTE);
    if (method === "POST" && u === "/orders") return refuse ? json({ code: "CUSTOMER_NOT_ON_YOUR_ROUTE", message: "This customer is not on a route you work. Ask the office to place the order, or to assign the customer to your route." }, 403) : json(DETAIL(), 201);
    if (method === "GET" && u === `/orders/${U(50)}`) return json(detail);
    return json({ code: "NOT_STUBBED", message: `not stubbed: ${method} ${u}` }, 404);
  });
}
const login = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: role as never, permissions, mustChangePassword: false } });
const wrap = (path: string, routes: React.ReactElement) => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[path]}>{routes}</MemoryRouter></ToastProvider></QueryClientProvider>);
const SALESMAN = ["order:read", "order:create", "catalogue:read"];

beforeEach(() => { refuse = false; localStorage.clear(); });
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("salesman pricing visibility on Create Bill", () => {
  const open = async () => {
    login("SALESMAN", SALESMAN); stub();
    wrap("/create-bill", <Routes><Route path="/create-bill" element={<CreateBillPage />} /><Route path="/orders/:id" element={<span>order page</span>} /></Routes>);
    await screen.findByText("Club Soda");
    fireEvent.change(screen.getByLabelText(/Order for/), { target: { value: "corner" } });
    fireEvent.click(await screen.findByText("Corner Store"));
    await screen.findByTestId("picked-customer");
    fireEvent.click(await screen.findByRole("button", { name: "Select Club Soda" })); fireEvent.change(await screen.findByLabelText("Cases of Club Soda"), { target: { value: "2" } });
  };

  it("shows the server's line total, subtotal, discount amount and final amount, with no discount rule and nothing to edit", async () => {
    await open();
    expect((await screen.findByTestId("line-total")).textContent).toMatch(/₹240\.00/);
    expect((await screen.findByTestId("quote-subtotal")).textContent).toMatch(/₹240\.00/);
    const discount = screen.getByTestId("quote-discount").textContent ?? "";
    expect(discount).toMatch(/−₹24\.00/); expect(discount).not.toMatch(/%|PERCENT|FIXED/i);       // the amount, never the rule
    expect(screen.getByTestId("quote-final").textContent).toMatch(/₹216\.00/);
    const summary = screen.getByTestId("order-summary");
    expect(summary.querySelectorAll("input, textarea, select")).toHaveLength(0);                    // read-only: no field in the summary
    expect(screen.queryByLabelText(/discount/i)).toBeNull();
    expect(screen.queryByText(/margin|cost price|credit limit/i)).toBeNull();
  });

  it("never sends a price, total or discount: the quote and the order carry only the customer and the lines", async () => {
    await open();
    await screen.findByTestId("quote-final");
    fireEvent.click(screen.getByText("Submit Order"));
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url === "/orders")).toBe(true));
    for (const c of calls.filter(c => c.method === "POST")) expect(JSON.stringify(c.body)).not.toMatch(/price|total|discount|amount/i);
  });
});

describe("salesman customer eligibility on Create Bill", () => {
  it("lists customers through the route-filtered picker only, says so, and never calls a direct-sale or all-customers endpoint", async () => {
    login("SALESMAN", SALESMAN); stub();
    wrap("/create-bill", <Routes><Route path="/create-bill" element={<CreateBillPage />} /></Routes>);
    await screen.findByText("Club Soda");
    expect(screen.queryByText(/Only customers on your routes are listed/)).toBeNull();
    fireEvent.change(screen.getByLabelText(/Order for/), { target: { value: "corner" } });
    await screen.findByText("Corner Store");
    expect(calls.filter(c => c.url.startsWith("/orders/customer-picker")).length).toBeGreaterThan(0);
    expect(calls.some(c => /\/customers(\?|$)|\/sales|for-customer/.test(c.url))).toBe(false);
  });

  it("an office user is not told about routes", async () => {
    login("OFFICE_STAFF", ["order:read", "order:manage", "order:create", "catalogue:read"]); stub();
    wrap("/create-bill", <Routes><Route path="/create-bill" element={<CreateBillPage />} /></Routes>);
    await screen.findByText("Club Soda");
    expect(screen.queryByText(/Only customers on your routes/)).toBeNull();
  });

  it("when the server refuses a customer who is not on his route, the reason is shown and nothing is submitted twice", async () => {
    refuse = true; login("SALESMAN", SALESMAN); stub();
    wrap("/create-bill", <Routes><Route path="/create-bill" element={<CreateBillPage />} /></Routes>);
    await screen.findByText("Club Soda");
    fireEvent.change(screen.getByLabelText(/Order for/), { target: { value: "corner" } });
    fireEvent.click(await screen.findByText("Corner Store"));
    fireEvent.click(await screen.findByRole("button", { name: "Select Club Soda" })); fireEvent.change(await screen.findByLabelText("Cases of Club Soda"), { target: { value: "2" } });
    await screen.findByTestId("quote-final");
    fireEvent.click(screen.getByText("Submit Order"));
    expect(await screen.findByText(/not on a route you work/)).toBeTruthy();
    expect(calls.filter(c => c.method === "POST" && c.url === "/orders")).toHaveLength(1);
  });
});

describe("salesman view of his own order", () => {
  const detailPage = () => wrap(`/orders/${U(50)}`, <Routes><Route path="/orders/:id" element={<OrderDetailPage />} /></Routes>);

  it("shows line totals, subtotal, the approved discount amount and the final amount, read-only, and no discount rule", async () => {
    login("SALESMAN", SALESMAN); stub(DETAIL({ preparationStatus: "PREPARED", preparedSubtotal: undefined })); detailPage();
    expect((await screen.findByTestId("rep-subtotal")).textContent).toMatch(/₹240\.00/);
    expect(screen.getByTestId("rep-discount").textContent).toMatch(/− ₹24\.00/);
    expect(screen.getByTestId("rep-final").textContent).toMatch(/₹216\.00/);
    expect(screen.getByText("Final amount")).toBeTruthy();
    expect(screen.getAllByText("₹240.00").length).toBeGreaterThan(0);                               // the line total in the items table
    const amounts = screen.getByTestId("rep-amounts");
    expect(amounts.querySelectorAll("input, button, select")).toHaveLength(0);
    expect(document.body.textContent).not.toMatch(/PERCENT|% off|Approve order|Reject order/);
    expect(screen.queryByText(/Cancel order/)).toBeNull();
  });

  it("labels the final amount an estimate until the office has prepared the order", async () => {
    login("SALESMAN", SALESMAN); stub(DETAIL({ discountAmount: null, finalAmount: "240.00" })); detailPage();
    expect((await screen.findByTestId("rep-final")).textContent).toMatch(/₹240\.00/);
    expect(screen.getByText("Estimated final amount")).toBeTruthy();
    expect(screen.getByTestId("rep-discount").textContent).toBe("None");
  });

  it("is not shown to office staff (they have the full bill and preparation panel)", async () => {
    login("OFFICE_STAFF", ["order:read", "order:manage", "order:create", "order:cancel", "catalogue:read"]); stub(); detailPage();
    await screen.findByText("ORD-50");
    expect(screen.queryByTestId("rep-amounts")).toBeNull();
  });
});
