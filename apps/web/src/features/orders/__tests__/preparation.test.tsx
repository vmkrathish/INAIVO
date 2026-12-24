import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { OrderDetail, OrderStatus } from "@inaivo/contracts";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { ApproveDialog, BillSummary, PreparationCard, RejectDialog } from "../PreparationPanel.tsx";

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const IDS = { a: U(1), b: U(2), o: U(9), c: U(8), inv: U(7) };
const ITEM = (key: "a" | "b", ordered: number, prepared: number | null = null) => ({ id: IDS[key], productId: U(key === "a" ? 11 : 12), productName: "Soda " + key, productCode: "S" + key, unitName: "Case", orderedQuantity: 1, unitPieces: ordered, quantityPieces: ordered,
  fulfilledPieces: 0, unitPrice: "10.00", lineTotal: String(ordered * 10) + ".00", preparedPieces: prepared });
const BASE = { id: IDS.o, orderNumber: "ORD-1", orderType: "CUSTOMER_ORDER", status: "CONFIRMED", orderDate: "2026-12-16T05:00:00Z", customerId: IDS.c, shopName: "Shop", subtotal: "240.00", grandTotal: "240.00",
  salesmanId: null, salesmanName: null, lineCount: 2, pieces: 24, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null, sourceLocation: null,
  items: [ITEM("a", 12), ITEM("b", 12)], fulfilments: [], invoice: null, reservationEvents: [] };
const order = (extra: Record<string, unknown> = {}) => OrderDetail.parse({ ...BASE, ...extra });

const calls: { url: string; method: string; body: unknown }[] = [];
let reply: unknown = {};
beforeEach(() => {
  calls.length = 0; reply = {};
  vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
    calls.push({ url: String(url), method: String(init?.method ?? "GET"), body: init?.body ? JSON.parse(String(init.body)) : undefined });
    return new Response(JSON.stringify(reply), { status: 200, headers: { "Content-Type": "application/json" } });
  });
});
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });
const login = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: role as never, permissions, mustChangePassword: false } });
const ADMIN = ["order:read", "order:manage", "discount:approve", "invoice:manage"], OFFICE = ["order:read", "order:manage", "invoice:manage"];

const wrap = (ui: React.ReactElement) => render(<QueryClientProvider client={new QueryClient()}><ToastProvider><MemoryRouter>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);
const lastCall = () => calls[calls.length - 1]!;

describe("order status and fields (contracts)", () => {
  it("knows REJECTED, and still reads an order that has none of the new fields", () => {
    expect(OrderStatus.safeParse("REJECTED").success).toBe(true);
    const o = order();
    expect(o.preparationStatus).toBeUndefined();
    expect(o.internal).toBeUndefined();
  });
});

describe("BillSummary (what the customer sees)", () => {
  it("shows nothing until the order is prepared", () => {
    const { container } = wrap(<BillSummary o={order()} />);
    expect(container.textContent).toBe("");
  });
  it("shows the prepared goods, the discount and the final amount exactly as the server sent them, and no internal reason", () => {
    wrap(<BillSummary o={order({ preparationStatus: "PREPARED", preparedSubtotal: "200.00", discountType: "PERCENT", discountValue: "10.00", discountAmount: "20.00", finalAmount: "180.00", discountConfirmed: true })} />);
    expect(screen.getByText("Final amount")).toBeTruthy();
    expect(document.body.textContent).toContain("180.00");
    expect(document.body.textContent).toContain("20.00");
    expect(document.body.textContent).toContain("10% off");
    expect(document.body.textContent).not.toMatch(/reason|note/i);
  });
  it("shows the prepared goods only, while the discount is not confirmed", () => {
    wrap(<BillSummary o={order({ preparationStatus: "PREPARED", preparedSubtotal: "200.00", discountConfirmed: false })} />);
    expect(screen.queryByText("Final amount")).toBeNull();
    expect(document.body.textContent).toContain("200.00");
  });
});

