import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ShopPage } from "../features/orders/ShopPage.tsx";
import { OrderDetailPage } from "../features/orders/OrdersPage.tsx";
import { ReturnsPage } from "../features/orders/ReturnsPage.tsx";
import { ClosingPage } from "../features/orders/ClosingPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const base = { id: id(1), fullName: "U", email: null, phone: "9000000001", mustChangePassword: false };
const CUSTOMER = { ...base, role: "CUSTOMER" as const, permissions: ["order:read", "order:place", "return:read", "return:request"] };
const OFFICE = { ...base, role: "OFFICE_STAFF" as const, permissions: ["order:read", "order:manage", "return:read", "return:manage", "closing:read", "closing:review"] };
const SALES = { ...base, role: "SALESMAN" as const, permissions: ["order:read", "sale:create", "closing:read", "closing:submit"] };
const as = (u: typeof CUSTOMER | typeof OFFICE | typeof SALES) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: u });
const mount = (ui: JSX.Element, path = "/") => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[path]}><Routes><Route path="/orders/:id" element={ui} /><Route path="*" element={ui} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);

const unit = { id: id(20), unitCode: "CASE", displayName: "Case of 9", pieceQuantity: 9, unitPrice: "80.00" };
const cat = [{ productId: id(10), productCode: "P-10", name: "Sample Soap", brand: "Acme", priced: true, units: [unit], availability: "AVAILABLE" }];
const orderDetail = (over: Record<string, unknown> = {}) => ({
  id: id(30), orderNumber: "ORD-2611-00001", orderType: "CUSTOMER_ORDER", status: "CONFIRMED", orderDate: "2026-11-15T05:00:00Z", grandTotal: "160.00", customerId: id(5), shopName: "Raja Stores", salesmanId: null, salesmanName: null,
  lineCount: 1, pieces: 18, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: "2026-11-15T05:10:00Z", cancelledAt: null, cancelReason: null, sourceLocation: "Main Godown",
  items: [{ id: id(31), productId: id(10), productCode: "P-10", productName: "Sample Soap", unitName: "Case of 9", orderedQuantity: 2, quantityPieces: 18, fulfilledPieces: 0, unitPrice: "80.00", lineTotal: "160.00", reservedPieces: 18, consumedPieces: 0, releasedPieces: 0, reservationStatus: "ACTIVE" }],
  fulfilments: [], invoice: null, reservationEvents: [], ...over,
});

beforeEach(() => { cleanup(); try { localStorage.clear(); } catch { /* ignore */ } as(CUSTOMER); });
afterEach(() => vi.restoreAllMocks());

describe("Customer shop", () => {
  it("places an order with an idempotency key, never sends a price, and reuses the key on a retry", async () => {
    const posts: { key: string | null; body: string }[] = [];
    let fail = true;
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const url = String(input);
      if (init?.method === "POST") {
        const h = new Headers(init.headers);
        posts.push({ key: h.get("Idempotency-Key"), body: String(init.body) });
        return fail ? json({ code: "INSUFFICIENT_STOCK", message: "Not enough stock" }, 409) : json(orderDetail({ status: "SUBMITTED" }), 201);
      }
      return url.includes("/orders/catalogue") ? json(cat) : json({});
    });
    mount(<ShopPage />);
    await screen.findByText("Sample Soap");
    fireEvent.click(screen.getByRole("button", { name: /^Add$/ }));
    fireEvent.click(screen.getByRole("button", { name: /place order/i }));
    await waitFor(() => expect(posts.length).toBe(1));
    expect(await screen.findByText(/not enough stock/i)).toBeTruthy();
    fail = false;
    fireEvent.click(screen.getByRole("button", { name: /place order/i }));
    await waitFor(() => expect(posts.length).toBe(2));
    expect(posts[0]!.key).toBeTruthy();
    expect(posts[1]!.key).toBe(posts[0]!.key);
    for (const p of posts) { expect(p.body).not.toMatch(/price|total|amount/i); expect(JSON.parse(p.body).items[0].quantity).toBe(1); }
  });

  it("blocks an empty cart without calling the server", async () => {
    const f = vi.spyOn(globalThis, "fetch").mockImplementation(async () => json(cat));
    mount(<ShopPage />);
    await screen.findByText("Sample Soap");
    fireEvent.click(screen.getByRole("button", { name: /place order/i }));
    expect(await screen.findByText(/add at least one product/i)).toBeTruthy();
    expect(f.mock.calls.some(([, i]) => i?.method === "POST")).toBe(false);
  });
});

