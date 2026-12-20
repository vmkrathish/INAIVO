import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CustomersPage } from "../features/customers/CustomersPage.tsx";
import { CustomerDetailPage } from "../features/customers/CustomerDetailPage.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { ToastProvider } from "../components/ui.tsx";
import { dialHref } from "../features/customers/phone.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const R1 = id(900), R2 = id(901);
const row = (n: number, over: Record<string, unknown> = {}) => ({ id: id(n), customerCode: `CUS-${n}`, ownerName: `Owner ${n}`, shopName: `Shop ${n}`, phone: `90000000${n}`, city: "Salem", routeId: R1, routeName: "Route A", status: "ACTIVE", lastInvoiceDate: "2026-11-20", outstanding: "1420.00", creditBalance: "0.00", openInvoiceCount: 2, ...over });
const ROWS = [row(1), row(2, { routeId: R2, routeName: "Route B", outstanding: "0.00", creditBalance: "250.00", lastInvoiceDate: null }), row(3, { status: "INACTIVE", outstanding: "0.00" })];
const summary = { activeCustomers: 2, allCustomers: 3, totalOutstanding: "1420.00", totalCredit: "250.00", customersWithDues: 1 };
const DETAIL = { id: id(1), userId: id(71), customerCode: "CUS-1", ownerName: "Owner 1", shopName: "Shop 1", phone: "900000001", email: null, status: "ACTIVE", address: "1 Main Rd", city: "Salem", postalCode: "636001", state: "Tamil Nadu", gstin: null, routeId: R1, routeName: "Route A", creditLimit: "5000.00", latitude: "11.489236", longitude: "77.893045", fullName: "Owner 1", createdAt: "2026-01-01T00:00:00Z", updatedAt: "2026-02-01T00:00:00Z", createdByName: "Anita", updatedByName: null };
const FIN = { totalInvoiced: "3640.00", totalPaid: "2220.00", outstanding: "1420.00", issuedInvoiceCount: 3, outstandingInvoiceCount: 2, lastInvoiceDate: "2026-11-20", creditBalance: "0.00", creditLimit: "5000.00", creditLimitEnforced: false, awaitingVerification: "500.00", awaitingVerificationCount: 1, draftInvoiceCount: 1, draftInvoiceTotal: "300.00", definitions: { totalInvoiced: "Issued invoices only.", outstanding: "Invoice total minus confirmed payments." } };
const inv = (n: number, over: Record<string, unknown> = {}) => ({ id: id(100 + n), invoiceNumber: `INV-${n}`, invoiceDate: "2026-11-10", status: "ISSUED", productCount: 3, grandTotal: "1000.00", amountReceived: "400.00", balance: "600.00", paymentStatus: "PART_PAID", ...over });
const SALES = { id: id(98), fullName: "Sana", email: null, phone: "9000000098", role: "SALESMAN" as const, mustChangePassword: false, permissions: ["user:read:customer"] };
const ADMIN = { id: id(99), fullName: "Root", email: null, phone: "9000000099", role: "ADMIN" as const, mustChangePassword: false, permissions: ["user:read:customer", "user:update:customer", "user:update"] };
const OFFICE = { ...ADMIN, role: "OFFICE_STAFF" as const, fullName: "Omar" };
const urls: string[] = [];
let listStatus = 200, listRows = ROWS, detailStatus = 200, listCode = "HTTP_ERROR", detailCode = "NOT_FOUND";

