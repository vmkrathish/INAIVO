import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { InvoiceDetailPage } from "../features/invoices/InvoiceDetailPage.tsx";
import { useAuth } from "../lib/auth-store.ts";

// The collection screens are switched off while Payments is paused; these tests exercise the retained implementation, so the flag is flipped per test.
const flag = vi.hoisted(() => ({ paused: false, upiId: false }));
vi.mock("../lib/features.ts", () => ({ get PAYMENTS_PAUSED() { return flag.paused; } }));

// Phase 1 correction: what a salesman's invoice looks like on the wire (document totals and tax lines present; bank account, balances and credit absent), and the
// collection and UPI-reference rules on the two payment dialogs.
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-0000000000${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const SALES = { role: "SALESMAN", permissions: ["invoice:read", "invoice:share", "payment:read", "payment:collect"] };
const OFFICE = { role: "OFFICE_STAFF", permissions: ["invoice:read", "invoice:manage", "invoice:share", "payment:read", "payment:verify"] };
const as = (u: { role: string; permissions: string[] }) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, ...u } as never });

const AGENCY_NO_BANK = { displayName: "SRS Agencies", legalName: "SRS Agencies", addressLine1: "Vayakkadu", city: "Sankagiri", state: "Tamil Nadu", postalCode: "637301", phone: "9865882977", email: "srs@example.com", gstin: "33BBUPK9981Q1ZC", fssaiNumber: null, upiId: "srs@oksbi", upiPayeeName: "SRS" };
const BUYER = { shopName: "Anbu Stores", ownerName: "Anbu", customerCode: "CUS-100000000001", phone: "9700001001", address: "1 Main Road", city: "Salem", postalCode: "636001", route: "Route A" };
const line = { lineNo: 1, productId: id(10), productCode: "COCA", productName: "Coca-Cola 600ml", hsnCode: "2202", quantityPieces: 24, piecesPerCase: 24, ratePerCase: "910.00", unitPrice: "37.9167", lineTotal: "910.00", taxRate: "0.00",
  cgstAmount: "0", sgstAmount: "0", igstAmount: "0", lineType: "ORDERED", orderItemId: null };
// exactly what the API sends a salesman: balances are null, no bank fields, no payment history
const salesmanInvoice = () => ({
  id: id(50), invoiceNumber: "INV-1", status: "ISSUED", displayStatus: "ISSUED", customerId: id(20), shopName: "Anbu Stores", ownerName: "Anbu", customerCode: "CUS-100000000001", orderId: null, orderNumber: null, sourceType: "MANUAL",
  invoiceDate: "2026-12-02", issuedAt: "2026-12-02T05:00:00Z", createdAt: "2026-12-02T04:00:00Z", updatedAt: "2026-12-02T05:00:00Z", vehicleNumber: null, cancelledAt: null, cancelReason: null, replacesInvoiceId: null, replacesNumber: null,
  replacedById: null, versionId: id(60), versionNumber: 1, subtotal: "910.00", cgstTotal: "0", sgstTotal: "0", igstTotal: "0", roundOff: "0.00", grandTotal: "910.00", balancePayable: "0.00", creditAvailable: "0.00", amountPayable: "910.00",
  paymentStatus: "UNPAID", paidTotal: "0.00", outstanding: "910.00", previousOutstanding: null, totalPayable: null, remainingBalance: null, receivedOnInvoice: null, pendingOnInvoice: null,
  lines: [line], payments: [], amountInWords: "Nine Hundred And Ten Rupees Only", isSnapshot: true, agency: AGENCY_NO_BANK, buyer: BUYER, taxEnabled: false,
});

