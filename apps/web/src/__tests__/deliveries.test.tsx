import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { Layout } from "../features/layout/Layout.tsx";
import { DeliveriesPage } from "../features/deliveries/DeliveriesPage.tsx";
import { DeliveryDetailPage } from "../features/deliveries/DeliveryDetailPage.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const U = "00000000-0000-4000-8000-0000000000";
const id = (n: number) => `${U}${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const SALES = { role: "SALESMAN", permissions: ["delivery:read", "delivery:record", "invoice:read", "dispatch:read"] };
const OFFICE = { role: "OFFICE_STAFF", permissions: ["delivery:read", "delivery:record", "delivery:review", "invoice:read", "dispatch:read"] };
const as = (u: { role: string; permissions: string[] }) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, ...u } as never });
const mount = (ui: React.ReactNode, at = "/") => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider>
  <MemoryRouter initialEntries={[at]}><Routes><Route path="/" element={ui} /><Route path="/deliveries/:id" element={ui} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);

let calls: { url: string; method: string; body?: string; headers: Headers }[] = [];
let detail: Record<string, unknown>;
const row = (over: Record<string, unknown> = {}) => ({ id: id(50), deliveryNumber: "DLV-000001", status: "OUT_FOR_DELIVERY", attemptsUsed: 0, attemptLimit: 3, reviewRequired: false, createdAt: "2026-12-01T09:00:00Z", closedAt: null,
  invoiceId: id(60), invoiceNumber: "SRS-01", invoiceSource: "MANUAL", customerId: id(70), shopName: "Alpha Stores", address: "1 Main Road", phone: "9000000001", dispatchId: id(80), dispatchInvoiceId: id(81), dispatchNumber: "DSP-20261201-001",
  dispatchDate: "2026-12-01", registrationNumber: "TN01AB1234", salesmanId: id(2), salesmanName: "Ravi", totalPieces: 24, deliveredPieces: 0, returnedPieces: 0, outstandingPieces: 24, ...over });
const det = (over: Record<string, unknown> = {}) => ({ ...row(), items: [{ id: id(90), productId: id(91), name: "Biscuit", code: "B1", quantityPieces: 24, deliveredQuantityPieces: 0, returnedQuantityPieces: 0, outstandingPieces: 24 }],
  attempts: [], events: [{ event: "CREATED", createdAt: "2026-12-01T09:00:00Z", byName: "Office" }], reminders: [], ...over });
const serve = (extra?: (url: string, method: string) => unknown) => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
  const url = String(u), method = init?.method ?? "GET";
  calls.push({ url, method, body: typeof init?.body === "string" ? init.body : undefined, headers: new Headers(init?.headers) });
  const e = extra?.(url, method); if (e !== undefined) return e instanceof Response ? e : json(e);
  if (/\/deliveries\/counts/.test(url)) return json({ active: 3, review: 1, delivered: 2, total: 6, remindersOpen: 1 });
  if (/\/deliveries\/[0-9a-f-]{36}$/.test(url)) return json(detail);
  if (/\/deliveries\?/.test(url)) return json({ items: [row(), row({ id: id(51), deliveryNumber: "DLV-000002", shopName: "Beta Stores", reviewRequired: true, status: "FAILED", attemptsUsed: 3 })], total: 2 });
  return json({ code: "NOT_FOUND", message: "no" }, 404);
});
const posts = () => calls.filter(c => c.method === "POST");
beforeEach(() => { cleanup(); localStorage.clear(); calls = []; detail = det(); vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined })); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe("Deliveries list", () => {
  it("staff see the review tab with its count, the review banner and the reminder check", async () => {
    as(OFFICE); serve(); mount(<DeliveriesPage />);
    expect(await screen.findByText("DLV-000001")).toBeTruthy();
    expect(screen.getByRole("tab", { name: "Needs review (1)" })).toBeTruthy();
    expect(screen.getByText(/used every attempt/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Run reminder check" })).toBeTruthy();
    expect(screen.getAllByText("Needs review").length).toBeGreaterThan(0);
    fireEvent.click(screen.getByRole("tab", { name: "Needs review (1)" }));
    await waitFor(() => expect(calls.some(c => /stage=review/.test(c.url))).toBe(true));
  });
  it("a salesman sees only 'My deliveries' with no review tab, no salesman column and no reminder button", async () => {
    as(SALES); serve(); mount(<DeliveriesPage />);
    expect(await screen.findByText("DLV-000001")).toBeTruthy();
    expect(screen.getByRole("heading", { name: "My deliveries" })).toBeTruthy();
    expect(screen.queryByRole("tab", { name: /Needs review/ })).toBeNull();
    expect(screen.queryByRole("button", { name: "Run reminder check" })).toBeNull();
    expect(screen.queryByRole("columnheader", { name: "Salesman" })).toBeNull();
  });
  it("an empty list explains itself", async () => {
    as(OFFICE); serve(u => (/\/deliveries\/counts/.test(u) ? { active: 0, review: 0, delivered: 0, total: 0, remindersOpen: 0 } : /\/deliveries\?/.test(u) ? { items: [], total: 0 } : undefined)); mount(<DeliveriesPage />);
    expect(await screen.findByText("No deliveries yet.")).toBeTruthy();
  });
  // Context-aware empty states: an empty module, a search with no result and a tab with no result each say what is true.
  const SOME = { active: 0, review: 0, delivered: 5, total: 5, remindersOpen: 0 };
  it("a search with no results says no deliveries match the search, not that the module is empty", async () => {
    as(OFFICE); serve(u => (/\/deliveries\/counts/.test(u) ? SOME : /\/deliveries\?/.test(u) ? { items: [], total: 0 } : undefined)); mount(<DeliveriesPage />);
    expect(await screen.findByText("No deliveries match the selected filters.")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Search"), { target: { value: "zzzz-nothing" } });
    expect(await screen.findByText("No deliveries match your search.")).toBeTruthy();
    expect(screen.queryByText("No deliveries yet.")).toBeNull(); expect(screen.queryByText(/Deliveries are created when/)).toBeNull();
  });
  it("a tab with no results (while other deliveries exist) says no deliveries match the selected filters", async () => {
    as(OFFICE); serve(u => (/\/deliveries\/counts/.test(u) ? SOME : /\/deliveries\?/.test(u) ? { items: [], total: 0 } : undefined)); mount(<DeliveriesPage />);
    fireEvent.click(screen.getByRole("tab", { name: /Needs review/ }));
    expect(await screen.findByText("No deliveries match the selected filters.")).toBeTruthy();
    expect(screen.queryByText("No deliveries yet.")).toBeNull();
  });

  // Production has no delivery records yet: that must read as an honest empty state, never as an error and never as made-up rows.
  const ZERO = { active: 0, review: 0, delivered: 0, total: 0, remindersOpen: 0 };
  it("zero deliveries and zero counts: a clear empty state, no rows, no NaN, and the review tab says nothing needs review", async () => {
    as(OFFICE); serve(u => (/\/deliveries\/counts/.test(u) ? ZERO : /\/deliveries\?/.test(u) ? { items: [], total: 0 } : undefined)); const { container } = mount(<DeliveriesPage />);
    expect(await screen.findByText("No deliveries yet.")).toBeTruthy();
    expect(screen.getByText(/Deliveries are created when invoices are put out for delivery/)).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull(); expect(container.textContent).not.toMatch(/NaN|undefined|DLV-/);
    fireEvent.click(screen.getByRole("tab", { name: /Needs review/ }));
    expect(await screen.findByText("No deliveries yet.")).toBeTruthy();                 // nothing exists at all, whichever tab is open
  });
  it("while the list is loading it shows neither the empty state nor an error", async () => {
    as(OFFICE); vi.spyOn(globalThis, "fetch").mockImplementation(() => new Promise<Response>(() => undefined)); mount(<DeliveriesPage />);
    await new Promise(r => setTimeout(r, 50));
    expect(screen.queryByText(/^No deliveries/)).toBeNull(); expect(screen.queryByRole("alert")).toBeNull();
  });
  const failing = (res: () => Response | Promise<Response>) => serve(u => (/\/deliveries\?/.test(u) ? res() : undefined));
  it("no access to Deliveries (403) is its own message, not the empty state", async () => {
    as(OFFICE); failing(() => json({ code: "FORBIDDEN", message: "Forbidden" }, 403)); mount(<DeliveriesPage />);
    expect(await screen.findByText(/You do not have access to Deliveries/)).toBeTruthy(); expect(screen.queryByText(/^No deliveries/)).toBeNull();
  });
  it("an old API without the Deliveries routes (404) says the service is missing", async () => {
    as(OFFICE); failing(() => json({ detail: "Not Found" }, 404)); mount(<DeliveriesPage />);
    expect(await screen.findByText(/Deliveries service was not found on this server/)).toBeTruthy(); expect(screen.queryByText(/^No deliveries/)).toBeNull();
  });
  it("a server error (500) keeps the server's own message and is not mistaken for a missing service", async () => {
    as(OFFICE); failing(() => json({ code: "INTERNAL_ERROR", message: "The server hit a problem. Try again." }, 500)); mount(<DeliveriesPage />);
    expect(await screen.findByText(/The server hit a problem/, undefined, { timeout: 4000 })).toBeTruthy(); expect(screen.queryByText(/service was not found/)).toBeNull();
  });
  it("no connection shows the connection message", async () => {
    as(OFFICE); failing(() => { throw new TypeError("Failed to fetch"); }); mount(<DeliveriesPage />);
    expect(await screen.findByText("Unable to connect", {}, { timeout: 4000 })).toBeTruthy(); expect(screen.queryByText(/service was not found/)).toBeNull();
  });
  it("a delivery that is not on the server or not visible says so, instead of the missing-service message", async () => {
    as(OFFICE); serve(u => (/\/deliveries\/[0-9a-f-]{36}$/.test(u) ? json({ code: "NOT_FOUND", message: "Not found" }, 404) : undefined)); mount(<DeliveryDetailPage />, `/deliveries/${id(50)}`);
    expect(await screen.findByText(/This delivery was not found, or is not one you can see/)).toBeTruthy();
  });
});

describe("Recording an outcome", () => {
  const open = async () => { fireEvent.click(await screen.findByRole("button", { name: "Record outcome" })); return await screen.findByRole("dialog"); };
  it("delivered in full posts one attempt with an idempotency key and no lines", async () => {
    as(SALES); serve(r => (r.endsWith("/attempts") ? det({ status: "DELIVERED" }) : undefined)); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    const dlg = await open();
    fireEvent.click(within(dlg).getByRole("button", { name: "Record outcome" }));
    await waitFor(() => expect(posts()).toHaveLength(1));
    const p = posts()[0]!;
    expect(p.url).toMatch(/\/deliveries\/.*\/attempts$/); expect(p.headers.get("idempotency-key")).toMatch(/^dlv-/);
    expect(JSON.parse(p.body!)).toEqual({ outcome: "DELIVERED", lines: [] });
  });
  it("not delivered needs a reason before it can be recorded", async () => {
    as(SALES); serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    const dlg = await open();
    fireEvent.change(within(dlg).getByLabelText("What happened?"), { target: { value: "FAILED" } });
    const btn = within(dlg).getByRole("button", { name: "Record outcome" }) as HTMLButtonElement;
    expect(btn.disabled).toBe(true);
    fireEvent.change(within(dlg).getByLabelText("Reason"), { target: { value: "shop closed" } });
    expect(btn.disabled).toBe(false);
    fireEvent.click(btn);
    await waitFor(() => expect(posts()).toHaveLength(1));
    expect(JSON.parse(posts()[0]!.body!)).toMatchObject({ outcome: "FAILED", reason: "shop closed" });
  });
  it("partly delivered sends per-line quantities and refuses more than is outstanding", async () => {
    as(SALES); serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    const dlg = await open();
    fireEvent.change(within(dlg).getByLabelText("What happened?"), { target: { value: "PARTIAL" } });
    fireEvent.change(within(dlg).getByLabelText("Reason"), { target: { value: "took less" } });
    const btn = within(dlg).getByRole("button", { name: "Record outcome" }) as HTMLButtonElement;
    expect(btn.disabled).toBe(true);
    fireEvent.change(within(dlg).getByLabelText("Delivered"), { target: { value: "30" } });
    expect(within(dlg).getByText(/more than the quantity still to deliver/)).toBeTruthy(); expect(btn.disabled).toBe(true);
    fireEvent.change(within(dlg).getByLabelText("Delivered"), { target: { value: "20" } });
    fireEvent.change(within(dlg).getByLabelText("Returned"), { target: { value: "4" } });
    expect(btn.disabled).toBe(false);
    fireEvent.click(btn);
    await waitFor(() => expect(posts()).toHaveLength(1));
    expect(JSON.parse(posts()[0]!.body!)).toEqual({ outcome: "PARTIAL", reason: "took less", lines: [{ itemId: id(90), delivered: 20, returned: 4 }] });
  });
  it("shows earlier attempts and progress for a partly delivered stop", async () => {
    detail = det({ status: "PARTIALLY_DELIVERED", attemptsUsed: 1, deliveredPieces: 9, outstandingPieces: 15,
      attempts: [{ id: id(95), attemptNo: 1, outcome: "PARTIAL", reason: "took less", recordedAt: "2026-12-01T10:00:00Z", dispatchNumber: "DSP-20261201-001", recordedByName: "Ravi", lines: [{ itemId: id(90), deliveredPieces: 9, returnedPieces: 0, stockPosted: false }] }] });
    as(SALES); serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    const a = await screen.findByTestId("attempt");
    expect(a.textContent).toContain("Attempt 1"); expect(a.textContent).toContain("Partly delivered"); expect(a.textContent).toContain("Biscuit: 9 delivered");
    expect(screen.getByText("Still to deliver").nextSibling?.textContent).toBe("15 pcs");
  });
});

describe("Attempt limit and office review", () => {
  beforeEach(() => { detail = det({ status: "FAILED", attemptsUsed: 3, reviewRequired: true }); });
  it("a salesman cannot record again and sees why", async () => {
    as(SALES); serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    expect(await screen.findByText(/All 3 attempts were used/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Record outcome" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Allow another attempt" })).toBeNull(); expect(screen.queryByRole("button", { name: "Close delivery" })).toBeNull();
  });
  it("the office needs a note to allow another attempt or to close", async () => {
    as(OFFICE); serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    fireEvent.click(await screen.findByRole("button", { name: "Allow another attempt" }));
    let dlg = await screen.findByRole("dialog");
    const go = within(dlg).getByRole("button", { name: "Allow another attempt" }) as HTMLButtonElement;
    expect(go.disabled).toBe(true);
    fireEvent.change(within(dlg).getByRole("textbox"), { target: { value: "customer called" } });
    fireEvent.click(go);
    await waitFor(() => expect(posts()).toHaveLength(1));
    expect(posts()[0]!.url).toMatch(/\/review$/); expect(JSON.parse(posts()[0]!.body!)).toEqual({ decision: "RETRY", note: "customer called" });
    cleanup(); calls = []; serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    fireEvent.click(await screen.findByRole("button", { name: "Close delivery" }));
    dlg = await screen.findByRole("dialog");
    fireEvent.change(within(dlg).getByRole("textbox"), { target: { value: "customer refused" } });
    fireEvent.click(within(dlg).getByRole("button", { name: "Close delivery" }));
    await waitFor(() => expect(posts()).toHaveLength(1));
    expect(JSON.parse(posts()[0]!.body!)).toEqual({ decision: "CLOSE", note: "customer refused" });
  });
});

describe("Reminders", () => {
  it("staff can acknowledge an open reminder; the salesman sees no reminder controls", async () => {
    detail = det({ reminders: [{ sequence: 1, reminderType: "FIRST_DAY", status: "SENT", sentAt: "2026-12-02T04:30:00Z" }] });
    as(OFFICE); serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    fireEvent.click(await screen.findByRole("button", { name: "Acknowledge reminder" }));
    await waitFor(() => expect(posts()).toHaveLength(1)); expect(posts()[0]!.url).toMatch(/\/reminders\/acknowledge$/);
    cleanup(); as(SALES); serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    await screen.findByText("Progress");
    expect(screen.queryByRole("button", { name: "Acknowledge reminder" })).toBeNull(); expect(screen.queryByText("Reminders")).toBeNull();
  });
});

describe("Navigation", () => {
  it("Deliveries is a real link for anyone with delivery:read and is not marked Soon", async () => {
    as(SALES); serve();
    render(<QueryClientProvider client={new QueryClient()}><ToastProvider><MemoryRouter initialEntries={["/"]}><Routes><Route element={<Layout />}><Route index element={<div />} /></Route></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
    const link = await waitFor(() => { const a = document.querySelector('aside a[href="/deliveries"]'); if (!a) throw new Error("no link"); return a; });
    expect(link.textContent).toContain("Deliveries"); expect(link.textContent).not.toContain("Soon");
  });
});

describe("Audit rules", () => {
  it("an order the office has not fulfilled blocks 'delivered' and 'partly delivered' but not a failed attempt", async () => {
    as(SALES); detail = det({ fulfilmentBlocked: true, orderId: id(99), items: [{ ...det().items[0], deliverablePieces: 0 }] }); serve();
    mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    expect(await screen.findByText(/has not released this order's stock yet/)).toBeTruthy();
    fireEvent.click(await screen.findByRole("button", { name: "Record outcome" }));
    const dlg = await screen.findByRole("dialog");
    expect(within(dlg).getByText(/nothing can be recorded as delivered/)).toBeTruthy();
    expect((within(dlg).getByRole("button", { name: "Record outcome" }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(within(dlg).getByRole("combobox"), { target: { value: "FAILED" } });
    fireEvent.change(within(dlg).getByRole("textbox"), { target: { value: "shop closed" } });
    expect((within(dlg).getByRole("button", { name: "Record outcome" }) as HTMLButtonElement).disabled).toBe(false);
  });
  it("a partly released order caps the delivered quantity at what the office released", async () => {
    as(SALES); detail = det({ items: [{ ...det().items[0], deliverablePieces: 10 }] }); serve();
    mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    fireEvent.click(await screen.findByRole("button", { name: "Record outcome" }));
    const dlg = await screen.findByRole("dialog");
    expect(within(dlg).getByText(/released only 10 of 24/)).toBeTruthy();
    fireEvent.change(within(dlg).getByRole("combobox"), { target: { value: "PARTIAL" } });
    expect(within(dlg).getByText(/10 released by the office/)).toBeTruthy();
    const boxes = within(dlg).getAllByRole("textbox");
    fireEvent.change(boxes[0]!, { target: { value: "11" } });
    fireEvent.change(boxes[boxes.length - 1]!, { target: { value: "short" } });
    expect((within(dlg).getByRole("button", { name: "Record outcome" }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(boxes[0]!, { target: { value: "10" } });
    expect((within(dlg).getByRole("button", { name: "Record outcome" }) as HTMLButtonElement).disabled).toBe(false);
  });
  it("a delivery closed by the office says it was not delivered, never that it was returned", async () => {
    as(OFFICE); detail = det({ status: "FAILED", closedAt: "2026-12-02T05:00:00Z", closureKind: "CLOSED_UNDELIVERED", closedUndeliveredPieces: 24, outstandingPieces: 0, returnedPieces: 0, reviewNote: "customer refused" }); serve();
    mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    expect(await screen.findByText(/Closed by the office as not delivered/)).toBeTruthy();
    expect(screen.getAllByText("Closed - not delivered").length).toBeGreaterThan(0);
    expect(screen.getByText("Closed, not delivered")).toBeTruthy();
    expect(screen.getByText("Returned at the door").nextSibling?.textContent).toBe("0 pcs");
  });
});

describe("Order reminders and linked deliveries", () => {
  const orderRem = { items: [{ orderId: id(120), orderNumber: "ORD-000007", orderStatus: "CONFIRMED", orderDate: "2026-12-01T05:00:00Z", shopName: "Gamma Stores", sequence: 1, status: "SENT", sentAt: "2026-12-02T04:30:00Z" }], total: 1 };
  it("staff see confirmed orders still waiting for a dispatch and can acknowledge the reminder", async () => {
    as(OFFICE); serve((u, m) => /order-reminders\/.+\/acknowledge/.test(u) ? { items: [], total: 0 } : /order-reminders$/.test(u) ? orderRem : undefined); mount(<DeliveriesPage />);
    expect(await screen.findByText("ORD-000007")).toBeTruthy();
    expect(screen.getByText(/Confirmed orders waiting for a dispatch \(1\)/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Acknowledge" }));
    await waitFor(() => expect(posts().some(c => c.url.endsWith(`/deliveries/order-reminders/${id(120)}/acknowledge`))).toBe(true));
  });
  it("a salesman never asks for, or sees, the order reminders", async () => {
    as(SALES); serve(); mount(<DeliveriesPage />);
    expect(await screen.findByText("DLV-000001")).toBeTruthy();
    expect(calls.some(c => /order-reminders/.test(c.url))).toBe(false);
    expect(screen.queryByText(/waiting for a dispatch \(/)).toBeNull();
  });
  it("a new delivery after a closure links back to the closed one, and the closed one links forward", async () => {
    as(OFFICE); detail = det({ previousDeliveryId: id(55), previousDeliveryNumber: "DLV-000009" }); serve(); mount(<DeliveryDetailPage />, `/deliveries/${id(50)}`);
    const back = await screen.findByRole("link", { name: "DLV-000009" });
    expect(back.getAttribute("href")).toBe(`/deliveries/${id(55)}`);
    cleanup(); detail = det({ status: "FAILED", closedAt: "2026-12-02T05:00:00Z", closureKind: "CLOSED_UNDELIVERED", closedUndeliveredPieces: 24, outstandingPieces: 0, nextDeliveryId: id(56) }); serve(); mount(<DeliveryDetailPage />, `/deliveries/${id(50)}`);
    const fwd = await screen.findByRole("link", { name: "Open the new delivery" });
    expect(fwd.getAttribute("href")).toBe(`/deliveries/${id(56)}`);
    expect(screen.queryByRole("button", { name: "Record outcome" })).toBeNull();
  });
});

describe("Money on a delivery", () => {
  const coll = (over: Record<string, unknown> = {}) => ({ invoiceTotal: "10000.00", paidTotal: "0.00", pendingTotal: "7000.00", invoiceRemaining: "10000.00", paymentStatus: "UNPAID", customerOutstanding: "12000.00",
    payments: [{ id: id(95), amount: "7000.00", method: "UPI", status: "PENDING", reference: "UTR778899", collectedByName: "Ravi", recordedAt: "2026-12-09T05:00:00Z" }], ...over });
  it("shows a collection as awaiting verification and does not subtract it from what the customer owes", async () => {
    as(OFFICE); detail = det({ status: "DELIVERED", collection: coll() }); serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    expect(await screen.findByText("Collected, awaiting verification")).toBeTruthy();
    expect(screen.getByText("Unpaid")).toBeTruthy(); expect(screen.getByText("This customer owes now")).toBeTruthy();
    expect(screen.getByText(/UPI · Awaiting verification · ref UTR778899 · Ravi/)).toBeTruthy();
    expect(posts()).toHaveLength(0);
  });
  it("a delivery from an older API without money still opens", async () => {
    as(OFFICE); detail = det({ status: "DELIVERED" }); serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    expect(await screen.findByText("Progress")).toBeTruthy(); expect(screen.queryByText("This customer owes now")).toBeNull();
  });
});

describe("Invoice details on a delivery", () => {
  it("the list shows invoice amount and payment state, with an unverified collection called awaiting verification", async () => {
    as(OFFICE); serve(url => (/\/deliveries\?/.test(url) ? { items: [row({ invoiceTotal: "10000.00", paymentStatus: "UNPAID", collectedPending: "7000.00" })], total: 1 } : undefined)); mount(<DeliveriesPage />);
    expect(await screen.findByText(/Unpaid/)).toBeTruthy();
    expect(screen.getByText(/awaiting verification/)).toBeTruthy(); expect(screen.getAllByText(/10,000\.00/).length).toBeGreaterThan(0);
  });
  it("the detail shows the invoice date and each product with unit price and line total", async () => {
    as(OFFICE); detail = det({ invoiceDate: "2026-12-09", items: [{ id: id(90), productId: id(91), name: "Biscuit", code: "B1", quantityPieces: 24, deliveredQuantityPieces: 0, returnedQuantityPieces: 0, outstandingPieces: 24, unitPrice: "40.00", lineTotal: "960.00" }] });
    serve(); mount(<DeliveryDetailPage />, "/deliveries/" + id(50));
    expect(await screen.findByText("Invoice date")).toBeTruthy(); expect(screen.getByText("Unit price")).toBeTruthy(); expect(screen.getByText(/960\.00/)).toBeTruthy(); expect(screen.getByText(/40\.00/)).toBeTruthy();
  });
});
