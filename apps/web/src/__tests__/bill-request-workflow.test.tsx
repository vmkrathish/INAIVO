import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { BillRequestDetailPage, BillRequestEditPage, BillRequestsPage } from "../features/requests/BillRequests.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-0000000000${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const OFFICE = { role: "OFFICE_STAFF", permissions: ["request:review", "request:bill:create", "catalogue:read"] };
const ADMIN = { role: "ADMIN", permissions: ["request:review", "catalogue:read"] };
const SALES = { role: "SALESMAN", permissions: ["request:bill:create", "catalogue:read"] };
const as = (u: { role: string; permissions: string[] }) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, ...u } as never });
const mount = (ui: React.ReactNode, at: string) => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[at]}>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);
const SHOP = id(30), SM = id(5), P1 = id(40), U1 = id(41);
const row = (o: object = {}) => ({ id: id(60), requestNumber: "BRQ-1", status: "SUBMITTED", salesmanId: SM, salesmanName: "Ravi", createdBy: id(2), createdByName: "Office Anu", customerId: SHOP, shopName: "Fresh Mart", notes: "remark", deliveryNotes: "Back gate", requestedFor: "2099-01-05",
  createdAt: "2026-12-01T10:00:00Z", updatedAt: "2026-12-01T10:00:00Z", lineCount: 1, pieces: 12, editable: false, ...o });
const item = { id: id(50), productId: P1, productCode: "P-1", productName: "Biscuit", unitName: "Case", packagingOptionId: U1, quantity: 1, pieces: 12, availablePieces: 5, unitPrice: "300.00", lineTotal: "300.00" };
const DETAIL = (o: object = {}) => ({ ...row(), items: [item], events: [{ id: id(80), event: "SUBMITTED", createdAt: "2026-12-01T10:00:00Z", actorName: "Office Anu" }], stockOk: false, pricing: { total: "300.00", unpricedLines: 0 }, ...o });
const cat = [{ productId: P1, productCode: "P-1", name: "Biscuit", brand: "Brit", category: "Snacks", casePieces: 12, units: [{ id: U1, displayName: "Case", pieceQuantity: 12, unitPrice: "300.00" }] },
  { productId: id(42), productCode: "P-2", name: "Soap", brand: "Lux", category: "Home", casePieces: 6, units: [{ id: id(43), displayName: "Case", pieceQuantity: 6, unitPrice: "100.00" }] }];
let calls: { url: string; method: string; body?: string }[] = [];
const serve = (detail: object = DETAIL()) => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
  const path = String(u).replace(/^.*\/api(\/v1)?/, ""), m = init?.method ?? "GET"; calls.push({ url: path, method: m, body: init?.body as string | undefined });
  if (path.startsWith("/requests/salesmen")) return json([{ id: SM, fullName: "Ravi" }]);
  if (path.startsWith("/orders/catalogue")) return json(cat);
  if (path.startsWith("/customers?")) return json({ items: [{ id: SHOP, customerCode: "C-9", ownerName: "Owner", shopName: "Fresh Mart", phone: "9000011111", city: "Salem", routeId: null, routeName: "Salem road", status: "ACTIVE", lastInvoiceDate: null, outstanding: "0.00", creditBalance: "0.00", openInvoiceCount: 0 }], total: 1, limit: 50, offset: 0, summary: { activeCustomers: 1, allCustomers: 1, totalOutstanding: null, totalCredit: null, customersWithDues: null } });
  if (path.startsWith("/sales/customers")) return json([{ id: SHOP, shopName: "Fresh Mart", ownerName: "Owner", city: "Salem", phone: "9000011111" }]);
  if (path.startsWith("/inventory/my-stock")) return json({ vehicle: null, items: [], summary: { products: 1, outOfStock: 0, low: 0, totalPieces: 24 }, recent: [], flow: [{ productId: P1, productCode: "P-1", productName: "Biscuit", piecesPerCase: 12, loaded: 24, unloaded: 0, sold: 0, returned: 0, damaged: 0, adjusted: 0, currentPieces: 24, committedPieces: 0, availablePieces: 24 }] });
  if (m === "POST" && path === "/bill-requests") return json(DETAIL(), 201);
  if (m === "POST") return json(detail);
  if (/^\/bill-requests\/[0-9a-f-]{36}/.test(path)) return json(detail);
  if (path.startsWith("/bill-requests")) return json({ items: [row()], total: 1, submitted: 4, approved: 3, rejected: 2, fulfilled: 1 });
  return json({ code: "NOT_FOUND", message: "no" }, 404);
});
beforeEach(() => { cleanup(); calls = []; as(OFFICE); vi.stubGlobal("matchMedia", (q: string) => ({ matches: false, media: q, addEventListener: () => undefined, removeEventListener: () => undefined })); });
afterEach(() => { vi.restoreAllMocks(); vi.unstubAllGlobals(); });
const detail = (d: object) => { serve(d); mount(<Routes><Route path="/bill-requests/:id" element={<BillRequestDetailPage />} /></Routes>, `/bill-requests/${id(60)}`); };
const form = () => { serve(); mount(<Routes><Route path="/bill-requests/new" element={<BillRequestEditPage />} /></Routes>, "/bill-requests/new"); };

