import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { OrderDetailPage } from "../OrdersPage.tsx";

// Phase D: what each role sees and can do on the order screen. Every fact shown is the server's; these tests only drive the page against a stubbed API.

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const base = (over: Record<string, unknown> = {}) => ({ id: U(50), orderNumber: "ORD-2612-00050", orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-16T05:00:00Z", customerId: U(2), shopName: "Hill Shop",
  subtotal: "240.00", grandTotal: "240.00", salesmanId: null, salesmanName: null, lineCount: 1, pieces: 24, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null,
  sourceLocation: null, items: [], fulfilments: [], invoice: null, reservationEvents: [], ...over });
const login = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: role as never, permissions, mustChangePassword: false } });
const STAFF = ["order:read", "order:manage", "order:create", "order:cancel"], SALES = ["order:read", "order:create"], CUSTOMER = ["order:read", "order:place", "order:cancel"];
const calls: { url: string; method: string; body: unknown }[] = [];
let order: Record<string, unknown> = base();
const stub = () => { calls.length = 0; vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
  const u = String(url).replace(/^.*\/api\/v1/, ""), method = String(init?.method ?? "GET");
  calls.push({ url: u, method, body: init?.body ? JSON.parse(String(init.body)) : undefined });
  return u.startsWith("/orders/flow") ? json({ enabled: true }) : u.includes("/approval-preview") ? json({ subtotal: "240.00", discountType: null, discountValue: null, discountAmount: "0", finalAmount: "240", defaultDiscountType: null, defaultDiscountValue: null, stock: [{ productName: "Cola", orderedPieces: 24, availablePieces: 100, enough: true, unpriced: false }] }) : json(order);
}); };
const page = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[`/orders/${U(50)}`]}>
  <Routes><Route path="/orders/:id" element={<OrderDetailPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);

beforeEach(() => { vi.setConfig({ testTimeout: 20_000 }); order = base(); });
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("order review by role", () => {
  it("staff see Approve and Reject on a submitted order; approving takes a note and posts to confirm", async () => {
    login("OFFICE_STAFF", STAFF); stub(); page();
    expect(await screen.findByText("ORD-2612-00050")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Reject order" })).toBeTruthy();
    expect(screen.queryByText(/Confirm and keep stock/)).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Approve order" }));
    expect(await screen.findByText("Approve this order")).toBeTruthy();
    order = base({ status: "CONFIRMED" });
    fireEvent.change(screen.getByLabelText(/Note/), { target: { value: "checked" } });
    await waitFor(() => expect((screen.getAllByRole("button", { name: "Approve order" }).pop() as HTMLButtonElement).disabled).toBe(false));
    expect(screen.getByLabelText("Stock check").textContent).toContain("24 pieces ordered, 100 pieces available");
    fireEvent.click(screen.getAllByRole("button", { name: "Approve order" }).pop()!);
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url === `/orders/${U(50)}/confirm`)).toBe(true));
    expect(calls.find(c => c.method === "POST")!.body).toEqual({ note: "checked", discount: { mode: "NONE" } });
  });

  it("the progress strip names who approved and when for staff, and only the steps for a customer", async () => {
    order = base({ status: "CONFIRMED", confirmedAt: "2026-12-16T06:30:00Z", confirmedByName: "Office One" });
    login("OFFICE_STAFF", STAFF); stub(); page();
    const strip = await screen.findByLabelText("Order progress");
    expect(strip.textContent).toContain("✓ Approved");
    expect(strip.textContent).toContain("by Office One");
    expect(strip.textContent).toContain("○ Invoice issued");
    cleanup(); useAuth.getState().clear();
    order = base({ status: "CONFIRMED", confirmedAt: "2026-12-16T06:30:00Z" });
    login("CUSTOMER", CUSTOMER); stub(); page();
    const mine = await screen.findByLabelText("Order progress");
    expect(mine.textContent).toContain("✓ Approved");
    expect(mine.textContent).not.toContain("Office One");
  });

  it("customers and salesmen get read-only status: no approve, reject, discount or invoice action", async () => {
    for (const [role, perms] of [["SALESMAN", SALES], ["CUSTOMER", CUSTOMER]] as const) {
      cleanup(); useAuth.getState().clear(); order = base(); login(role, [...perms]); stub(); page();
      expect(await screen.findByText("ORD-2612-00050"), role).toBeTruthy();
      for (const name of [/approve/i, /reject/i, /discount/i, /issue invoice/i, /record delivery/i]) expect(screen.queryByRole("button", { name }), `${role} ${name}`).toBeNull();
      expect(calls.filter(c => c.method !== "GET"), role).toEqual([]);
    }
  });

  it("a rejected order shows the creator the reason and shows the strip ending at Rejected", async () => {
    order = base({ status: "REJECTED", rejectionReason: "Price list is being revised", rejectedAt: "2026-12-16T07:00:00Z" });
    login("CUSTOMER", CUSTOMER); stub(); page();
    expect(await screen.findByText(/Price list is being revised/)).toBeTruthy();
    expect((await screen.findByLabelText("Order progress")).textContent).toContain("✓ Rejected");
    expect(screen.queryByRole("button", { name: /approve/i })).toBeNull();
  });

  it("an approved order with an issued invoice shows Invoice issued as done", async () => {
    order = base({ status: "INVOICED", confirmedAt: "2026-12-16T06:30:00Z", invoice: { id: U(7), invoiceNumber: "INV-1", status: "ISSUED", invoiceDate: "2026-12-16" } });
    login("CUSTOMER", CUSTOMER); stub(); page();
    expect((await screen.findByLabelText("Order progress")).textContent).toContain("✓ Invoice issued");
  });
});