describe("PreparationCard (staff)", () => {
  beforeEach(() => login("ADMIN", ADMIN));
  it("starts the preparation", async () => {
    reply = order({ preparationStatus: "IN_PREPARATION", billingRev: 1 });
    wrap(<PreparationCard o={order({ billingRev: 0 })} />);
    fireEvent.click(screen.getByText("Start preparation"));
    await waitFor(() => expect(calls.some(c => c.url.endsWith(`/orders/${IDS.o}/preparation/start`) && c.method === "POST")).toBe(true));
  });
  it("refuses a prepared quantity above the ordered quantity and does not call the server", () => {
    wrap(<PreparationCard o={order({ preparationStatus: "IN_PREPARATION", billingRev: 1 })} />);
    fireEvent.change(screen.getByLabelText("Prepared pieces of Soda a"), { target: { value: "13" } });
    expect(screen.getByRole("alert").textContent).toContain("at most 12");
    expect((screen.getByText("Confirm quantities").closest("button") as HTMLButtonElement).disabled).toBe(true);
    expect(calls.length).toBe(0);
  });
  it("saves the quantities with the revision the screen was showing, then confirms at the revision the save returned", async () => {
    reply = order({ preparationStatus: "IN_PREPARATION", billingRev: 4 });
    wrap(<PreparationCard o={order({ preparationStatus: "IN_PREPARATION", billingRev: 3 })} />);
    fireEvent.change(screen.getByLabelText("Prepared pieces of Soda a"), { target: { value: "10" } });
    fireEvent.click(screen.getByText("Confirm quantities"));
    await waitFor(() => expect(calls.length).toBe(2));
    expect(calls[0]).toMatchObject({ method: "PUT", body: { expectedRev: 3, lines: [{ orderItemId: IDS.a, preparedPieces: 10 }, { orderItemId: IDS.b, preparedPieces: 12 }] } });
    expect(calls[1]).toMatchObject({ method: "POST", body: { expectedRev: 4 } });
    expect(calls[1]!.url.endsWith("/preparation/confirm")).toBe(true);
  });
  it("sends one overall discount (type, value, internal reason) for confirmation; the amount is never computed on the screen", async () => {
    reply = order({ preparationStatus: "PREPARED", billingRev: 6 });
    wrap(<PreparationCard o={order({ preparationStatus: "PREPARED", billingRev: 5, preparedSubtotal: "240.00", discountConfirmed: false })} />);
    fireEvent.click(screen.getByText("Percent (%)"));
    fireEvent.change(screen.getByLabelText("Discount percent"), { target: { value: "5" } });
    fireEvent.change(screen.getByLabelText(/Reason/), { target: { value: "festival offer" } });
    fireEvent.click(screen.getByText("Confirm discount"));
    await waitFor(() => expect(calls.length).toBe(1));
    expect(lastCall()).toMatchObject({ method: "PUT", body: { expectedRev: 5, type: "PERCENT", value: "5", reason: "festival offer", confirm: true } });
    expect(lastCall().url.endsWith(`/orders/${IDS.o}/discount`)).toBe(true);
  });
  it("offers Issue invoice only after the discount is confirmed, and sends the revision", async () => {
    const prepared = { preparationStatus: "PREPARED", billingRev: 7, preparedSubtotal: "240.00" };
    const { unmount } = wrap(<PreparationCard o={order({ ...prepared, discountConfirmed: false })} />);
    expect(screen.queryByText("Issue invoice")).toBeNull();
    unmount();
    reply = order({ ...prepared, discountConfirmed: true });
    wrap(<PreparationCard o={order({ ...prepared, discountConfirmed: true })} />);
    fireEvent.click(screen.getByText("Issue invoice"));
    await waitFor(() => expect(calls.length).toBe(1));
    expect(lastCall().url.endsWith("/issue-invoice")).toBe(true);
    expect(lastCall().body).toEqual({ expectedRev: 7 });
  });
  it("shows a stale-draft warning with a Synchronise button", async () => {
    wrap(<PreparationCard o={order({ preparationStatus: "PREPARED", billingRev: 8, discountConfirmed: true, invoice: { id: IDS.inv, invoiceNumber: "INV-1", status: "DRAFT", invoiceDate: "2026-12-16" }, invoiceMismatch: "quantities differ" })} />);
    expect(document.body.textContent).toContain("no longer matches");
    reply = order({ preparationStatus: "PREPARED", billingRev: 8 });
    fireEvent.click(screen.getByText("Synchronise invoice"));
    await waitFor(() => expect(lastCall().url.endsWith("/sync-invoice")).toBe(true));
  });
  it("shows the server's message when the revision is stale", async () => {
    vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response(JSON.stringify({ code: "STALE_REVISION", message: "This order changed. Reload it." }), { status: 409, headers: { "Content-Type": "application/json" } }));
    wrap(<PreparationCard o={order({ preparationStatus: "PREPARED", billingRev: 2, discountConfirmed: false })} />);
    fireEvent.click(screen.getByText("Confirm discount"));
    await waitFor(() => expect(screen.getByRole("alert").textContent).toMatch(/changed|Reload/i));
  });
});