describe("Bill requests: list", () => {
  it("shows summary cards and the salesman filter to reviewers, and sends filters to the server", async () => {
    serve(); mount(<Routes><Route path="/bill-requests" element={<BillRequestsPage />} /></Routes>, "/bill-requests");
    expect(await screen.findByRole("link", { name: "BRQ-1" })).toBeTruthy();
    for (const t of ["Pending approval", "Approved", "Rejected", "Billed"]) expect(screen.getAllByText(t).length).toBeGreaterThan(0);
    expect(screen.getByText(/Raised by Office Anu/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Salesman"), { target: { value: SM } }); fireEvent.change(screen.getByLabelText("From"), { target: { value: "2026-12-01" } });
    await waitFor(() => expect(calls.at(-1)!.url).toMatch(new RegExp(`salesmanId=${SM}.*dateFrom=2026-12-01|dateFrom=2026-12-01.*salesmanId=${SM}`)));
  });
  it("a salesman has no salesman filter", async () => {
    as(SALES); serve(); mount(<Routes><Route path="/bill-requests" element={<BillRequestsPage />} /></Routes>, "/bill-requests");
    await screen.findByRole("link", { name: "BRQ-1" }); expect(screen.queryByLabelText("Salesman")).toBeNull();
  });
});

describe("Bill requests: creating", () => {
  it("office raises it for a salesman, sees approved prices, confirms, and the body carries the salesman, dates and notes", async () => {
    form(); const sel = await screen.findByLabelText(/^Salesman/); await waitFor(() => expect(sel.querySelectorAll("option").length).toBeGreaterThan(1)); fireEvent.change(sel, { target: { value: SM } });
    await waitFor(() => expect(screen.getByLabelText(/^Shop/).querySelectorAll("option").length).toBeGreaterThan(1));
    fireEvent.change(screen.getByLabelText(/^Shop/), { target: { value: SHOP } });
    expect(await screen.findByText(/₹300.00 per Case/)).toBeTruthy();
    fireEvent.click(screen.getAllByRole("button", { name: "Add" })[0]!);
    fireEvent.change(screen.getByLabelText(/Requested delivery date/), { target: { value: "2099-01-05" } }); fireEvent.change(screen.getByLabelText(/Delivery notes/), { target: { value: "Back gate" } });
    fireEvent.click(screen.getByRole("button", { name: /Review and send/})); expect(await screen.findByText("Confirm bill request")).toBeTruthy(); expect(calls.some(c => c.method === "POST")).toBe(false);
    fireEvent.click(screen.getByRole("button", { name: "Confirm and send" }));
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url === "/bill-requests")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "POST")!.body!)).toMatchObject({ customerId: SHOP, salesmanId: SM, requestedFor: "2099-01-05", deliveryNotes: "Back gate", items: [{ productId: P1, packagingOptionId: U1, quantity: 1 }] });
    expect(calls.some(c => c.url.endsWith("/submit"))).toBe(false);   // office requests are created already submitted
  });
  it("the category filter narrows the products; adding the same product and unit twice makes one line", async () => {
    form(); await screen.findByText("Biscuit");
    fireEvent.change(screen.getByLabelText("Category"), { target: { value: "Home" } });
    expect(screen.queryByText("Biscuit")).toBeNull(); expect(screen.getByText("Soap")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Category"), { target: { value: "" } });
    fireEvent.click(screen.getAllByRole("button", { name: "Add" })[0]!); fireEvent.click(screen.getAllByRole("button", { name: "Add" })[0]!);
    expect(screen.getAllByLabelText("Quantity of Biscuit")).toHaveLength(1); expect((screen.getByLabelText("Quantity of Biscuit") as HTMLInputElement).value).toBe("2");
  });
  it("incomplete requests cannot be sent", async () => {
    form(); fireEvent.click(await screen.findByRole("button", { name: /Review and send/ }));
    expect((await screen.findAllByRole("alert")).some(a => /Choose the salesman/.test(a.textContent ?? ""))).toBe(true); expect(calls.some(c => c.method === "POST")).toBe(false);
  });
  it("a salesman sees no prices and cannot ask for more than is on his vehicle", async () => {
    as(SALES); form(); await screen.findByText("Biscuit");
    expect(screen.queryByText(/per Case/)).toBeNull(); expect(screen.queryByLabelText(/^Salesman/)).toBeNull();
    fireEvent.change(await screen.findByLabelText(/^Shop/), { target: { value: SHOP } });
    fireEvent.change(screen.getAllByLabelText("Qty")[0]!, { target: { value: "5" } }); fireEvent.click(screen.getAllByRole("button", { name: "Add" })[0]!);   // 5 cases = 60 pieces, 24 free
    fireEvent.click(screen.getByRole("button", { name: /Review and send/ })); fireEvent.click(await screen.findByRole("button", { name: "Confirm and send" }));
    expect((await screen.findAllByRole("alert")).some(a => /only 24 are free/.test(a.textContent ?? ""))).toBe(true); expect(calls.some(c => c.method === "POST")).toBe(false);
  });
});