describe("approval with a discount", () => {
  it("shows the server's payable amount and sends the chosen discount; office staff are told it needs the administrator", async () => {
    login("OFFICE_STAFF", STAFF); stub(); page();
    fireEvent.click(await screen.findByRole("button", { name: "Approve order" }));
    fireEvent.click(screen.getByRole("button", { name: "Percent (%)" }));
    fireEvent.change(screen.getByLabelText(/^Discount percentage/), { target: { value: "5" } });
    expect(screen.getByText(/needs the administrator's approval/)).toBeTruthy();
    expect((await screen.findByTestId("approval-amounts")).textContent).toContain("Final payable if approved");
    await waitFor(() => expect((screen.getAllByRole("button", { name: "Approve order" }).pop() as HTMLButtonElement).disabled).toBe(false));
    fireEvent.click(screen.getAllByRole("button", { name: "Approve order" }).pop()!);
    await waitFor(() => expect(calls.some(c => c.method === "POST")).toBe(true));
    expect(calls.find(c => c.method === "POST")!.body).toEqual({ discount: { mode: "PERCENT", value: "5" } });
  });

  it.each([["PERCENT", "10.00", "24.00", "216.00", "Discount (10%)"], ["FIXED", "50.00", "50.00", "190.00", "Discount −"]])("the header total is the payable amount after a %s discount, with gross and discount below", async (type, value, off, payable, label) => {
    login("OFFICE_STAFF", STAFF); order = base({ status: "CONFIRMED", discountType: type, discountValue: value, discountAmount: off, finalAmount: payable, grossAmount: "240.00", payableAmount: payable }); stub(); page();
    const total = await screen.findByTestId("order-total");
    expect(total.querySelector("b")!.textContent).toContain(payable);
    expect(total.textContent).toContain("Gross");
    expect(total.textContent).toContain(label);
  });

  it("with no discount the header total is the gross amount and shows no breakdown", async () => {
    login("OFFICE_STAFF", STAFF); order = base({ grossAmount: "240.00", payableAmount: "240.00" }); stub(); page();
    const total = await screen.findByTestId("order-total");
    expect(total.querySelector("b")!.textContent).toContain("240.00");
    expect(total.textContent).not.toContain("Discount");
  });
});

describe("edit before approval, locked after it", () => {
  it("staff get Edit order only while the server says the order is editable, with its source", async () => {
    order = base({ editable: true, lockedAt: null, origin: "CUSTOMER", createdByName: "Shop Owner", billingRev: 0 });
    login("ADMIN", STAFF); stub(); page();
    expect((await screen.findByRole("link", { name: /Edit order/ })).getAttribute("href")).toBe(`/orders/${U(50)}/edit`);
    expect(screen.getByTestId("order-source").textContent).toBe("Customer order · placed by Shop Owner");
    expect(screen.queryByText("Approved order")).toBeNull();
  });

  it("an approved order offers only the invoice or cancel-and-replace, even to the administrator", async () => {
    order = base({ status: "CONFIRMED", editable: false, lockedAt: "2026-12-16T06:30:00Z", preparationStatus: "PREPARED", discountConfirmed: true, billingRev: 4 });
    login("ADMIN", [...STAFF, "discount:approve", "invoice:manage"]); stub(); page();
    expect(await screen.findByText("Approved order")).toBeTruthy();
    expect(screen.getByRole("button", { name: /Issue invoice/ })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Cancel and replace" })).toBeTruthy();
    expect(screen.queryByRole("link", { name: /Edit order/ })).toBeNull();
    expect(screen.queryByRole("button", { name: /Change quantities|Start preparation|Confirm discount/ })).toBeNull();
  });

  it("Record delivery stays disabled until the invoice is issued, with the approved box above the items", async () => {
    order = base({ status: "CONFIRMED", editable: false, lockedAt: "2026-12-16T06:30:00Z", invoice: null });
    login("ADMIN", [...STAFF, "invoice:manage"]); stub(); page();
    const box = await screen.findByText("Approved order");
    expect((screen.getByRole("button", { name: /Record delivery/ }) as HTMLButtonElement).disabled).toBe(true);
    expect(screen.getByText("Issue the invoice first to record delivery.")).toBeTruthy();
    expect(box.compareDocumentPosition(screen.getByText("Items")) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  it("a customer never sees the edit or approved-order controls", async () => {
    order = base({ status: "CONFIRMED", lockedAt: "2026-12-16T06:30:00Z" });
    login("CUSTOMER", CUSTOMER); stub(); page();
    expect(await screen.findByText("ORD-2612-00050")).toBeTruthy();
    expect(screen.queryByText("Approved order")).toBeNull();
    expect(screen.queryByRole("link", { name: /Edit order/ })).toBeNull();
  });
});