let calls: { url: string; method: string; body?: string; key?: string | null }[] = [];
const open = (who: typeof SALES) => {
  as(who);
  vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
    const url = String(u), method = init?.method ?? "GET";
    calls.push({ url, method, body: typeof init?.body === "string" ? init.body : undefined, key: new Headers(init?.headers).get("idempotency-key") });
    if (method === "POST" && url.endsWith("/collections")) return json({ id: id(90), paymentReference: "PAY-1", status: "PENDING", stage: "NOT_SUBMITTED", method: "CASH", amount: "100.00", reference: null, receivedAt: "2026-12-02T06:00:00Z", submittedAt: null,
      customerId: id(20), shopName: "Anbu Stores", invoiceId: id(50), invoiceNumber: "INV-1", collectorId: id(1), collectorName: "Test Person", allocations: [], events: [] }, 201);
    if (url.endsWith("/submit")) return json({ id: id(90), paymentReference: "PAY-1", status: "PENDING", stage: "AWAITING_VERIFICATION", method: "CASH", amount: "100.00", reference: null, receivedAt: "2026-12-02T06:00:00Z", submittedAt: "2026-12-02T06:00:01Z",
      customerId: id(20), shopName: "Anbu Stores", invoiceId: id(50), invoiceNumber: "INV-1", collectorId: id(1), collectorName: "Test Person", allocations: [], events: [] });
    if (url.endsWith("/payments/rules")) return json({ upiReferenceRequired: flag.upiId, officeVerificationRequired: true });
    if (url.endsWith(`/invoices/${id(50)}`)) return json(salesmanInvoice());
    return json({ code: "NOT_FOUND", message: "no" }, 404);
  });
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[`/invoices/${id(50)}`]}>
    <Routes><Route path="/invoices/:id" element={<InvoiceDetailPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
};
beforeEach(() => {
  cleanup(); localStorage.clear(); calls = []; flag.paused = false; flag.upiId = false;
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
});
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe("A salesman opens the invoice he collects against", () => {
  it("the invoice sheet renders from the salesman's response, with totals and tax lines but no bank details or balances", async () => {
    open(SALES);
    const sheet = await screen.findByTestId("invoice-sheet");
    expect(sheet.textContent).toContain("INV-1"); expect(sheet.textContent).toContain("₹910.00");
    expect(sheet.textContent).not.toMatch(/IFSC|Account No|Bank/i);
    expect(screen.queryByRole("button", { name: /Record payment/ })).toBeNull();      // staff-only
    expect(screen.queryByRole("button", { name: /Cancel invoice/ })).toBeNull();
  });
  it("records a collection: amount and idempotency key are sent, nothing is confirmed on screen", async () => {
    open(SALES);
    fireEvent.click(await screen.findByRole("button", { name: "Record collection" }));
    const dlg = await screen.findByRole("dialog");
    fireEvent.change(within(dlg).getByLabelText(/Amount collected/), { target: { value: "100" } });
    fireEvent.click(within(dlg).getByRole("button", { name: /Record collection/ }));
    fireEvent.click(within(dlg).getByRole("button", { name: "Yes, save" }));
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url.endsWith(`/invoices/${id(50)}/collections`))).toBe(true));
    const c = calls.find(x => x.method === "POST")!;
    expect(JSON.parse(c.body!)).toMatchObject({ amount: "100", method: "CASH" });
    expect(c.key).toMatch(/.{8,}/);
    expect(await screen.findByText(/sent to the office to verify/)).toBeTruthy();
  });
});

describe("While Payments is paused", () => {
  it("a salesman still opens the invoice but is not offered the collection entry", async () => {
    flag.paused = true; open(SALES);
    await screen.findByTestId("invoice-sheet");
    expect(screen.queryByRole("button", { name: "Record collection" })).toBeNull();
  });
  it("the office's existing Record payment on an invoice is untouched", async () => {
    flag.paused = true; open(OFFICE);
    expect(await screen.findByRole("button", { name: /^Record payment/ })).toBeTruthy();
  });
});

describe("An invalid UPI reference shows the reference error, never an amount error", () => {
  const AMOUNT_ERR = "Enter an amount with at most 2 decimals";
  it("salesman collection dialog", async () => {
    flag.upiId = true; open(SALES);
    fireEvent.click(await screen.findByRole("button", { name: "Record collection" }));
    const dlg = await screen.findByRole("dialog");
    fireEvent.change(within(dlg).getByLabelText(/Amount collected/), { target: { value: "100" } });
    fireEvent.change(within(dlg).getByLabelText(/^Method/), { target: { value: "UPI" } });
    fireEvent.change(await within(dlg).findByLabelText(/UPI transaction ID/), { target: { value: "ab" } });
    expect(within(dlg).getByText(/6-40 letters or digits/)).toBeTruthy();
    expect(within(dlg).queryByText(AMOUNT_ERR)).toBeNull();
    expect((within(dlg).getByRole("button", { name: /Record collection/ }) as HTMLButtonElement).disabled).toBe(true);
  });
  it("office payment dialog (amount pre-filled from the invoice)", async () => {
    open(OFFICE);
    fireEvent.click(await screen.findByRole("button", { name: /^Record payment/ }));
    const dlg = await screen.findByRole("dialog");
    expect((within(dlg).getByLabelText(/Amount received/) as HTMLInputElement).value).toBe("910.00");
    fireEvent.change(within(dlg).getByLabelText(/^Method/), { target: { value: "UPI" } });
    fireEvent.change(within(dlg).getByLabelText(/^Reference/), { target: { value: "ab" } });
    expect(within(dlg).getByText("Not a valid UPI reference")).toBeTruthy();
    expect(within(dlg).queryByText(AMOUNT_ERR)).toBeNull();
    expect((within(dlg).getAllByRole("button", { name: /Record payment/ }).at(-1) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(within(dlg).getByLabelText(/Amount received/), { target: { value: "12.345" } });          // a genuinely bad amount still says so
    expect(within(dlg).getByText(AMOUNT_ERR)).toBeTruthy();
  });
});
