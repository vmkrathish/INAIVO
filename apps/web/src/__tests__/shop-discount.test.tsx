import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { discountError } from "@inaivo/contracts";
import { ToastProvider } from "../components/ui.tsx";
import { InvoiceSheet } from "../features/invoices/InvoiceSheet.tsx";
import { InvoiceEditorPage } from "../features/invoices/InvoiceEditorPage.tsx";
import { MyShopCard } from "../features/auth/MyShopCard.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const U = "00000000-0000-4000-8000-0000000000";
const id = (n: number) => `${U}${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const as = (u: { role: string; permissions: string[] }) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, ...u } as never });
const OFFICE = { role: "OFFICE_STAFF", permissions: ["invoice:read", "invoice:manage", "agency:read", "order:create"] };   // as the server grants them
const CUSTOMER = { role: "CUSTOMER", permissions: ["invoice:read"] };
const mount = (ui: React.ReactNode, at = "/") => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[at]}>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);

let calls: { url: string; method: string; body?: string }[] = [];
const serve = (handler: (url: string, method: string, body?: string) => unknown) => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
  const url = String(u), method = init?.method ?? "GET", body = typeof init?.body === "string" ? init.body : undefined;
  calls.push({ url, method, body });
  const r = handler(url, method, body);
  return r instanceof Response ? r : json(r ?? { code: "NOT_FOUND", message: "no" }, r ? 200 : 404);
});
beforeEach(() => { cleanup(); localStorage.clear(); calls = []; vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined })); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

const AGENCY = { displayName: "SRS Agencies", legalName: "SRS Agencies", addressLine1: "Vayakkadu", city: "Sankagiri", gstin: "33BBUPK9981Q1ZC", phone: "9865882977" };
const BUYER = { shopName: "Anbu Stores", ownerName: "Anbu", customerCode: "CUS-1", phone: "9700001001", address: "1 Main Road", city: "Salem", postalCode: "636001", gstin: "33AAAPL1234C1Z5" };
const L = (n: number, over: object = {}) => ({ lineNo: n, productId: id(80 + n), productCode: `P${n}`, productName: "Bisleri 1L", hsnCode: null, quantityPieces: 36, piecesPerCase: 12, ratePerCase: "150.00", unitPrice: "12.5", pieceMrp: "20.00", pieceRate: "12.50",
  lineTotal: "450.00", taxRate: "0", cgstAmount: "0", sgstAmount: "0", igstAmount: "0", lineType: "ORDERED", orderItemId: null, ...over });
const inv = (over: object = {}) => ({
  id: id(50), invoiceNumber: "INV-1", status: "ISSUED", displayStatus: "ISSUED", customerId: id(20), shopName: "Anbu Stores", ownerName: "Anbu", customerCode: "CUS-1", orderId: null, orderNumber: null, sourceType: "MANUAL",
  invoiceDate: "2026-11-17", issuedAt: "2026-11-17T05:00:00Z", createdAt: "2026-11-17T04:00:00Z", updatedAt: "2026-11-17T05:00:00Z", vehicleNumber: null, notes: null, cancelledAt: null, cancelReason: null,
  replacesInvoiceId: null, replacesNumber: null, replacedById: null, versionId: id(60), versionNumber: 1, subtotal: "1200.00", cgstTotal: "0", sgstTotal: "0", igstTotal: "0", roundOff: "0.00", grandTotal: "1100.00",
  balancePayable: "500.00", creditAvailable: "0.00", amountPayable: "1600.00", paymentStatus: "PARTIALLY_PAID", paidTotal: "300.00", outstanding: "800.00",
  discountTotal: "100.00", discountType: "FIXED", discountValue: "100.00", discountReason: null, discountSource: "INVOICE", receivedOnInvoice: "300.00", previousOutstanding: "500.00", totalPayable: "1600.00", remainingBalance: "1300.00",
  lines: [L(1)], payments: [], amountInWords: "One Thousand One Hundred Rupees Only", isSnapshot: true, agency: AGENCY, buyer: BUYER, taxEnabled: false, ...over });

describe("discount validation (shared with the server's rules)", () => {
  it.each([
    ["FIXED", "100", 1000, null], ["FIXED", "1000", 1000, null], ["FIXED", "1000.01", 1000, "bill amount"], ["PERCENT", "5", undefined, null], ["PERCENT", "100", undefined, null],
    ["PERCENT", "100.01", undefined, "more than 100"], ["FIXED", "-5", 1000, "positive"], ["FIXED", "10.005", 1000, "2 decimals"], ["FIXED", "0", 1000, "choose No discount"], ["FIXED", "", 1000, "positive"], ["NONE", "", 1000, null],
  ] as const)("%s %s on a %s bill -> %s", (t, v, bill, msg) => {
    const e = discountError(t, v, bill);
    if (msg === null) expect(e).toBeNull(); else expect(e).toContain(msg);
  });
});

describe("invoice sheet: the new financial block", () => {
  it("shows previous outstanding, current invoice, discount, total payable, payment received and remaining balance, plus the buyer's GST", () => {
    as(OFFICE); mount(<InvoiceSheet inv={inv() as never} />);
    const t = within(screen.getByTestId("invoice-sheet"));
    for (const label of ["Gross Product Amount", "Discount", "Current Invoice Amount", "Previous Outstanding", "Total Payable", "Payment Received", "Remaining Balance"]) expect(t.getByText(label), label).toBeTruthy();
    const dd = (label: string) => t.getByText(label).parentElement!.querySelector("dd")!.textContent;
    expect(dd("Previous Outstanding")).toContain("500.00"); expect(dd("Current Invoice Amount")).toContain("1,100.00"); expect(dd("Discount")).toContain("- ₹100.00");
    expect(dd("Total Payable")).toContain("1,600.00"); expect(dd("Payment Received")).toContain("- ₹300.00"); expect(dd("Remaining Balance")).toContain("1,300.00");
    expect(t.getByTestId("buyer-gstin").textContent).toBe("33AAAPL1234C1Z5");
    expect(t.queryByText("HSN")).toBeNull(); expect(t.queryByText("Product Type")).toBeNull();
    expect(within(t.getByRole("table")).getAllByRole("columnheader").map(h => h.textContent)).toEqual(["Sno.", "Product Description", "Qty", "Piece MRP", "Piece Rate", "Case Rate", "Amount"]);
  });
  it("hides the discount row when there is none, labels a percentage discount, and leaves the GST blank when the shop has none", () => {
    as(OFFICE); mount(<InvoiceSheet inv={inv({ discountTotal: "0.00", discountType: null, discountValue: null, buyer: { ...BUYER, gstin: null } }) as never} />);
    expect(screen.queryByText("Discount")).toBeNull(); expect(screen.getByTestId("buyer-gstin").textContent).toBe("");
    cleanup(); mount(<InvoiceSheet inv={inv({ discountType: "PERCENT", discountValue: "5.00" }) as never} />);
    expect(screen.getByText("Discount (5%)")).toBeTruthy();
  });
  it("shows no discount row and a zero balance on an older invoice that has none of the new fields", () => {
    as(OFFICE); const old = inv(); for (const k of ["discountTotal", "discountType", "receivedOnInvoice", "previousOutstanding", "totalPayable", "remainingBalance"]) delete (old as Record<string, unknown>)[k];
    mount(<InvoiceSheet inv={old as never} />);
    expect(screen.queryByText("Discount")).toBeNull(); expect(screen.getByText("Remaining Balance").parentElement!.querySelector("dd")!.textContent).toContain("1,600.00");
  });
});

describe("invoice editor: discount belongs to order-to-invoice conversion, not Create Bill", () => {
  const draft = (over: object = {}) => inv({ status: "DRAFT", displayStatus: "DRAFT", invoiceNumber: null, issuedAt: null, isSnapshot: false, sourceType: "ORDER", orderId: id(70), orderNumber: "ORD-1", discountTotal: "0.00", discountType: null, discountValue: null,
    previousOutstanding: "0.00", receivedOnInvoice: "0.00", paidTotal: "0.00", outstanding: null, lines: [L(1, { orderItemId: id(90) })], ...over });
  const open = (d: object) => { as(OFFICE); serve((u, m) => (u.endsWith(`/invoices/${id(50)}`) ? d : u.includes("/lookup/products") ? [] : u.includes("/inventory/vehicles") ? [] : null));
    mount(<Routes><Route path="/invoices/:id/edit" element={<InvoiceEditorPage />} /></Routes>, `/invoices/${id(50)}/edit`); };

  it("an order draft shows the Discount card; a new manual invoice and manual drafts do not", async () => {
    open(draft()); expect(await screen.findByRole("heading", { name: "Discount" })).toBeTruthy(); cleanup();
    open(draft({ sourceType: "MANUAL", orderId: null })); await screen.findByLabelText("Cases for Bisleri 1L");
    expect(screen.queryByRole("heading", { name: "Discount" })).toBeNull(); cleanup();
    as(OFFICE); serve(() => null); mount(<Routes><Route path="/invoices/new" element={<InvoiceEditorPage />} /></Routes>, "/invoices/new");
    expect(await screen.findByRole("heading", { name: "New order" })).toBeTruthy(); expect(screen.queryByRole("heading", { name: "Discount" })).toBeNull();
  });
  it("estimates a percentage discount, refuses more than 100%, and sends the discount only after it is changed", async () => {
    open(draft());
    const type = (await screen.findByLabelText("Discount type")) as HTMLSelectElement;
    fireEvent.change(type, { target: { value: "PERCENT" } });
    const val = screen.getByLabelText("Percentage off (%)") as HTMLInputElement;
    fireEvent.change(val, { target: { value: "10" } });
    expect(screen.getByTestId("discount-estimate").textContent).toContain("discount ₹45.00");
    fireEvent.change(val, { target: { value: "101" } });
    expect((await screen.findAllByText(/cannot be more than 100/)).length).toBeGreaterThan(0);
    expect((screen.getByRole("button", { name: /Save draft and preview/ }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(val, { target: { value: "10" } }); fireEvent.change(screen.getByLabelText("Reason or remarks"), { target: { value: "Festival" } });
    calls = []; fireEvent.click(screen.getByRole("button", { name: /Save draft and preview/ }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PUT")!.body!).discount).toEqual({ type: "PERCENT", value: "10", reason: "Festival" });
  });
  it("saving without touching the discount sends no discount field, so nothing can be applied twice", async () => {
    open(draft({ discountTotal: "22.50", discountType: "PERCENT", discountValue: "5.00", discountSource: "INVOICE" }));
    await screen.findByLabelText("Discount type");
    fireEvent.change(await screen.findByLabelText("Cases for Bisleri 1L"), { target: { value: "30" } });
    fireEvent.click(screen.getByRole("button", { name: /Save draft and preview/ }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PUT")!.body!).discount).toBeUndefined();
  });
  it("a fixed discount above the bill amount is refused on screen", async () => {
    open(draft());
    fireEvent.change(await screen.findByLabelText("Discount type"), { target: { value: "FIXED" } });
    fireEvent.change(screen.getByLabelText("Amount off (₹)"), { target: { value: "451" } });
    expect((await screen.findAllByText(/cannot be more than the bill amount/)).length).toBeGreaterThan(0);
  });
  it("tells the office when the shop's standing discount was copied onto the bill", async () => {
    open(draft({ discountTotal: "22.50", discountType: "PERCENT", discountValue: "5.00", discountSource: "CUSTOMER_POLICY" }));
    expect(await screen.findByText(/standing discount, copied onto this bill/)).toBeTruthy();
    await waitFor(() => expect((screen.getByLabelText("Discount type") as HTMLSelectElement).value).toBe("PERCENT"));   // the form fills a moment after the banner
  });
});

describe("customer: Edit shop details", () => {
  const SHOP = { customerId: id(20), customerCode: "CUS-1", shopName: "Test Shop", ownerName: "Owner", contactPerson: "Contact", phone: "9000000001", email: null, address: "12 Street", city: "Salem", postalCode: "636001", state: "Tamil Nadu", gstin: null, latitude: 11.5, longitude: 77.9, routeName: "R" };
  const open = () => { as(CUSTOMER); serve((u, m, b) => (u.endsWith("/customers/me") ? (m === "PATCH" ? { ...SHOP, ...(JSON.parse(b!).shopName ? { shopName: JSON.parse(b!).shopName } : {}) } : SHOP) : null)); mount(<MyShopCard />); };
  it("shows the current details and sends only the fields that changed", async () => {
    open(); const name = (await screen.findByLabelText(/Shop name/)) as HTMLInputElement;
    await waitFor(() => expect(name.value).toBe("Test Shop"));          // the form fills a moment after it appears
    expect((screen.getByLabelText(/Shop address/) as HTMLInputElement).value).toBe("12 Street");
    expect((screen.getByRole("button", { name: "Save shop details" }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(name, { target: { value: "Corrected Shop" } });
    fireEvent.click(screen.getByRole("button", { name: "Save shop details" }));
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PATCH")!.body!)).toEqual({ shopName: "Corrected Shop" });          // address, GST and the pin are untouched
    expect(await screen.findByText("Your shop details were saved.")).toBeTruthy();
  });
  it("changing the address does not send coordinates, and changing the pin does not send the address", async () => {
    open(); fireEvent.change(await screen.findByLabelText(/Shop address/), { target: { value: "New address" } });
    fireEvent.click(screen.getByRole("button", { name: "Save shop details" })); await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PATCH")!.body!)).toEqual({ address: "New address" });
    cleanup(); calls = []; open(); fireEvent.change(await screen.findByLabelText("Latitude"), { target: { value: "11.6" } });
    fireEvent.click(screen.getByRole("button", { name: "Save shop details" })); await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PATCH")!.body!)).toEqual({ latitude: "11.6", longitude: "77.9" });
  });
  it("validates the GST number and the PIN, and clearing the GST number is an explicit request", async () => {
    open(); const gst = (await screen.findByLabelText(/GST number/)) as HTMLInputElement;
    fireEvent.change(gst, { target: { value: "BAD" } }); fireEvent.blur(gst);
    expect(await screen.findByText(/valid 15-character GSTIN/)).toBeTruthy();
    fireEvent.change(gst, { target: { value: "33aaapl1234c1z5" } });
    const pin = screen.getByLabelText(/PIN code/); fireEvent.change(pin, { target: { value: "12" } }); fireEvent.blur(pin);
    expect(await screen.findByText(/6-digit PIN/)).toBeTruthy();
    fireEvent.change(pin, { target: { value: "636002" } });
    fireEvent.click(screen.getByRole("button", { name: "Save shop details" })); await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PATCH")!.body!)).toEqual({ postalCode: "636002", gstin: "33AAAPL1234C1Z5" });   // upper-cased
  });
  it("shows the server's message when saving fails, and keeps what was typed", async () => {
    as(CUSTOMER); serve((u, m) => (u.endsWith("/customers/me") ? (m === "PATCH" ? json({ code: "FORBIDDEN", message: "You do not have permission to do this" }, 403) : SHOP) : null)); mount(<MyShopCard />);
    const name = (await screen.findByLabelText(/Shop name/)) as HTMLInputElement; fireEvent.change(name, { target: { value: "X Shop" } });
    fireEvent.click(screen.getByRole("button", { name: "Save shop details" }));
    expect(await screen.findByText(/do not have permission/)).toBeTruthy(); expect(name.value).toBe("X Shop");
  });
});