describe("Bill requests: review", () => {
  it("a reviewer sees vehicle stock, prices, the total, and a shortage warning; approving sends a reason field", async () => {
    detail(DETAIL());
    expect((await screen.findAllByText("₹300.00", { selector: "td" })).length).toBe(2); expect(screen.getByText(/Estimated total ₹300.00/)).toBeTruthy(); expect(screen.getByText(/does not hold enough/)).toBeTruthy(); expect(screen.getByText("Back gate")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Approve" })); fireEvent.click((await screen.findAllByRole("button", { name: "Approve" })).at(-1)!);
    await waitFor(() => expect(calls.some(c => c.url.endsWith("/approve") && c.method === "POST")).toBe(true));
    const body = calls.find(c => c.url.endsWith("/approve"))?.body; expect(body === undefined || !("note" in JSON.parse(body))).toBe(true);
  });
  it("the salesman never receives or sees stock or prices", async () => {
    as(SALES); detail(DETAIL({ items: [{ ...item, availablePieces: undefined, unitPrice: null, lineTotal: null }], pricing: null, stockOk: null }));
    await screen.findByText("Biscuit"); expect(screen.queryByText(/Unit price/)).toBeNull(); expect(screen.queryByText(/Estimated total/)).toBeNull(); expect(screen.queryByRole("button", { name: "Approve" })).toBeNull();
  });
  it("rejecting needs a reason", async () => {
    detail(DETAIL());
    fireEvent.click(await screen.findByRole("button", { name: "Reject" }));
    expect((screen.getAllByRole("button", { name: "Reject" }).at(-1) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/Reason/), { target: { value: "Out of stock" } }); fireEvent.click(screen.getAllByRole("button", { name: "Reject" }).at(-1)!);
    await waitFor(() => expect(calls.some(c => c.url.endsWith("/reject") && c.body === JSON.stringify({ reason: "Out of stock" }))).toBe(true));
  });
  it("administrators review but cannot raise requests", async () => {
    as(ADMIN); serve(); mount(<Routes><Route path="/bill-requests" element={<BillRequestsPage />} /></Routes>, "/bill-requests");
    await screen.findByRole("link", { name: "BRQ-1" }); expect(screen.queryByRole("link", { name: /New bill request/ })).toBeNull();
  });
});