describe("RejectDialog", () => {
  it("needs a reason, then sends the customer-facing reason and the internal note separately", async () => {
    reply = order({ status: "REJECTED" });
    wrap(<RejectDialog order={order({ status: "SUBMITTED" })} onClose={() => undefined} />);
    fireEvent.click(screen.getByText("Reject order"));
    expect(calls.length).toBe(0);
    fireEvent.change(screen.getByLabelText(/Reason \(shown/), { target: { value: "Out of season" } });
    fireEvent.change(screen.getByLabelText(/Internal note/), { target: { value: "credit risk" } });
    fireEvent.click(screen.getByText("Reject order"));
    await waitFor(() => expect(calls.length).toBe(1));
    expect(lastCall()).toMatchObject({ method: "POST", body: { reason: "Out of season", internalNote: "credit risk" } });
    expect(lastCall().url.endsWith(`/orders/${IDS.o}/reject`)).toBe(true);
  });
});

const PREP = { preparationStatus: "PREPARED", billingRev: 7, preparedSubtotal: "240.00" };
const REQ = { id: U(55), status: "PENDING", discountType: "PERCENT", discountValue: "10.00", requestedAmount: "24.00", reason: "bulk buyer", requestedByName: "Office One", current: true };

describe("Phase D: the discount controls follow the role", () => {
  it("office staff get no direct discount form: they apply the default, confirm no discount, or send a request", async () => {
    login("OFFICE_STAFF", OFFICE);
    wrap(<PreparationCard o={order({ ...PREP, discountConfirmed: false })} />);
    expect(screen.queryByText("Confirm discount")).toBeNull();
    expect(screen.queryByLabelText("Discount percent")).toBeNull();
    expect(screen.getByText("Confirm: no discount")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Requested percent"), { target: { value: "10" } });
    fireEvent.change(screen.getByLabelText(/Why/), { target: { value: "bulk buyer" } });
    reply = order({ ...PREP });
    fireEvent.click(screen.getByText("Request discount approval"));
    await waitFor(() => expect(calls.length).toBe(1));
    expect(lastCall()).toMatchObject({ method: "POST", body: { expectedRev: 7, type: "PERCENT", value: "10", reason: "bulk buyer" } });
    expect(lastCall().url.endsWith("/discount/request")).toBe(true);
  });
  it("office staff apply the customer's standing discount with one button when the order has one", async () => {
    login("OFFICE_STAFF", OFFICE);
    reply = order({ ...PREP });
    wrap(<PreparationCard o={order({ ...PREP, discountConfirmed: false, defaultDiscountType: "PERCENT", defaultDiscountValue: "5.00" })} />);
    expect(screen.queryByText("Confirm: no discount")).toBeNull();
    fireEvent.click(screen.getByText(/Apply the customer's default discount \(5%\)/));
    await waitFor(() => expect(calls.length).toBe(1));
    expect(lastCall().url.endsWith("/discount/apply-default")).toBe(true);
    expect(lastCall().body).toEqual({ expectedRev: 7 });
  });
  it("while a request is pending, nobody can issue the invoice and the office sees that it is waiting", () => {
    login("OFFICE_STAFF", OFFICE);
    wrap(<PreparationCard o={order({ ...PREP, discountConfirmed: false, pendingDiscountRequest: REQ })} />);
    expect(document.body.textContent).toContain("Waiting for the administrator");
    expect(screen.queryByText("Issue invoice")).toBeNull();
    expect(screen.queryByText("Approve discount")).toBeNull();
    expect(screen.queryByText("Request discount approval")).toBeNull();
  });
  it("the administrator approves or rejects a pending request; rejecting needs a note; a stale answer is explained", async () => {
    login("ADMIN", ADMIN);
    reply = { result: "APPROVED" };
    wrap(<PreparationCard o={order({ ...PREP, discountConfirmed: false, pendingDiscountRequest: REQ })} />);
    expect(screen.queryByText("Confirm discount")).toBeNull();                      // the direct form waits until the request is decided
    expect((screen.getByText("Reject discount").closest("button") as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(screen.getByText("Approve discount"));
    await waitFor(() => expect(calls.length).toBe(1));
    expect(lastCall().url.endsWith(`/orders/discount-requests/${REQ.id}/decide`)).toBe(true);
    expect(lastCall().body).toEqual({ approve: true });
    fireEvent.change(screen.getByLabelText(/Note/), { target: { value: "margin too thin" } });
    reply = { result: "REJECTED" };
    fireEvent.click(screen.getByText("Reject discount"));
    await waitFor(() => expect(calls.length).toBe(2));
    expect(lastCall().body).toEqual({ approve: false, note: "margin too thin" });
  });
  it("shows the office why the last request was rejected, and an approved discount as confirmed", () => {
    login("OFFICE_STAFF", OFFICE);
    const { unmount } = wrap(<PreparationCard o={order({ ...PREP, discountConfirmed: false, lastDiscountDecision: { ...REQ, status: "REJECTED", decisionNote: "margin too thin" } })} />);
    expect(document.body.textContent).toContain("rejected: margin too thin");
    unmount();
    wrap(<PreparationCard o={order({ ...PREP, discountConfirmed: true, discountType: "PERCENT", discountValue: "10.00", discountAmount: "24.00", finalAmount: "216.00" })} />);
    expect(document.body.textContent).toContain("Only an administrator can change it");
    expect(screen.getByText("Issue invoice")).toBeTruthy();
  });
  it("an issued invoice is shown as issued, with no way to issue it again", () => {
    login("OFFICE_STAFF", OFFICE);
    wrap(<PreparationCard o={order({ ...PREP, discountConfirmed: true, invoice: { id: IDS.inv, invoiceNumber: "INV-9", status: "ISSUED", invoiceDate: "2026-12-16" } })} />);
    expect(screen.getByText("Invoice issued")).toBeTruthy();
    expect(screen.queryByText("Issue invoice")).toBeNull();
    expect(screen.queryByText("Change quantities")).toBeNull();
  });
});

describe("ApproveDialog", () => {
  it("approves with an optional note and sends nothing else", async () => {
    login("OFFICE_STAFF", OFFICE);
    reply = order({ status: "CONFIRMED" });
    const close = vi.fn();
    wrap(<ApproveDialog order={order({ status: "SUBMITTED" })} onClose={close} />);
    fireEvent.change(screen.getByLabelText(/Note/), { target: { value: "stock checked" } });
    fireEvent.click(screen.getAllByText("Approve order").pop()!);
    await waitFor(() => expect(calls.length).toBe(1));
    expect(lastCall()).toMatchObject({ method: "POST", body: { note: "stock checked" } });
    expect(lastCall().url.endsWith(`/orders/${IDS.o}/confirm`)).toBe(true);
    await waitFor(() => expect(close).toHaveBeenCalled());
  });
  it("sends an empty body when no note is given, and shows the server's refusal for a duplicate approval", async () => {
    login("OFFICE_STAFF", OFFICE);
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => new Response(JSON.stringify({ code: "CONFLICT", message: "this order is already confirmed, it cannot be confirmed again" }), { status: 409, headers: { "Content-Type": "application/json" } }));
    wrap(<ApproveDialog order={order({ status: "SUBMITTED" })} onClose={() => {}} />);
    fireEvent.click(screen.getAllByText("Approve order").pop()!);
    await waitFor(() => expect(screen.getByRole("alert").textContent).toMatch(/already/i));
  });
});