function serve() {
  urls.length = 0; listStatus = 200; listRows = ROWS; detailStatus = 200; listCode = "HTTP_ERROR"; detailCode = "NOT_FOUND";
  vi.spyOn(globalThis, "fetch").mockImplementation(async input => {
    const url = String(input); urls.push(url);
    const u = new URL(url, "http://x"), p = u.pathname.replace(/^\/api(\/v1)?/, ""), q = u.searchParams;
    if (p === "/routes") return json([{ id: R1, name: "Route A" }, { id: R2, name: "Route B" }].map(r => ({ ...r, code: null, description: null, active: true, stopCount: 0, customerCount: 1, salesmanNames: [] })));
    if (p === "/customers") {
      if (listStatus !== 200) return json({ code: listCode, message: listStatus === 404 ? "Not Found" : "boom" }, listStatus);
      const rows = listRows.filter(r => (!q.get("routeId") || r.routeId === q.get("routeId")) && (!q.get("status") || r.status === q.get("status")) && (!q.get("search") || `${r.ownerName} ${r.shopName} ${r.phone}`.toLowerCase().includes(q.get("search")!.toLowerCase())));
      const sales = useAuth.getState().user?.role === "SALESMAN";
      return json({ items: rows.map(r => sales ? { ...r, outstanding: null, creditBalance: null, openInvoiceCount: null } : r), total: rows.length, limit: 25, offset: 0, summary: sales ? { ...summary, totalOutstanding: null, totalCredit: null, customersWithDues: null } : summary });
    }
    if (p === `/customers/${id(1)}`) return detailStatus === 200 ? json(DETAIL) : json({ code: detailCode, message: detailCode === "NOT_FOUND" ? "Customer not found" : "Not Found" }, detailStatus);
    if (p.endsWith("/financial-summary")) return json(FIN);
    if (p.endsWith("/invoices")) {
      const rows = q.get("outstanding") ? [inv(1), inv(2, { balance: "820.00" })] : [inv(1), inv(2, { status: "DRAFT", invoiceNumber: null }), inv(3)];
      const filtered = q.get("search") ? rows.filter(r => (r.invoiceNumber ?? "").includes(q.get("search")!)) : rows;
      const sales = useAuth.getState().user?.role === "SALESMAN";
      return json({ items: filtered.map(r => sales ? { id: r.id, invoiceNumber: r.invoiceNumber, invoiceDate: r.invoiceDate, status: r.status, productCount: r.productCount } : r), total: filtered.length, limit: 10, offset: 0, totals: sales ? null : { issuedInvoiced: "3640.00", issuedReceived: "2220.00", issuedOutstanding: "1420.00" } });
    }
    if (p.endsWith("/payments")) return json({ items: [{ id: id(200), paidOn: "2026-11-12T10:00:00Z", invoiceId: id(101), invoiceNumber: "INV-1", paymentMethod: "UPI", reference: "UTR123", amount: "400.00", status: "CONFIRMED", recordedBy: "Omar", verifiedAt: null }, { id: id(201), paidOn: "2026-11-13T10:00:00Z", invoiceId: null, invoiceNumber: null, paymentMethod: "CASH", reference: null, amount: "500.00", status: "PENDING", recordedBy: null, verifiedAt: null }], total: 2, limit: 10, offset: 0, totals: { confirmed: "400.00", pending: "500.00", rejectedOrReversedCount: 1 } });
    if (p.endsWith("/orders")) return json({ items: [{ id: id(300), orderNumber: "ORD-7", orderDate: "2026-11-01", status: "CONFIRMED", grandTotal: "900.00", productCount: 2, products: "Bisleri 1L, Cola", confirmationStatus: "CONFIRMED", fulfilmentStatus: "PARTIAL", orderedPieces: 10, fulfilledPieces: 4 }], total: 1, limit: 10, offset: 0 });
    if (p.endsWith("/activity")) return json({ items: [{ id: 1, action: "customer.update", area: "Customer", entityId: id(1), at: "2026-11-02T09:00:00Z", actor: "Anita", changedFields: ["phone", "route_id"] }], total: 1, limit: 10, offset: 0 });
    return json({ code: "NOT_FOUND", message: "no" }, 404);
  });
}
const client = () => new QueryClient({ defaultOptions: { queries: { retry: false } } });
const mountList = () => render(<QueryClientProvider client={client()}><ToastProvider><MemoryRouter initialEntries={["/customers"]}><Routes><Route path="/customers" element={<CustomersPage />} /><Route path="/customers/:id" element={<div>PROFILE PAGE</div>} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
const mountDetail = () => render(<QueryClientProvider client={client()}><ToastProvider><MemoryRouter initialEntries={[`/customers/${id(1)}`]}><Routes><Route path="/customers/:id" element={<CustomerDetailPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
const as = (u: object) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: u as never });
const last = (frag: string) => [...urls].reverse().find(u => u.includes(frag)) ?? "";

beforeEach(() => { cleanup(); localStorage.clear(); as(ADMIN); serve(); });
afterEach(() => vi.restoreAllMocks());

describe("Customers list", () => {
  it("shows the title, subtitle, the four summary cards and the real rows with rupee formatting", async () => {
    mountList();
    expect(screen.getByText("Customers")).toBeTruthy();
    expect(screen.getByText("Manage customer accounts, routes, outstanding balances and transaction history.")).toBeTruthy();
    const cards = await screen.findByTestId("customer-cards");
    for (const l of ["Total active customers", "Total outstanding balance", "Total customer credit", "Customers with outstanding dues"]) expect(within(cards).getByText(l)).toBeTruthy();
    await waitFor(() => expect(within(cards).getByText("₹1,420.00")).toBeTruthy()); expect(within(cards).getByText("₹250.00")).toBeTruthy();
    const table = await screen.findByTestId("customer-table");
    for (const h of ["Owner", "Phone", "Route", "Address", "Outstanding", "Credit balance", "Payment"]) expect(within(table).getAllByText(h).length).toBeGreaterThan(0);
    for (const t of ["CUS-1", "Owner 1", "900000001", "Salem"]) expect(within(table).getAllByText(t).length).toBeGreaterThan(0);
    expect(within(table).getAllByText("Due").length).toBeGreaterThan(0);        // red is never the only signal
    expect(within(table).getByText("Credit")).toBeTruthy();
    expect(within(table).getByText("No invoice yet")).toBeTruthy();
  });

  it("shows each customer as a card (not a table) and does not reuse the Customer dashboard's page-level class", async () => {
    mountList();
    const list = await screen.findByTestId("customer-table");
    expect(list.classList.contains("x-cust")).toBe(false);
    expect(list.querySelector("table")).toBeNull();
    expect(within(list).getAllByTestId("customer-card").length).toBeGreaterThan(0);
  });

  it("gives every card an initial avatar, the ID under the name, and a clear fallback for missing values", async () => {
    listRows = [row(1, { shopName: "  afshi Stores", address: "Anaikapalayam", ownerName: "-", routeName: null }), row(2, { shopName: "Indian Bakes (IBEE)", address: null, city: null, outstanding: "0.00" }), row(3, { shopName: "", ownerName: "" })];
    mountList();
    const cards = await screen.findAllByTestId("customer-card");
    expect(cards.length).toBe(3);
    expect(cards[0].querySelector(".x-avatar")!.textContent).toBe("A");
    expect(cards[1].querySelector(".x-avatar")!.textContent).toBe("I");
    expect(cards[2].querySelector(".x-avatar svg")).toBeTruthy();                          // no name: neutral icon, never a blank or "undefined"
    expect(within(cards[2]).getByText("Unnamed customer")).toBeTruthy();
    expect(within(cards[0]).getByText("Anaikapalayam, Salem")).toBeTruthy();                // address and city, not the route
    expect(within(cards[0]).getByText("No route")).toBeTruthy();
    expect(within(cards[0]).getAllByText("Not recorded").length).toBe(1);                   // a placeholder dash owner
    expect(within(cards[1]).queryAllByText("Salem").length).toBe(0); expect(within(cards[1]).getAllByText("Not recorded").length).toBe(1);   // no invented address
    expect(cards[0].querySelector(".x-avatar")!.className).toContain("tone-1");             // the colour comes from the initial (A = 65, 65 % 4 = 1), so it never changes between renders
    expect(cards[1].querySelector(".x-avatar")!.className).toContain("tone-1");             // I = 73, 73 % 4 = 1
  });

  it("marks only a customer who owes money as due, and keeps a zero balance neutral", async () => {
    listRows = [row(1, { outstanding: "510.00" }), row(2, { outstanding: "0.00" })];
    mountList();
    const [owing, clear] = await screen.findAllByTestId("customer-card");
    expect(owing.querySelector(".x-cf.owed")).toBeTruthy(); expect(within(owing).getByText("Dues pending")).toBeTruthy(); expect(within(owing).getByText("Due")).toBeTruthy();
    expect(clear.querySelector(".x-cf.owed")).toBeNull(); expect(within(clear).queryByText("Due")).toBeNull();
  });

  it("asks for ACTIVE customers by default, and the filters combine into one request", async () => {
    mountList(); await screen.findByTestId("customer-table");
    expect(last("/customers?")).toContain("status=ACTIVE");
    await screen.findByRole("option", { name: "Route B" });
    fireEvent.change(screen.getByLabelText("Filter by route"), { target: { value: R2 } });
    await waitFor(() => expect(last("/customers?")).toContain(`routeId=${R2}`));
    fireEvent.click(screen.getByRole("button", { name: "Outstanding dues" }));
    await waitFor(() => expect(last("/customers?")).toMatch(/balance=outstanding/));
    expect(last("/customers?")).toContain(`routeId=${R2}`); expect(last("/customers?")).toContain("status=ACTIVE");
  });

  it("searches, shows an empty state with Clear filters, and clears back to the full list", async () => {
    mountList(); await screen.findByTestId("customer-table");
    fireEvent.change(screen.getByPlaceholderText(/Search name, shop, phone/), { target: { value: "zzz-nobody" } });
    expect(await screen.findByText("No customers match these filters")).toBeTruthy();
    fireEvent.click(screen.getAllByRole("button", { name: "Clear filters" })[0]);
    expect(await screen.findByTestId("customer-table")).toBeTruthy();
  });

  it("shows an error with Retry, then recovers", async () => {
    listStatus = 500; mountList();
    const retry = await screen.findByRole("button", { name: /retry|try again/i });
    listStatus = 200; fireEvent.click(retry);
    expect(await screen.findByTestId("customer-table")).toBeTruthy();
  });

  it("says the Customers service is missing, not just 'Not Found', when the server has no such route (the stale-API failure), and recovers on Retry", async () => {
    listStatus = 404; listCode = "HTTP_ERROR"; mountList();
    expect(await screen.findByText(/Customers service was not found on this server/)).toBeTruthy();
    expect(screen.getByText(/Restart the API/)).toBeTruthy(); expect(screen.queryByText("Not Found")).toBeNull();
    expect(screen.queryByTestId("customer-table")).toBeNull();                       // never a fake successful empty list
    expect(screen.queryByText(/No customers yet/)).toBeNull();
    expect(document.querySelectorAll('[data-testid="customer-cards"] .x-skel').length).toBe(0);   // no loading placeholder is left behind after a failure
    listStatus = 200; fireEvent.click(screen.getByRole("button", { name: /try again/i }));
    expect(await screen.findByTestId("customer-table")).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();                                  // the error is gone once the request succeeds
  });

  it("keeps a 403 apart from the missing-route message", async () => {
    listStatus = 403; listCode = "FORBIDDEN"; mountList();
    expect(await screen.findByText("You do not have access to Customers with this account.")).toBeTruthy();
    expect(screen.queryByText(/Customers service was not found/)).toBeNull();
  });

  it("keeps a server error apart from the missing-route message", async () => {
    listStatus = 500; listCode = "INTERNAL"; mountList();
    expect(await screen.findByText("boom")).toBeTruthy();                           // the server's own message, untouched
    expect(screen.queryByText(/Customers service was not found/)).toBeNull(); expect(screen.getByRole("button", { name: /try again/i })).toBeTruthy();
  });

  it("keeps a network failure apart from the missing-route message", async () => {
    (globalThis.fetch as unknown as ReturnType<typeof vi.fn>).mockImplementation(async () => { throw new TypeError("Failed to fetch"); });
    mountList();
    expect(await screen.findByText("Unable to connect", {}, { timeout: 4000 })).toBeTruthy(); expect(screen.queryByText(/Customers service was not found/)).toBeNull();
  });

  it("opens the profile when a row is clicked", async () => {
    mountList(); const t = await screen.findByTestId("customer-table");
    fireEvent.click(within(t).getByText("Shop 1"));
    expect(await screen.findByText("PROFILE PAGE")).toBeTruthy();
  });

  it("gives a salesman the list without balances, credit or money cards", async () => {
    as(SALES); mountList(); const t = await screen.findByTestId("customer-table");
    expect(within(t).queryByText("Outstanding")).toBeNull(); expect(within(t).queryByText("Credit balance")).toBeNull(); expect(within(t).queryByText("Payment")).toBeNull();
    expect(within(t).getAllByText("Phone").length).toBeGreaterThan(0);
    expect(screen.queryByText("Total outstanding balance")).toBeNull(); expect(screen.queryByRole("button", { name: "Outstanding dues" })).toBeNull();
    expect(screen.getByText("Total active customers")).toBeTruthy();
  });
});

describe("Customer profile", () => {
  it("shows the identity section, the financial overview with its definitions and the credit-limit limitation", async () => {
    mountDetail();
    const ident = await screen.findByTestId("customer-identity");
    for (const t of ["Shop 1", "CUS-1", "900000001", "Route A"]) expect(within(ident).getAllByText(new RegExp(t)).length).toBeGreaterThan(0);
    const fin = await screen.findByTestId("customer-financials");
    await waitFor(() => expect(within(fin).getByText("₹3,640.00")).toBeTruthy());
    expect(within(fin).getByText("₹2,220.00")).toBeTruthy(); expect(within(fin).getAllByText("₹1,420.00").length).toBeGreaterThan(0);
    expect(within(fin).getByText(/Not enforced by the workflow/)).toBeTruthy();
    expect(within(fin).queryByText(/^(credit used|remaining credit)$/i)).toBeNull();     // never invented
    expect(screen.getByTestId("customer-draft-note").textContent).toMatch(/1 draft invoice.*₹300\.00/);
    expect(within(fin).getByText("How these numbers are worked out")).toBeTruthy();
  });

  it("lists outstanding invoices separately from invoice history, with amounts and a payment-status word", async () => {
    mountDetail();
    const out = await screen.findByTestId("customer-outstanding");
    await waitFor(() => expect(within(out).getByText("INV-1")).toBeTruthy());
    expect(within(out).getByText("₹820.00")).toBeTruthy(); expect(within(out).getAllByText("Part paid").length).toBe(2);
    expect(last("outstanding=true")).toContain(`/customers/${id(1)}/invoices`);
  });

  it("filters invoice history by number, labels drafts as not issued, and links to the existing invoice page", async () => {
    mountDetail();
    const hist = await screen.findByTestId("customer-invoices");
    await waitFor(() => expect(within(hist).getByText("Draft (not issued)")).toBeTruthy());
    expect(within(hist).getAllByRole("link", { name: "View / PDF" })[0].getAttribute("href")).toBe(`/invoices/${id(101)}`);
    fireEvent.change(within(hist).getByPlaceholderText("Search invoice number"), { target: { value: "INV-3" } });
    await waitFor(() => expect(last("search=INV-3")).toContain("/invoices"));
    await waitFor(() => expect(within(hist).queryByText("INV-1")).toBeNull());
    expect(within(hist).getAllByText("INV-3").length).toBeGreaterThan(0);
  });

  it("filters invoice history to fully paid or unpaid invoices for staff", async () => {
    mountDetail();
    const hist = await screen.findByTestId("customer-invoices");
    const sel = await within(hist).findByLabelText("Filter by payment");
    fireEvent.change(sel, { target: { value: "paid" } });
    await waitFor(() => expect(last("paid=true")).toContain("/invoices"));
    expect(last("paid=true")).not.toContain("outstanding=true");
    fireEvent.change(sel, { target: { value: "unpaid" } });
    await waitFor(() => expect(last("outstanding=true")).toContain("/invoices"));
  });

  it("shows a read-only payment history that says Payments is paused and separates pending from verified", async () => {
    mountDetail(); fireEvent.click(await screen.findByRole("tab", { name: "Payment history" }));
    const pay = await screen.findByTestId("customer-payments");
    expect(within(pay).getByText(/Payments is paused/)).toBeTruthy();
    const tbl = await within(pay).findByRole("table"); expect(within(tbl).getByText("Verified")).toBeTruthy(); expect(within(tbl).getByText("Pending verification")).toBeTruthy();
    expect(within(pay).getByText(/verified ₹400\.00 · awaiting verification ₹500\.00/i)).toBeTruthy();
    expect(within(pay).queryByRole("button", { name: /record|add|edit|delete|reverse/i })).toBeNull();
  });

  it("shows order history with confirmation and fulfilment words, linked to the order page", async () => {
    mountDetail(); fireEvent.click(await screen.findByRole("tab", { name: "Order history" }));
    const o = await screen.findByTestId("customer-orders");
    expect((await within(o).findByRole("link", { name: "ORD-7" })).getAttribute("href")).toBe(`/orders/${id(300)}`);
    const body = within(within(o).getByRole("table")); expect(body.getAllByText("Confirmed").length).toBeGreaterThan(0); expect(body.getByText("Partly fulfilled")).toBeTruthy();
  });

  it("shows activity to an administrator as field names only", async () => {
    mountDetail(); fireEvent.click(await screen.findByRole("tab", { name: "Activity" }));
    const a = await screen.findByTestId("customer-activity");
    expect(await within(a).findByText(/changed phone, route id/)).toBeTruthy(); expect(within(a).getByText(/Anita/)).toBeTruthy();
  });

  it("offers Edit profile and Deactivate to staff who may edit, and deactivates through PATCH after confirmation", async () => {
    const patch = vi.fn(); const f = globalThis.fetch as unknown as ReturnType<typeof vi.fn>;
    const base = f.getMockImplementation()!; f.mockImplementation(async (i: RequestInfo | URL, init?: RequestInit) => { if (init?.method === "PATCH") { patch(String(i), init.body); return json({ ...DETAIL, status: "INACTIVE" }); } return base(i, init); });
    mountDetail();
    expect((await screen.findByRole("link", { name: /Edit profile/ })).getAttribute("href")).toBe(`/users/${id(71)}/edit?returnTo=/customers/${id(1)}`);   // Save and Cancel come back to the profile
    fireEvent.click(screen.getByRole("button", { name: "Deactivate" }));
    await screen.findByText(/signed out and cannot place orders/);
    fireEvent.click(screen.getAllByRole("button", { name: "Deactivate" }).at(-1)!);
    await waitFor(() => expect(patch).toHaveBeenCalled());
    expect(patch.mock.calls[0][0]).toContain(`/customers/${id(1)}`); expect(JSON.parse(patch.mock.calls[0][1])).toEqual({ status: "INACTIVE" });
  });

  it("gives office staff the money sections but no activity tab", async () => {
    as(OFFICE); mountDetail(); await screen.findByTestId("customer-financials");
    expect(screen.getByRole("tab", { name: "Payment history" })).toBeTruthy(); expect(screen.queryByRole("tab", { name: "Activity" })).toBeNull();
  });

  it("hides every money section from a salesman and tolerates invoice rows without amounts", async () => {
    as(SALES); mountDetail();
    const hist = await screen.findByTestId("customer-invoices");
    await waitFor(() => expect(within(hist).getByText("INV-1")).toBeTruthy());
    expect(screen.queryByTestId("customer-financials")).toBeNull(); expect(screen.queryByTestId("customer-outstanding")).toBeNull();
    expect(screen.queryByRole("tab", { name: "Payment history" })).toBeNull(); expect(screen.queryByRole("tab", { name: "Activity" })).toBeNull();
    expect(within(hist).queryByText("Invoice amount")).toBeNull();
    expect(screen.queryByRole("link", { name: /Edit profile/ })).toBeNull();           // salesmen cannot edit
    expect(urls.some(u => u.includes("/financial-summary") || u.includes("/payments") || u.includes("/activity"))).toBe(false);
  });

  it("tells a missing ROUTE on the server apart from a missing customer on the profile page", async () => {
    detailStatus = 404; detailCode = "HTTP_ERROR"; mountDetail();
    expect(await screen.findByText(/Customers service was not found on this server/)).toBeTruthy();
    expect(screen.queryByText(/not on a route you can see/)).toBeNull();
  });

  it("explains a missing or out-of-route customer instead of showing a blank page", async () => {
    detailStatus = 404; mountDetail();
    expect(await screen.findByText(/not found, or is not on a route you can see/)).toBeTruthy();
  });
});

describe("Customers list: payment state", () => {
  it("shows dues / credit for each customer to staff, and nothing for a salesman", async () => {
    mountList();
    await screen.findByText("Shop 1");
    expect(screen.getAllByText("Payment").length).toBeGreaterThan(0);
    expect(screen.getByText("Dues pending")).toBeTruthy();
    expect(screen.getByText("In credit")).toBeTruthy();
    cleanup(); as(SALES); mountList();
    await screen.findByText("Shop 1");
    expect(screen.queryByText("Dues pending")).toBeNull();
    expect(screen.queryByText("Payment")).toBeNull();
  });
});

describe("Customer details redesign", () => {
  /** Serve the same customer with some fields replaced. */
  const withDetail = (over: Record<string, unknown>) => {
    const f = globalThis.fetch as unknown as ReturnType<typeof vi.fn>, base = f.getMockImplementation()!;
    f.mockImplementation(async (i: RequestInfo | URL, init?: RequestInit) => new URL(String(i), "http://x").pathname.endsWith(`/customers/${id(1)}`) && !init?.method ? json({ ...DETAIL, ...over }) : base(i, init));
  };

  it("builds a tel: link only from a dialable number", () => {
    expect(dialHref("900000001")).toBe("tel:900000001");
    expect(dialHref(" +91 98765-43210 ")).toBe("tel:+919876543210");
    expect(dialHref("(044) 2345 6789")).toBe("tel:04423456789");
    for (const bad of [null, undefined, "", "   ", "-", "12345", "call me", "9876543210 ext 5", "tel:123456789", "javascript:alert(1)", "1234567890123456", "98765+43210"]) expect(dialHref(bad as never)).toBeNull();
  });

  it("shows the profile header: initial, name, ID, status, owner and address tiles, and the existing actions", async () => {
    mountDetail();
    const h = await screen.findByTestId("customer-header");
    expect(within(h).getByRole("heading", { level: 1 }).textContent).toBe("Shop 1");
    expect(within(h).getByText("S")).toBeTruthy(); expect(within(h).getByText("CUS-1")).toBeTruthy(); expect(within(h).getByText("Active")).toBeTruthy();
    expect(within(h).getByText("Owner")).toBeTruthy(); expect(within(h).getByText("Owner 1")).toBeTruthy(); expect(within(h).getByText("Address")).toBeTruthy();
    expect(within(h).getByText("1 Main Rd, Salem, Tamil Nadu, 636001")).toBeTruthy();
    expect(within(h).getByRole("link", { name: /Edit profile/ })).toBeTruthy(); expect(within(h).getByRole("button", { name: "Deactivate" })).toBeTruthy();
  });

  it("groups every identity field into labelled tiles", async () => {
    mountDetail(); const ident = await screen.findByTestId("customer-identity");
    for (const g of ["Basic identity", "Contact details", "Location", "Record information"]) expect(within(ident).getByLabelText(g)).toBeTruthy();
    for (const l of ["Customer name", "Shop / business", "Customer ID", "Account status", "Phone", "Email", "Address", "Assigned route", "Created", "Last updated"]) expect(within(ident).getByText(l)).toBeTruthy();
    expect(within(ident).getByText("Not available")).toBeTruthy();                      // email is empty in this record
  });

  it("links the phone to the right customer's number, with a Call label, and never to another field", async () => {
    mountDetail(); const a = await screen.findByTestId("customer-phone-link");
    expect(a.getAttribute("href")).toBe("tel:900000001"); expect(a.getAttribute("aria-label")).toBe("Call 900000001"); expect(a.textContent).toBe("900000001");
    expect(document.querySelectorAll('a[href^="tel:"]').length).toBe(1);
    expect(a.getAttribute("href")).not.toContain("CUS-1"); expect(a.getAttribute("href")).not.toContain("Route");
  });

  it("keeps a number that cannot be dialled as plain text, and shows 'Not recorded' for a missing one, with no tel: link", async () => {
    withDetail({ phone: "call after 5" }); mountDetail();
    expect(await screen.findByTestId("customer-phone-text")).toBeTruthy(); expect(document.querySelector('a[href^="tel:"]')).toBeNull();
    cleanup(); serve(); withDetail({ phone: "" }); mountDetail();
    const ident = await screen.findByTestId("customer-identity"); await waitFor(() => expect(within(ident).getAllByText("Not recorded").length).toBeGreaterThan(0));
    expect(document.querySelector('a[href^="tel:"]')).toBeNull();
  });

  it("shows a long address in full and falls back safely when owner and address are missing", async () => {
    const long = "No. 14/2B, Opposite Government Higher Secondary School, Salem Main Road, Near Old Bus Stand, Sankagiri Taluk";
    withDetail({ address: long }); mountDetail();
    const ident = await screen.findByTestId("customer-identity"); expect(within(ident).getByText(new RegExp(long.replace(/[./]/g, "\\$&")))).toBeTruthy();
  });

  it("falls back safely when owner, address and route are missing", async () => {
    withDetail({ ownerName: "-", address: "-", city: "", state: null, postalCode: "", routeName: null }); mountDetail();
    const h = await screen.findByTestId("customer-header"); expect(within(h).getByText("Owner not recorded")).toBeTruthy(); expect(within(h).getByText("Not recorded")).toBeTruthy();
    expect(within(await screen.findByTestId("customer-identity")).getByText("No route")).toBeTruthy();
  });

  it("lays the six financial metrics out in one responsive grid with their values and hints", async () => {
    mountDetail(); const fin = await screen.findByTestId("customer-financials");
    await waitFor(() => expect(within(fin).getByText("₹3,640.00")).toBeTruthy());
    const grid = fin.querySelector(".x-fin-grid")!; expect(grid).toBeTruthy(); expect(grid.querySelectorAll(".x-stat").length).toBe(6);
    for (const l of ["Total invoiced", "Total amount paid", "Outstanding balance", "Credit balance", "Credit limit (configured)", "Awaiting verification"]) expect(within(fin).getByText(l)).toBeTruthy();
    expect(within(fin).getByText("3 issued invoices")).toBeTruthy(); expect(within(fin).getByText("Confirmed payments received")).toBeTruthy();
  });

  it("gives a salesman the header and identity but no financial overview", async () => {
    as(SALES); mountDetail(); await screen.findByTestId("customer-header");
    expect(screen.queryByTestId("customer-financials")).toBeNull(); expect(screen.queryByRole("link", { name: /Edit profile/ })).toBeNull();
    expect((await screen.findByTestId("customer-phone-link")).getAttribute("href")).toBe("tel:900000001");
  });
});

describe("Customers for office staff and salesmen (no route limit)", () => {
  it.each([["SALESMAN", SALES], ["OFFICE_STAFF", OFFICE]])("%s sees the customers of every route and can search by shop, owner and phone", async (_r, who) => {
    as(who); mountList(); const t = await screen.findByTestId("customer-table");
    expect(within(t).getAllByText("Shop 1").length).toBeGreaterThan(0); expect(within(t).getAllByText("Shop 2").length).toBeGreaterThan(0);
    expect(within(t).getAllByText("Route A").length).toBeGreaterThan(0); expect(within(t).getAllByText("Route B").length).toBeGreaterThan(0);
    const box = screen.getByPlaceholderText(/Search name, shop, phone/);
    for (const [term, shown, hidden] of [["Shop 2", "Shop 2", "Shop 1"], ["Owner 1", "Shop 1", "Shop 2"], ["900000002", "Shop 2", "Shop 1"]] as const) {
      fireEvent.change(box, { target: { value: term } });
      await waitFor(() => expect(within(screen.getByTestId("customer-table")).queryAllByText(hidden).length).toBe(0));
      expect(within(screen.getByTestId("customer-table")).getAllByText(shown).length).toBeGreaterThan(0);
    }
    expect(screen.queryByRole("button", { name: /Add customer|Deactivate/ })).toBeNull();
  });
});

describe("Customers list: Route filter", () => {
  const routeJson = (r: { id: string; name: string; active?: boolean }) => ({ ...r, active: r.active ?? true, code: null, description: null, stopCount: 0, customerCount: 1, salesmanNames: [] });
  const withRoutes = (handler: (n: number) => Response | Promise<Response>) => {
    const f = globalThis.fetch as unknown as ReturnType<typeof vi.fn>, base = f.getMockImplementation()!; let n = 0;
    f.mockImplementation(async (i: RequestInfo | URL, init?: RequestInit) => new URL(String(i), "http://x").pathname.replace(/^\/api(\/v1)?/, "") === "/routes" ? handler(++n) : base(i, init));
    return () => n;
  };
  const options = () => within(screen.getByLabelText("Filter by route")).getAllByRole("option").map(o => o.textContent);

  it("offers All routes, No route assigned and the real active route names, never an inactive route", async () => {
    withRoutes(() => json([routeJson({ id: R1, name: "Route A" }), routeJson({ id: R2, name: "Route B" }), routeJson({ id: id(9), name: "Closed Route", active: false })]));
    mountList(); await screen.findByRole("option", { name: "Route B" });
    expect(options()).toEqual(["All routes", "No route assigned", "Route A", "Route B"]);
  });

  it("selecting a route asks for that route id and shows only its customers; All routes restores the full list", async () => {
    mountList(); await screen.findByRole("option", { name: "Route B" });
    expect(await screen.findByText("Shop 1")).toBeTruthy(); expect(screen.getByText("Shop 2")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Filter by route"), { target: { value: R2 } });
    await waitFor(() => expect(last("/customers?")).toContain(`routeId=${R2}`));
    await waitFor(() => expect(screen.queryByText("Shop 1")).toBeNull());
    expect(screen.getByText("Shop 2")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Filter by route"), { target: { value: "" } });
    await waitFor(() => expect(last("/customers?")).not.toContain("routeId"));
    expect(await screen.findByText("Shop 1")).toBeTruthy(); expect(screen.getByText("Shop 2")).toBeTruthy();
  });

  it("No route assigned asks for routeId=none, together with the search, status and balance filters", async () => {
    mountList(); await screen.findByRole("option", { name: "Route B" });
    fireEvent.change(screen.getByLabelText("Filter by route"), { target: { value: "none" } });
    await waitFor(() => expect(last("/customers?")).toContain("routeId=none"));
    fireEvent.change(screen.getByPlaceholderText(/Search name, shop, phone/), { target: { value: "shop" } });
    await waitFor(() => expect(last("/customers?")).toContain("search=shop"));   // the search box is debounced
    fireEvent.click(screen.getByRole("button", { name: "Zero balance" }));
    await waitFor(() => expect(last("/customers?")).toMatch(/balance=zero/));
    const l = last("/customers?"); expect(l).toContain("routeId=none"); expect(l).toContain("search=shop"); expect(l).toContain("status=ACTIVE");
  });

  it("a salesman is not offered No route assigned", async () => {
    cleanup(); as(SALES); mountList(); await screen.findByRole("option", { name: "Route B" });
    expect(options()).toEqual(["All routes", "Route A", "Route B"]);
  });

  it("a failed routes request says so and can be retried, instead of silently leaving only two options", async () => {
    const calls = withRoutes(n => n === 1 ? json({ code: "BOOM", message: "boom" }, 500) : json([routeJson({ id: R1, name: "Route A" }), routeJson({ id: R2, name: "Route B" })]));
    mountList();
    const retry = await screen.findByRole("option", { name: /Couldn.t load routes/ });
    expect(options()).toEqual(["All routes", "No route assigned", expect.stringContaining("load routes")]);
    fireEvent.change(screen.getByLabelText("Filter by route"), { target: { value: (retry as HTMLOptionElement).value } });
    await screen.findByRole("option", { name: "Route B" });
    expect(calls()).toBe(2); expect(last("/customers?")).not.toContain("routeId");   // choosing "retry" never becomes a filter
    expect(options()).toEqual(["All routes", "No route assigned", "Route A", "Route B"]);
  });

  it("no routes at all reads 'No routes available' and is not a filter", async () => {
    withRoutes(() => json([]));
    mountList(); const info = await screen.findByRole("option", { name: "No routes available" });
    fireEvent.change(screen.getByLabelText("Filter by route"), { target: { value: (info as HTMLOptionElement).value } });
    await new Promise(r => setTimeout(r, 50));
    expect(last("/customers?")).not.toContain("routeId");
  });
});