describe("Order detail", () => {
  it("lets staff record a delivery with a fresh key, and hides staff actions from a customer", async () => {
    as(OFFICE);
    const calls: { url: string; key: string | null; body: string }[] = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const url = String(input);
      if (init?.method === "POST") { calls.push({ url, key: new Headers(init.headers).get("Idempotency-Key"), body: String(init.body) }); return json(orderDetail({ status: "DELIVERED", fulfilledPieces: 18 })); }
      return json(orderDetail());
    });
    mount(<OrderDetailPage />, `/orders/${id(30)}`);
    fireEvent.click(await screen.findByRole("button", { name: /record delivery/i }));
    fireEvent.click(screen.getAllByRole("button", { name: /record delivery/i }).pop()!);
    await waitFor(() => expect(calls.length).toBe(1));
    expect(calls[0]!.url).toMatch(/\/orders\/.+\/fulfil$/);
    expect(calls[0]!.key).toBeTruthy();
    expect(JSON.parse(calls[0]!.body)).toMatchObject({ source: "GODOWN", lines: [{ pieces: 18 }] });
    cleanup(); vi.restoreAllMocks();
    as(CUSTOMER);
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json(orderDetail({ status: "SUBMITTED", sourceLocation: null })));
    mount(<OrderDetailPage />, `/orders/${id(30)}`);
    await screen.findByText("ORD-2611-00001");
    expect(screen.queryByRole("button", { name: /confirm and keep stock/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /record delivery/i })).toBeNull();
    expect(screen.getByRole("button", { name: /cancel order/i })).toBeTruthy();
  });

  it("shows no cancel button on a delivered order", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json(orderDetail({ status: "DELIVERED", fulfilledPieces: 18 })));
    mount(<OrderDetailPage />, `/orders/${id(30)}`);
    await screen.findByText("ORD-2611-00001");
    expect(screen.queryByRole("button", { name: /cancel order/i })).toBeNull();
    expect(screen.getByRole("button", { name: /request return/i })).toBeTruthy();
  });
});

describe("Returns", () => {
  const ret = { id: id(40), returnNumber: "RET-2611-00001", status: "REQUESTED", requestedAt: "2026-11-15T06:00:00Z", reason: "Leaking", orderId: id(30), orderNumber: "ORD-2611-00001", customerId: id(5), shopName: "Raja Stores",
    reviewNote: null, reviewedAt: null, completedAt: null, reviewedByName: null, evidenceFileId: null, lineCount: 1, pieces: 3, pendingInspection: 0,
    items: [{ id: id(41), productId: id(10), productCode: "P-10", productName: "Sample Soap", quantityPieces: 3, approvedQuantityPieces: 0, unitValue: "8.89", approvedValue: "0.00", outcome: null, postedAt: null, note: null }] };
  it("does not offer the damaged outcome to office staff", async () => {
    as(OFFICE);
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => { const u = String(input); return u.includes("/returns/" + id(40)) ? json(ret) : u.includes("/returns") ? json({ items: [{ ...ret }], total: 1 }) : json([]); });
    mount(<ReturnsPage />);
    fireEvent.click(await screen.findByRole("button", { name: /review/i }));
    await screen.findByText(/Leaking/);
    const opts = Array.from(document.querySelectorAll("select option")).map(o => o.textContent);
    expect(opts.some(t => /Good: back in stock/.test(t ?? ""))).toBe(true);
    expect(opts.some(t => /Damaged/.test(t ?? ""))).toBe(false);
  });
});

describe("Daily closing", () => {
  it("never shows the expected quantity to the salesman doing the count", async () => {
    as(SALES);
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => {
      const u = String(input);
      if (u.includes("/closings/preview")) return json({ vehicle: { id: id(50), vehicleName: "Van 1", registrationNumber: "TN01" }, products: [{ productId: id(10), productCode: "P-10", productName: "Sample Soap", piecesPerCase: 9 }], today: null });
      return json({ items: [], total: 0 });
    });
    mount(<ClosingPage />);
    fireEvent.click(await screen.findByRole("button", { name: /start today's count/i }));
    await screen.findByLabelText(/Sample Soap/);
    expect(screen.queryByText(/books say|expected/i)).toBeNull();
  });
});
