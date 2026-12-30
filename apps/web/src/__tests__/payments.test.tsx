import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { PaymentsPage } from "../features/payments/PaymentsPage.tsx";
import { PaymentDetailPage } from "../features/payments/PaymentDetailPage.tsx";
import { CollectionDialog } from "../features/payments/shared.tsx";
import { validUpiRef } from "../features/payments/types.ts";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const U = "00000000-0000-4000-8000-0000000000";
const id = (n: number) => `${U}${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const STAFF = ["payment:read", "payment:verify", "payment:reversal:request", "invoice:read"];
const OFFICE = { role: "OFFICE_STAFF", permissions: STAFF };
const ADMIN = { role: "ADMIN", permissions: [...STAFF, "payment:reverse"] };
const SALES = { role: "SALESMAN", permissions: ["payment:read", "payment:collect", "invoice:read"] };
const CUST = { role: "CUSTOMER", permissions: ["payment:read", "invoice:read"] };
const as = (u: { role: string; permissions: string[] }, uid = id(1)) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, id: uid, ...u } as never });
const mount = (ui: React.ReactNode, at = "/") => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider>
  <MemoryRouter initialEntries={[at]}><Routes><Route path="/" element={ui} /><Route path="/payments/:id" element={ui} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);

let calls: { url: string; method: string; body?: string; headers?: Record<string, string> }[] = [];
let detail: Record<string, unknown>;
const pay = (over: Record<string, unknown> = {}) => ({ id: id(50), paymentReference: "PAY-0001", status: "PENDING", stage: "AWAITING_VERIFICATION", method: "UPI", amount: "400.00", reference: "UPI4821907365", receivedAt: "2026-12-01T09:00:00Z",
  submittedAt: "2026-12-01T09:05:00Z", customerId: id(70), shopName: "Alpha Stores", invoiceId: id(60), invoiceNumber: "SRS-01", collectorId: id(2), collectorName: "Ravi", allocations: [], events: [{ event: "RECORDED", createdAt: "2026-12-01T09:00:00Z", actorName: "Ravi" }], ...over });
const serve = (extra?: (url: string, method: string) => unknown) => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
  const url = String(u), method = init?.method ?? "GET";
  calls.push({ url, method, body: typeof init?.body === "string" ? init.body : undefined, headers: init?.headers as Record<string, string> });
  const e = extra?.(url, method); if (e !== undefined) return e instanceof Response ? e : json(e);
  if (/\/payments\/counts/.test(url)) return json({ awaitingVerification: 2, notSubmitted: 1, flagged: 1, openReversalRequests: 1 });
  if (/\/payments\/reversals/.test(url)) return json({ items: [{ id: id(80), paymentId: id(50), status: "REQUESTED", reason: "Wrong customer", requestedAt: "2026-12-01T10:00:00Z", paymentReference: "PAY-0001", amount: "400.00", method: "CASH", paymentStatus: "CONFIRMED", shopName: "Alpha Stores", invoiceNumber: "SRS-01", requestedByName: "Office User" }], total: 1 });
  if (/\/payments\/[0-9a-f-]{36}/.test(url)) return json(detail);
  if (/\/payments\?/.test(url)) return json({ items: [pay()], total: 1 });
  return json({ code: "NOT_FOUND", message: "no" }, 404);
});
beforeEach(() => {
  cleanup(); localStorage.clear(); calls = []; detail = pay();
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
});
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe("UPI reference rule (same as the database)", () => {
  it.each([["UPI4821907365", true], ["abc", false], ["bad ref!!", false], ["a.b_c@d-12", true], ["x".repeat(41), false]])("%s", (v, ok) => expect(validUpiRef(v)).toBe(ok));
});

describe("Payments list", () => {
  it("staff see the verification queue first, with counts and the collector", async () => {
    as(OFFICE); serve(); mount(<PaymentsPage />);
    expect(await screen.findByText("PAY-0001")).toBeTruthy();
    expect(screen.getByRole("tab", { name: /Awaiting verification \(2\)/ })).toBeTruthy(); expect(screen.getByRole("tab", { name: /Reversals \(1\)/ })).toBeTruthy();
    expect(screen.getByText("Pending verification")).toBeTruthy(); expect(screen.getByText("Ravi")).toBeTruthy();
    expect(calls.some(c => /stage=awaiting/.test(c.url))).toBe(true);
  });
  it("a salesman sees only his own collections and is told to fix flagged ones", async () => {
    as(SALES, id(2)); serve(); mount(<PaymentsPage />);
    expect(await screen.findByText("My collections")).toBeTruthy(); expect(await screen.findByText(/sent back by the office/)).toBeTruthy();
    expect(screen.queryByRole("tab", { name: /Reversals/ })).toBeNull(); expect(screen.queryByText("Collected by")).toBeNull();
  });
  it("a customer sees a plain payment list with no review or collector information", async () => {
    as(CUST); serve(u => (/\/payments\?/.test(u) ? { items: [pay({ status: "CONFIRMED", stage: undefined, collectorName: undefined })], total: 1 } : undefined)); mount(<PaymentsPage />);
    expect(await screen.findByText("My payments")).toBeTruthy(); expect(await screen.findByText("Confirmed")).toBeTruthy();
    expect(screen.queryByText("Collected by")).toBeNull(); expect(screen.queryByRole("tab")).toBeNull();
    expect(calls.some(c => /payments\/counts/.test(c.url))).toBe(false);
  });
  it("the reversal tab lists requests for review", async () => {
    as(ADMIN); serve(); mount(<PaymentsPage />);
    fireEvent.click(await screen.findByRole("tab", { name: /Reversals/ }));
    expect(await screen.findByText("Wrong customer")).toBeTruthy(); expect(screen.getAllByText("Requested").length).toBeGreaterThan(1);
  });
});

describe("Payment detail by role", () => {
  it("office can verify, send back or reject a submitted collection but cannot reverse", async () => {
    as(OFFICE); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect(await screen.findByRole("button", { name: "Verify" })).toBeTruthy(); expect(screen.getByRole("button", { name: "Send back" })).toBeTruthy(); expect(screen.getByRole("button", { name: "Reject" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Reverse payment/ })).toBeNull(); expect(screen.queryByRole("button", { name: /Submit for verification/ })).toBeNull();
  });
  it("verification asks for confirmation, then posts and reports success", async () => {
    as(OFFICE); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    fireEvent.click(await screen.findByRole("button", { name: "Verify" }));
    expect(await screen.findByText("Verify this collection?")).toBeTruthy(); expect(calls.some(c => /verify$/.test(c.url))).toBe(false);
    fireEvent.click(screen.getByRole("button", { name: "Verify and apply" }));
    await waitFor(() => expect(calls.some(c => /\/verify$/.test(c.url) && c.method === "POST")).toBe(true));
    expect(await screen.findByText(/Verified\. The balance has been updated/)).toBeTruthy();
  });
  it("rejecting needs a reason before it can be sent", async () => {
    as(OFFICE); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    fireEvent.click(await screen.findByRole("button", { name: "Reject" }));
    const go = screen.getAllByRole("button", { name: "Reject" }).at(-1)!;
    expect((go as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("Reason for rejecting"), { target: { value: "Cash not received" } });
    expect((go as HTMLButtonElement).disabled).toBe(false); fireEvent.click(go);
    await waitFor(() => expect(calls.find(c => /\/reject$/.test(c.url))?.body).toContain("Cash not received"));
  });
  it("staff who collected the payment themselves cannot verify it", async () => {
    as(OFFICE, id(2)); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect(await screen.findByText("PAY-0001")).toBeTruthy(); expect(screen.queryByRole("button", { name: "Verify" })).toBeNull(); expect(screen.queryByRole("button", { name: "Reject" })).toBeNull();
  });
  it("office requests a reversal; only the administrator can execute it", async () => {
    detail = pay({ status: "CONFIRMED", stage: "CONFIRMED", verifierName: "Office User", verifiedAt: "2026-12-01T10:00:00Z", allocations: [{ invoiceId: id(60), invoiceNumber: "SRS-01", amount: "400.00" }] });
    as(OFFICE); serve(); const o = mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect(await screen.findByRole("button", { name: /Request reversal/ })).toBeTruthy(); expect(screen.queryByRole("button", { name: /Reverse payment/ })).toBeNull();
    o.unmount(); as(ADMIN); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect(await screen.findByRole("button", { name: /Reverse payment/ })).toBeTruthy(); expect(screen.queryByRole("button", { name: /Request reversal/ })).toBeNull();
  });
  it("a reversed payment is shown as reversed and offers no further action", async () => {
    detail = pay({ status: "REVERSED", stage: "REVERSED", reversedAt: "2026-12-01T11:00:00Z", reversedByName: "Admin", allocations: [{ invoiceId: id(60), invoiceNumber: "SRS-01", amount: "400.00" }] });
    as(ADMIN); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect((await screen.findAllByText("Reversed")).length).toBeGreaterThan(0); expect(screen.getByText(/no longer counts toward any balance/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Reverse payment|Request reversal|Verify/ })).toBeNull();
  });
  it("the collector can submit his own unsubmitted collection and cannot verify it; a customer gets no actions", async () => {
    detail = pay({ stage: "NOT_SUBMITTED", submittedAt: null });
    as(SALES, id(2)); serve(); const o = mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect(await screen.findByRole("button", { name: /Submit for verification/ })).toBeTruthy(); expect(screen.queryByRole("button", { name: "Verify" })).toBeNull();
    o.unmount(); detail = pay({ status: "CONFIRMED", stage: undefined, events: undefined, collectorName: undefined }); as(CUST); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect(await screen.findByText("PAY-0001")).toBeTruthy(); expect(screen.queryByRole("button")).toBeNull(); expect(screen.queryByText("History")).toBeNull();
  });
});

describe("Withdrawing an unsubmitted collection", () => {
  it("the collector confirms, then the cancel is posted; the record stays and is shown as cancelled", async () => {
    detail = pay({ stage: "NOT_SUBMITTED", submittedAt: null });
    as(SALES, id(2)); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    fireEvent.click(await screen.findByRole("button", { name: "Withdraw collection" }));
    expect(await screen.findByText("Withdraw this collection?")).toBeTruthy();
    expect(calls.some(c => /\/cancel$/.test(c.url))).toBe(false);                      // nothing is sent until it is confirmed
    fireEvent.click(screen.getAllByRole("button", { name: "Withdraw collection" }).at(-1)!);
    await waitFor(() => expect(calls.some(c => c.method === "POST" && /\/payments\/[0-9a-f-]{36}\/cancel$/.test(c.url))).toBe(true));
    expect(await screen.findByText("Collection cancelled.")).toBeTruthy();
  });
  it("is not offered once submitted, to staff, to a customer, or on a settled collection", async () => {
    as(SALES, id(2)); serve(); const a = mount(<PaymentDetailPage />, "/payments/" + id(50));       // submitted
    expect(await screen.findByText("PAY-0001")).toBeTruthy(); expect(screen.queryByRole("button", { name: "Withdraw collection" })).toBeNull();
    a.unmount(); detail = pay({ stage: "NOT_SUBMITTED", submittedAt: null }); as(OFFICE); serve(); const b = mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect(await screen.findByText("PAY-0001")).toBeTruthy(); expect(screen.queryByRole("button", { name: "Withdraw collection" })).toBeNull();
    b.unmount(); detail = pay({ status: "CONFIRMED", stage: "CONFIRMED", submittedAt: null }); as(SALES, id(2)); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect(await screen.findByText("PAY-0001")).toBeTruthy(); expect(screen.queryByRole("button", { name: "Withdraw collection" })).toBeNull();
  });
  it("a cancelled collection is labelled Cancelled and offers no action", async () => {
    detail = pay({ status: "CANCELLED", stage: "CANCELLED", submittedAt: null });
    as(SALES, id(2)); serve(); mount(<PaymentDetailPage />, "/payments/" + id(50));
    expect(await screen.findByText(/Cancelled before it was submitted/)).toBeTruthy(); expect(screen.queryByRole("button", { name: /Withdraw|Submit|Verify/ })).toBeNull();
  });
});

describe("Collection dialog", () => {
  it("asks for a UPI id when the administrator requires it, sends an idempotency key and submits in the same step", async () => {
    as(SALES, id(2)); serve(u => (/collections|\/submit/.test(u) ? pay() : /payments\/rules/.test(u) ? { upiReferenceRequired: true, officeVerificationRequired: true } : undefined)); const done = vi.fn();
    mount(<CollectionDialog invoiceId={id(60)} onClose={() => undefined} onDone={done} />);
    expect(screen.getByText(/until the office verifies it/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/Amount collected/), { target: { value: "400" } });
    fireEvent.change(screen.getByLabelText("Method"), { target: { value: "UPI" } });
    fireEvent.change(await screen.findByLabelText(/UPI transaction ID/), { target: { value: "bad!" } });
    const go = screen.getByRole("button", { name: "Record collection" }) as HTMLButtonElement; expect(go.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/UPI transaction ID/), { target: { value: "UPI4821907365" } }); expect(go.disabled).toBe(false); fireEvent.click(go);
    expect(done).not.toHaveBeenCalled(); fireEvent.click(screen.getByRole("button", { name: "Yes, save" }));
    await waitFor(() => expect(done).toHaveBeenCalled());
    const c = calls.find(x => /collections$/.test(x.url))!; expect(c.method).toBe("POST"); expect(new Headers(c.headers).get("Idempotency-Key")).toBeTruthy(); expect(c.body).toContain("UPI4821907365");
    expect(calls.some(x => x.method === "POST" && /\/submit$/.test(x.url))).toBe(true);
  });
});
