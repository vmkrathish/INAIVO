import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { Layout } from "../features/layout/Layout.tsx";
import { Guard } from "../app.tsx";
import { InvoicesPage } from "../features/invoices/InvoicesPage.tsx";
import { InvoiceDetailPage } from "../features/invoices/InvoiceDetailPage.tsx";
import { InvoiceEditorPage } from "../features/invoices/InvoiceEditorPage.tsx";
import { qtyText, rs } from "../features/invoices/shared.tsx";
import { useAuth } from "../lib/auth-store.ts";

const putQty = (name: string, v: string) => { const [c = "", l = ""] = v.split("."); fireEvent.change(screen.getByLabelText(`Cases for ${name}`), { target: { value: c } }); fireEvent.change(screen.getByLabelText(`Loose pieces for ${name}`), { target: { value: l } }); };
const getQty = (name: string) => { const c = (screen.getByLabelText(`Cases for ${name}`) as HTMLInputElement).value, l = (screen.getByLabelText(`Loose pieces for ${name}`) as HTMLInputElement).value; return l === "" ? c : `${c}.${l.padStart(2, "0")}`; };

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const U = "00000000-0000-4000-8000-0000000000";
const id = (n: number) => `${U}${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const OFFICE = { role: "OFFICE_STAFF", permissions: ["invoice:read", "invoice:manage", "invoice:share", "order:read", "agency:read"] };
const ADMIN = { role: "ADMIN", permissions: [...OFFICE.permissions, "invoice:cancel"] };
const CUSTOMER = { role: "CUSTOMER", permissions: ["invoice:read", "invoice:share", "order:read"] };
const as = (u: { role: string; permissions: string[] }) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, ...u } as never });
const qc = () => new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } });
const mount = (ui: React.ReactNode, at = "/") => render(<QueryClientProvider client={qc()}><ToastProvider><MemoryRouter initialEntries={[at]}>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);

const AGENCY = { displayName: "SRS Agencies", legalName: "SRS Agencies", addressLine1: "Vayakkadu", city: "Sankagiri", state: "Tamil Nadu", postalCode: "637301", phone: "9865882977", email: "srs@example.com", gstin: "33BBUPK9981Q1ZC", fssaiNumber: null, upiId: "kumarsrs2977@oksbi", invoiceDeclaration: "We certify the goods are as described." };
const BUYER = { shopName: "Anbu Stores", ownerName: "Anbu", customerCode: "CUS-100000000001", phone: "9700001001", address: "1 Main Road", city: "Salem", postalCode: "636001", route: "Route A" };
const line = (over: object = {}) => ({ lineNo: 1, productId: id(10), productCode: "COCA", productName: "Coca-Cola 600ml", hsnCode: null, quantityPieces: 54, piecesPerCase: 24, ratePerCase: "910.00", unitPrice: "37.9167", lineTotal: "2047.50", taxRate: "0", cgstAmount: "0", sgstAmount: "0", igstAmount: "0", lineType: "ORDERED", orderItemId: null, ...over });
const detail = (over: object = {}) => ({
  id: id(50), invoiceNumber: "INV-05-07-2025-001", status: "ISSUED", displayStatus: "ISSUED", customerId: id(20), shopName: "Anbu Stores", ownerName: "Anbu", customerCode: "CUS-100000000001", orderId: null, orderNumber: null, sourceType: "MANUAL",
  invoiceDate: "2025-07-05", issuedAt: "2025-07-05T05:00:00Z", createdAt: "2025-07-05T04:00:00Z", updatedAt: "2025-07-05T05:00:00Z", vehicleNumber: null, notes: null, cancelledAt: null, cancelReason: null, replacesInvoiceId: null, replacesNumber: null, replacedById: null,
  versionId: id(60), versionNumber: 1, subtotal: "2047.50", cgstTotal: "0", sgstTotal: "0", igstTotal: "0", roundOff: "0.50", grandTotal: "2048.00", balancePayable: "0.00", creditAvailable: "10000.00", amountPayable: "2048.00",
  paymentStatus: "UNPAID", paidTotal: "0.00", outstanding: "2048.00", lines: [line(), line({ lineNo: 2, productId: id(11), productName: "Free sample", quantityPieces: 6, ratePerCase: "0.00", lineTotal: "0.00", lineType: "COMPLEMENTARY" })],
  payments: [], amountInWords: "Two Thousand And Forty Eight Rupees Only", isSnapshot: true, agency: AGENCY, buyer: BUYER, taxEnabled: false, ...over,
});
const row = (over: object = {}) => ({ id: id(50), invoiceNumber: "INV-05-07-2025-001", status: "ISSUED", displayStatus: "ISSUED", customerId: id(20), shopName: "Anbu Stores", customerCode: "CUS-100000000001", orderId: null, orderNumber: null, sourceType: "MANUAL", invoiceDate: "2025-07-05", grandTotal: "2048.00", amountPayable: "2048.00", ...over });

let calls: { url: string; method: string; body?: string }[] = [];
const serve = (handler: (url: string, method: string, body?: string) => unknown | Response) => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
  const url = String(u), method = init?.method ?? "GET", body = typeof init?.body === "string" ? init.body : undefined;
  calls.push({ url, method, body });
  const r = handler(url, method, body);
  return r instanceof Response ? r : json(r ?? { code: "NOT_FOUND", message: "no" }, r ? 200 : 404);
});

beforeEach(() => {
  cleanup(); localStorage.clear(); calls = [];
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
  vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ code: "NOT_FOUND", message: "no" }, 404));
});
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe("invoice helpers", () => {
  it("prints quantities the SRS way and money with Rs. and Indian grouping", () => {
    expect(qtyText(72, 24)).toBe("3"); expect(qtyText(54, 24)).toBe("2.06"); expect(qtyText(18, 24)).toBe("0.18");
    expect(qtyText(48, 24, true)).toBe("2"); expect(qtyText(30, 24)).toBe("1.06");
    expect(rs("1250000.5")).toBe("Rs.12,50,000.50"); expect(rs(null)).toBe("—");
  });
});

describe("navigation and access", () => {
  const items = () => Array.from(document.querySelectorAll("aside .x-nav-item")).map(e => e.textContent ?? "");
  it.each([["office", OFFICE], ["customer", CUSTOMER]])("%s sees an Invoices menu entry that links to /invoices", (_n, u) => {
    as(u); mount(<Routes><Route element={<Layout />}><Route index element={<div />} /></Route></Routes>);
    expect(items().some(t => /^Invoices/.test(t))).toBe(true);
    expect(document.querySelector('aside a[href="/invoices"]')).toBeTruthy();
  });
  it("a customer typing /invoices/new gets the not-available page", () => {
    as(CUSTOMER); mount(<Routes><Route path="/invoices/new" element={<Guard anyOf={["invoice:manage"]}><div>editor</div></Guard>} /></Routes>, "/invoices/new");
    expect(screen.getByText("Not available for your role")).toBeTruthy(); expect(screen.queryByText("editor")).toBeNull();
  });
});

describe("invoice list", () => {
  it("shows invoices, a draft without a number, the issued total, and sends every filter to the server", async () => {
    as(OFFICE);
    serve(u => u.includes("/invoices?") ? { items: [row(), row({ id: id(51), invoiceNumber: null, status: "DRAFT", displayStatus: "DRAFT", grandTotal: "100.00", amountPayable: "100.00" })], total: 2, issuedTotal: "2048.00" } : null);
    mount(<Routes><Route path="/invoices" element={<InvoicesPage />} /></Routes>, "/invoices");
    expect(await screen.findByText("INV-05-07-2025-001")).toBeTruthy();
    expect(screen.getByText("Draft (not numbered)")).toBeTruthy();
    expect(screen.getByTestId("invoice-issued-total").textContent).toContain("Rs.2,048.00");
    fireEvent.click(screen.getByRole("button", { name: "Paid" }));
    fireEvent.change(screen.getByLabelText("Source"), { target: { value: "ORDER" } });
    fireEvent.change(screen.getByLabelText("From"), { target: { value: "2025-07-01" } });
    fireEvent.change(screen.getByLabelText("To"), { target: { value: "2025-07-31" } });
    fireEvent.change(screen.getByPlaceholderText(/Search invoice number/), { target: { value: "anbu" } });
    await waitFor(() => {
      const last = calls.filter(c => c.url.includes("/invoices?")).pop()!.url;
      for (const part of ["status=PAID", "source=ORDER", "dateFrom=2025-07-01", "dateTo=2025-07-31", "search=anbu"]) expect(last).toContain(part);
    });
  });
  it("a customer sees 'My invoices', no New invoice button and no Drafts filter", async () => {
    as(CUSTOMER); serve(u => u.includes("/invoices?") ? { items: [row()], total: 1, issuedTotal: "2048.00" } : null);
    mount(<Routes><Route path="/invoices" element={<InvoicesPage />} /></Routes>, "/invoices");
    expect(await screen.findByText("My invoices")).toBeTruthy();
    expect(screen.queryByText("New invoice")).toBeNull(); expect(screen.queryByRole("button", { name: "Drafts" })).toBeNull();
  });
});

describe("invoice detail", () => {
  const open = (d: object) => { serve(u => (u.endsWith(`/invoices/${id(50)}`) ? d : null)); mount(<Routes><Route path="/invoices/:id" element={<InvoiceDetailPage />} /></Routes>, `/invoices/${id(50)}`); };
  it("renders the A4 sheet from the stored invoice: number, SRS quantity format, complementary row, totals, words, UPI and declaration", async () => {
    as(OFFICE); open(detail({ agency: { ...AGENCY, ownerName: "M Kumar", owner_name: "M Kumar" } }));
    const sheet = await screen.findByTestId("invoice-sheet");
    const t = sheet.textContent ?? "";
    expect(t).not.toMatch(/proprietor/i); expect(t).not.toContain("M Kumar");   // the proprietor is never part of an invoice (the buyer's "Owner" row is the customer)
    for (const s of ["INV-05-07-2025-001", "ANBU STORES", "CUS-100000000001", "2.06", "Sno.", "Piece MRP", "Piece Rate", "Case Rate", "24qty", "Complementary", "Rs.910.00", "Rs.2,048.00", "(+ 0.50)", "Amount in words:", "Two Thousand And Forty Eight Rupees Only", "kumarsrs2977@oksbi", "We certify the goods are as described.", "FSSAI NO: None"]) expect(t, s).toContain(s);
    expect(t).not.toContain("HSN");
    expect(within(sheet).queryByText(/STATUS:/)).toBeNull();
  });
  it("an unpaid issued invoice offers payment, print, download, open and share", async () => {
    as(OFFICE); open(detail()); await screen.findByTestId("invoice-sheet");
    for (const n of ["Record payment", "Print", "Download PDF", "Open PDF", "Share"]) expect(screen.getByRole("button", { name: new RegExp(`^${n}`) }), n).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Cancel invoice/ })).toBeNull();      // only the administrator may cancel an issued invoice
  });
  it("Print prints the same server-rendered PDF as Preview and Download through a hidden frame, never the HTML page", async () => {
    as(OFFICE);
    const spy = serve(u => u.includes("/pdf") ? new Response(new Blob(["%PDF-1.4"], { type: "application/pdf" }), { status: 200 }) : u.endsWith(`/invoices/${id(50)}`) ? detail() : null);
    mount(<Routes><Route path="/invoices/:id" element={<InvoiceDetailPage />} /></Routes>, `/invoices/${id(50)}`);
    await screen.findByTestId("invoice-sheet");
    vi.stubGlobal("URL", Object.assign(URL, { createObjectURL: vi.fn(() => "blob:pdf-1"), revokeObjectURL: vi.fn() }));
    const pageprint = vi.fn(); vi.stubGlobal("print", pageprint);
    fireEvent.click(screen.getByRole("button", { name: /^Print/ }));
    const frame = await waitFor(() => { const f = document.querySelector("iframe[title='Invoice PDF for printing']") as HTMLIFrameElement | null; expect(f).toBeTruthy(); return f!; });
    expect(frame.getAttribute("src")).toBe("blob:pdf-1");
    expect(spy.mock.calls.some(c => String(c[0]).includes("/pdf") && !String(c[0]).includes("download=true"))).toBe(true);   // the person's own sign-in, same endpoint as Preview
    const framePrint = vi.fn(); Object.defineProperty(frame, "contentWindow", { value: { focus: vi.fn(), print: framePrint, close: vi.fn() } });
    frame.dispatchEvent(new Event("load"));
    expect(framePrint).toHaveBeenCalled();
    expect(pageprint).not.toHaveBeenCalled();                                          // window.print() on the HTML page is never used
    frame.remove();
  });
  it("only the administrator sees Cancel invoice on an issued invoice", async () => {
    as(ADMIN); open(detail()); expect(await screen.findByRole("button", { name: /Cancel invoice/ })).toBeTruthy();
  });
  it("Download PDF asks for the attachment version with the person's own sign-in, never a public link", async () => {
    as(OFFICE);
    serve(u => u.includes("/pdf") ? new Response(new Blob(["%PDF-1.4"], { type: "application/pdf" }), { status: 200 }) : u.endsWith(`/invoices/${id(50)}`) ? detail() : null);
    mount(<Routes><Route path="/invoices/:id" element={<InvoiceDetailPage />} /></Routes>, `/invoices/${id(50)}`);
    await screen.findByTestId("invoice-sheet");
    vi.stubGlobal("URL", Object.assign(URL, { createObjectURL: vi.fn(() => "blob:x"), revokeObjectURL: vi.fn() }));
    fireEvent.click(screen.getByRole("button", { name: /Download PDF/ }));
    await waitFor(() => expect(calls.some(c => c.url.includes(`/invoices/${id(50)}/pdf?download=true`))).toBe(true));
  });
  it("a draft shows its blockers, disables Issue, and carries the draft banner and watermark", async () => {
    as(OFFICE); open(detail({ invoiceNumber: null, status: "DRAFT", displayStatus: "DRAFT", issuedAt: null, canIssue: false, blockers: ["Tax is on but the HSN code is missing for Coca-Cola 600ml"], isSnapshot: false }));
    expect(await screen.findByText(/cannot be issued yet/)).toBeTruthy();
    expect(screen.getByText(/HSN code is missing/)).toBeTruthy();
    expect((screen.getByRole("button", { name: /Issue invoice/ }) as HTMLButtonElement).disabled).toBe(true);
    expect(screen.getByTestId("invoice-sheet").textContent).toContain("STATUS: DRAFT - NOT A TAX INVOICE");
    expect(screen.getByRole("button", { name: /Preview PDF/ })).toBeTruthy();
  });
  it("a customer can view, print, download and share but never edit, issue, pay or cancel", async () => {
    as(CUSTOMER); open(detail({ payments: [] }));
    await screen.findByTestId("invoice-sheet");
    for (const n of [/Edit draft/, /Issue invoice/, /Record payment/, /Cancel invoice/, /Re-issue/]) expect(screen.queryByRole("button", { name: n }), String(n)).toBeNull();
    for (const n of [/^Print/, /Download PDF/, /^Share/]) expect(screen.getByRole("button", { name: n })).toBeTruthy();
  });
  it("sharing creates a secure expiring link, offers copy and WhatsApp, and the staff can revoke it", async () => {
    as(OFFICE);
    serve((u, m) => m === "POST" && u.endsWith("/share") ? { url: "https://api.example.com/api/v1/public/invoices/TOKEN123/pdf", expiresAt: "2025-07-08T05:00:00Z", whatsappUrl: "https://wa.me/919700001001?text=hello", message: "hello" }
      : m === "DELETE" && u.endsWith("/share") ? { revoked: 1 } : u.endsWith(`/invoices/${id(50)}`) ? detail() : null);
    mount(<Routes><Route path="/invoices/:id" element={<InvoiceDetailPage />} /></Routes>, `/invoices/${id(50)}`);
    await screen.findByTestId("invoice-sheet");
    fireEvent.click(screen.getByRole("button", { name: /^Share/ }));
    fireEvent.change(screen.getByLabelText("Link stays valid for"), { target: { value: "168" } });
    fireEvent.click(screen.getByRole("button", { name: /Create secure link/ }));
    expect(await screen.findByDisplayValue(/public\/invoices\/TOKEN123\/pdf/)).toBeTruthy();
    expect(JSON.parse(calls.find(c => c.url.endsWith("/share") && c.method === "POST")!.body!)).toEqual({ hours: 168 });
    expect((screen.getByText("Send on WhatsApp") as HTMLAnchorElement).href).toContain("wa.me/919700001001");
    fireEvent.click(screen.getByRole("button", { name: /Revoke all links/ }));
    await waitFor(() => expect(calls.some(c => c.method === "DELETE" && c.url.endsWith("/share"))).toBe(true));
    expect(await screen.findByRole("button", { name: /Create secure link/ })).toBeTruthy();
  });
});

describe("invoice editor", () => {
  const PRODUCT = { productId: id(10), productCode: "COCA", name: "Coca-Cola 600ml", hsnCode: null, piecesPerCase: 24, ratePerCase: "910.00" };
  const CUST = { id: id(20), shopName: "Anbu Stores", ownerName: "Anbu", customerCode: "CUS-100000000001", city: "Salem", phone: "9700001001" };
  const fillBill = async () => {
    expect(screen.queryByRole("button", { name: /Anbu Stores/ })).toBeNull();   // no shop list before a search
    fireEvent.change(screen.getByLabelText("Find a shop"), { target: { value: "anbu" } });
    fireEvent.click(await screen.findByRole("button", { name: /Anbu Stores/ }));
    fireEvent.change(screen.getByLabelText("Add a product"), { target: { value: "coca" } });
    fireEvent.click(await screen.findByRole("button", { name: "Add" }));
    expect((screen.getByLabelText("Case rate for Coca-Cola 600ml") as HTMLInputElement).placeholder).toContain("910.00");   // the approved price is shown, never typed in for them
  };
  const mountNew = () => mount(<Routes><Route path="/invoices/new" element={<InvoiceEditorPage />} /><Route path="/invoices/:id" element={<div>detail page</div>} /></Routes>, "/invoices/new");
  it("builds a manual draft: one Qty field gives cases, loose pieces and the amount, and the server prices it", async () => {
    as(OFFICE);
    serve((u, m) => u.includes("/invoices/lookup/customers") ? [CUST] : u.includes("/invoices/lookup/products") ? [PRODUCT] : m === "POST" && u.endsWith("/invoices") ? detail({ id: id(52), status: "DRAFT", displayStatus: "DRAFT", invoiceNumber: null }) : null)
    mountNew();
    const save = () => screen.getByRole("button", { name: /Save and issue invoice|Save draft and preview/ }) as HTMLButtonElement;
    expect(save().disabled).toBe(true);
    await fillBill();
    fireEvent.click(screen.getByLabelText(/Issue the invoice now/));   // keep it as a draft
    const NAME = "Coca-Cola 600ml";
    expect(screen.getByTestId("line-description").textContent).toBe("Coca-Cola 600ml 24qty");
    putQty(NAME, "1.30");                                                                            // 30 loose pieces at 24 per case become 2 cases + 6 pieces at once
    expect(getQty(NAME)).toBe("2.06"); expect(screen.getByTestId("qty-hint").textContent).toBe("2 cases + 6 pieces = 54 pieces");
    putQty(NAME, "2.06");
    expect(screen.getByTestId("qty-hint").textContent).toBe("2 cases + 6 pieces = 54 pieces");
    expect(screen.getByTestId("piece-rate").textContent).toBe("Rs.37.92");
    expect(screen.getByTestId("line-total").textContent).toBe("Rs.2,047.52");                           // 2 x 910 + 6 x 37.92, never 2.06 x 910
    await waitFor(() => expect(save().disabled).toBe(false));
    fireEvent.click(save());
    expect(await screen.findByText("detail page")).toBeTruthy();
    const post = calls.find(c => c.method === "POST" && c.url.endsWith("/invoices"))!;
    expect(JSON.parse(post.body!)).toEqual({ customerId: id(20), lines: [{ productId: id(10), cases: 2, pieces: 6, lineType: "ORDERED" }] });   // the notation is split into cases and loose pieces; no rate sent: the server uses the approved price
    expect(calls.some(c => c.url.endsWith("/issue"))).toBe(false);
  });
  it("Create Bill saves, issues through the invoice workflow and records the payment received", async () => {
    as(OFFICE);
    serve((u, m) => u.includes("/invoices/lookup/customers") ? [CUST] : u.includes("/invoices/lookup/products") ? [PRODUCT]
      : m === "POST" && u.endsWith("/invoices") ? detail({ id: id(52), status: "DRAFT", displayStatus: "DRAFT", invoiceNumber: null })
      : m === "POST" && u.endsWith(`/invoices/${id(52)}/issue`) ? detail({ id: id(52) }) : m === "POST" && u.endsWith(`/invoices/${id(52)}/payments`) ? detail({ id: id(52) }) : null);
    mountNew();
    await fillBill();
    putQty("Coca-Cola 600ml", "2");
    fireEvent.change(screen.getByLabelText(/Amount received/), { target: { value: "500" } });
    const btn = await screen.findByRole("button", { name: /Save, issue and record payment/ });
    fireEvent.click(btn);
    expect(await screen.findByText("detail page")).toBeTruthy();
    const order = calls.filter(c => c.method === "POST").map(c => c.url.replace(/^.*\/invoices/, "/invoices"));
    expect(order.slice(-3)).toEqual(["/invoices", `/invoices/${id(52)}/issue`, `/invoices/${id(52)}/payments`]);
    expect(JSON.parse(calls.find(c => c.url.endsWith("/payments"))!.body!)).toEqual({ amount: "500", method: "CASH" });
  });
  it("reopening a draft rebuilds the exact Qty notation and saves the same cases and loose pieces back", async () => {
    as(OFFICE);
    const L = (n: number, productId: string, name: string, pieces: number, ppc: number, rate: string) => ({ lineNo: n, productId, productCode: `P${n}`, productName: name, hsnCode: null, quantityPieces: pieces, piecesPerCase: ppc, ratePerCase: rate, unitPrice: "0", pieceMrp: null, pieceRate: null, lineTotal: "0", taxRate: "0", cgstAmount: "0", sgstAmount: "0", igstAmount: "0", lineType: "ORDERED", orderItemId: null });
    const draftInv = detail({ id: id(54), status: "DRAFT", displayStatus: "DRAFT", invoiceNumber: null, isSnapshot: false,
      lines: [L(1, id(81), "Bisleri 1L", 62, 12, "150.00"), L(2, id(82), "Coca-Cola Original 2.25L", 3, 9, "810.00"), L(3, id(83), "Tilo Citrus Lemon 200ml", 131, 12, "150.00"), L(4, id(84), "Bisleri Club Soda 300ml", 48, 24, "480.00")] });
    serve((u, m) => u.endsWith(`/invoices/${id(54)}`) && m === "GET" ? draftInv : m === "PUT" && u.endsWith(`/invoices/${id(54)}`) ? draftInv : u.includes("/invoices/lookup/products") ? [] : null);
    mount(<Routes><Route path="/invoices/:id/edit" element={<InvoiceEditorPage />} /><Route path="/invoices/:id" element={<div>detail page</div>} /></Routes>, `/invoices/${id(54)}/edit`);
    const qty = async (name: string) => { await screen.findByLabelText(`Cases for ${name}`); return { value: getQty(name) }; };
    expect((await qty("Bisleri 1L")).value).toBe("5.02"); expect((await qty("Coca-Cola Original 2.25L")).value).toBe("0.03");
    expect((await qty("Tilo Citrus Lemon 200ml")).value).toBe("10.11"); expect((await qty("Bisleri Club Soda 300ml")).value).toBe("2");
    expect(screen.getAllByTestId("line-description").map(e => e.textContent)).toEqual(["Bisleri 1L 12qty", "Coca-Cola Original 2.25L 9qty", "Tilo Citrus Lemon 200ml 12qty", "Bisleri Club Soda 300ml 24qty"]);
    expect(screen.getAllByTestId("line-total").map(e => e.textContent)).toEqual(["Rs.775.00", "Rs.270.00", "Rs.1,637.50", "Rs.960.00"]);
    fireEvent.click(screen.getByRole("button", { name: /Save draft and preview/ }));
    expect(await screen.findByText("detail page")).toBeTruthy();
    const put = JSON.parse(calls.find(c => c.method === "PUT")!.body!);
    expect(put.lines.map((x: { cases: number; pieces: number }) => [x.cases, x.pieces])).toEqual([[5, 2], [0, 3], [10, 11], [2, 0]]);
  });
  it("an issued invoice cannot be edited: the editor says so and links to the invoice", async () => {
    as(OFFICE); serve(u => (u.endsWith(`/invoices/${id(50)}`) ? detail() : null));
    mount(<Routes><Route path="/invoices/:id/edit" element={<InvoiceEditorPage />} /></Routes>, `/invoices/${id(50)}/edit`);
    expect(await screen.findByText("This invoice is no longer a draft")).toBeTruthy();
  });
  it("an order link creates the draft once and continues in the editor", async () => {
    as(OFFICE);
    serve((u, m) => m === "POST" && u.endsWith("/invoices") ? detail({ id: id(53), status: "DRAFT", displayStatus: "DRAFT", invoiceNumber: null, canIssue: true, blockers: [] })
      : u.endsWith(`/invoices/${id(53)}`) ? detail({ id: id(53), status: "DRAFT", displayStatus: "DRAFT", invoiceNumber: null }) : null);
    mount(<Routes><Route path="/invoices/new" element={<InvoiceEditorPage />} /><Route path="/invoices/:id/edit" element={<InvoiceEditorPage />} /></Routes>, `/invoices/new?orderId=${id(70)}`);
    expect(await screen.findByRole("heading", { name: /Edit draft/ })).toBeTruthy();
    const posts = calls.filter(c => c.method === "POST" && c.url.endsWith("/invoices"));
    expect(posts).toHaveLength(1); expect(JSON.parse(posts[0]!.body!)).toEqual({ orderId: id(70) });
  });
});
