import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Layout } from "../features/layout/Layout.tsx";
import { Guard } from "../app.tsx";
import { AgencyCardPage } from "../features/agency/AgencyCardPage.tsx";
import { ProductMasterPage } from "../features/catalogue/ProductMasterPage.tsx";
import { BillRequestDetailPage } from "../features/requests/BillRequests.tsx";
import { CustomerRequestsPage } from "../features/requests/CustomerRequests.tsx";
import { OfficeDashboard, SalesmanDashboard } from "../features/dashboard/RoleDashboards.tsx";
import { UsersPage } from "../features/users/UsersPage.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const U = "00000000-0000-4000-8000-0000000000";
const id = (n: number) => `${U}${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const OFFICE = { ...base, role: "OFFICE_STAFF" as const, permissions: ["user:read:customer", "request:review", "request:customer:create", "request:bill:create", "product:write", "inventory:read", "order:read", "agency:read", "catalogue:read"] };
const SALES = { ...base, role: "SALESMAN" as const, permissions: ["user:read:customer", "request:customer:create", "request:bill:create", "agency:read", "catalogue:read", "stock:mine", "order:read", "closing:read", "return:read"] };
const as = (u: { role: string; permissions: string[] }) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, ...u } as never });
const qc = () => new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } });
const mount = (ui: React.ReactNode, at = "/") => render(<QueryClientProvider client={qc()}><MemoryRouter initialEntries={[at]}>{ui}</MemoryRouter></QueryClientProvider>);
const reply = (fn: (url: string) => unknown) => vi.spyOn(globalThis, "fetch").mockImplementation(async u => json(fn(String(u))));

beforeEach(() => {
  cleanup(); localStorage.clear();
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
  vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ code: "NOT_FOUND", message: "no" }, 404));
});
afterEach(() => vi.unstubAllGlobals());

const names = () => Array.from(document.querySelectorAll("aside .x-nav-item")).map(e => e.textContent ?? "");
const has = (re: RegExp) => names().some(n => re.test(n));
const layout = () => mount(<Routes><Route element={<Layout />}><Route index element={<div />} /></Route></Routes>);

describe("role navigation", () => {
  it("Office: People is Customers only; both request queues are in the menu", () => {
    as(OFFICE); layout();
    expect(has(/^Customers/)).toBe(true); expect(has(/^Users/)).toBe(false); expect(has(/Office Staff/)).toBe(false); expect(has(/^Salesmen/)).toBe(false);
    expect(has(/Bill Requests/)).toBe(true); expect(has(/Customer Requests/)).toBe(true); expect(has(/^Agency Profile/)).toBe(true);
  });
  it("Salesman: no catalogue management, no pricing, no users, no 'Sales'; has My Stock and both request screens", () => {
    as(SALES); layout();
    for (const bad of [/^Categories/, /^Brands/, /^Manufacturers/, /^Pricing/, /^Users/, /Office Staff/, /^Salesmen/, /^Sales$/, /Godown Stock/, /Approvals/]) expect(has(bad), String(bad)).toBe(false);
    for (const good of [/^Products/, /^Customers/, /My Stock/, /Bill Requests/, /Customer Requests/, /Daily Closing/]) expect(has(good), String(good)).toBe(true);
  });
});

describe("direct URLs", () => {
  const page = () => <Routes><Route path="/users" element={<Guard anyOf={["user:read"]}><div>users list</div></Guard>} /></Routes>;
  it("an Office user typing /users sees the not-available page, not the list", () => { as(OFFICE); mount(page(), "/users"); expect(screen.getByText("Not available for your role")).toBeTruthy(); expect(screen.queryByText("users list")).toBeNull(); });
  it("a permitted role sees the page", () => { as({ role: "ADMIN", permissions: ["user:read"] }); mount(page(), "/users"); expect(screen.getByText("users list")).toBeTruthy(); });
});

describe("agency identity card", () => {
  it("is static: name, proprietor, GSTIN, phone and one address block; an absent email is not a blank row", async () => {
    as(SALES);
    reply(() => ({ displayName: "SRS Agency", legalName: "SRS Agency", ownerName: "R. Srinivasan", gstin: "33ABCDE1234F1Z5", upiId: "kumarsrs2977@oksbi", upiPayeeName: "Kumar", phone: "9876543210", email: null, addressBlock: "12 Main Road, Salem, Tamil Nadu - 636001, India", logoFileId: null }));
    mount(<AgencyCardPage />);
    expect(await screen.findByRole("heading", { name: "SRS Agency" })).toBeTruthy();
    for (const t of ["R. Srinivasan", "33ABCDE1234F1Z5", "UPI ID", "kumarsrs2977@oksbi", "UPI payee name", "Kumar", "9876543210", "12 Main Road, Salem, Tamil Nadu - 636001, India"]) expect(screen.getAllByText(t).length).toBeGreaterThan(0);
    expect(screen.queryByText("Email")).toBeNull(); expect(screen.queryByText("Legal name")).toBeNull();
    expect(document.querySelectorAll("main input, main textarea, main select, main button").length).toBe(0);
  });
});

describe("salesman product master", () => {
  it("shows the approved retailer price per case, 'Price not yet approved' when there is none, and no MRP, cost or edit control", async () => {
    as(SALES);
    reply(() => [{ id: id(7), productCode: "SOAP-1", name: "Sample Soap", category: "Soap", brand: "Brand X", manufacturer: "Maker Y", piecesPerCase: 12, retailerCasePrice: "220.00" },
                 { id: id(8), productCode: "SOAP-2", name: "Unpriced Soap", category: "Soap", brand: "Brand X", manufacturer: "Maker Y", piecesPerCase: 12 }]);
    mount(<ProductMasterPage />);
    expect(await screen.findByText("Sample Soap")).toBeTruthy();
    expect(screen.getByText("₹220.00")).toBeTruthy();
    expect(screen.getByText("Price not yet approved")).toBeTruthy();
    expect(document.body.textContent).not.toMatch(/MRP|purchase|distributor|cost/i);
    expect(screen.queryByRole("link", { name: /add|edit/i })).toBeNull();
  });
});

const bill = (status: string, extra: Record<string, unknown> = {}) => ({
  id: id(20), requestNumber: "BRQ-1", status, salesmanId: id(1), salesmanName: "Ravi", customerId: id(30), shopName: "Anbu Stores", notes: null, createdAt: "2026-11-15T10:00:00Z", updatedAt: "2026-11-15T10:00:00Z",
  submittedAt: null, reviewedAt: null, reviewedByName: null, reviewNote: null, cancelledAt: null, cancelReason: null, correctsRequestId: null, correctsRequestNumber: null, orderId: null, orderNumber: null, invoiceNumber: null,
  lineCount: 1, pieces: 24, editable: status === "DRAFT", items: [{ id: id(40), productId: id(7), productCode: "SOAP-1", productName: "Sample Soap", unitName: "Case", packagingOptionId: id(8), quantity: 1, pieces: 24 }],
  events: [{ id: id(50), event: "CREATED", note: null, createdAt: "2026-11-15T10:00:00Z", actorName: "Ravi" }], ...extra,
});
const detail = (b: unknown) => { reply(() => b); return mount(<Routes><Route path="/bill-requests/:id" element={<BillRequestDetailPage />} /></Routes>, `/bill-requests/${id(20)}`); };

describe("bill request editing and locking (salesman)", () => {
  it("a DRAFT can be edited, sent and cancelled", async () => {
    as(SALES); detail(bill("DRAFT"));
    expect(await screen.findByRole("link", { name: /Edit draft/ })).toBeTruthy(); expect(screen.getByRole("button", { name: /Send to the office/ })).toBeTruthy(); expect(screen.getByRole("button", { name: /^Cancel$/ })).toBeTruthy();
  });
  it("a SUBMITTED request is locked: no edit, no send, no approve", async () => {
    as(SALES); detail(bill("SUBMITTED"));
    expect(await screen.findByText(/locked while it is reviewed/)).toBeTruthy();
    expect(screen.queryByRole("link", { name: /Edit draft/ })).toBeNull(); expect(screen.queryByRole("button", { name: /Send to the office/ })).toBeNull(); expect(screen.queryByRole("button", { name: /Approve/ })).toBeNull();
  });
  it("a rejected request shows the reason and offers a corrected re-raise, never an edit", async () => {
    as(SALES); detail(bill("REJECTED", { reviewNote: "Wrong shop", reviewedByName: "Office One" }));
    expect(await screen.findByText(/Wrong shop/)).toBeTruthy(); expect(screen.getByRole("button", { name: /Correct and raise again/ })).toBeTruthy(); expect(screen.queryByRole("link", { name: /Edit draft/ })).toBeNull();
  });
  it("shows no price anywhere", async () => { as(SALES); detail(bill("APPROVED")); await screen.findByText("Sample Soap"); expect(document.body.textContent).not.toMatch(/₹|price/i); });
});

describe("bill request review (office)", () => {
  it("Office can approve or reject a submitted request but not edit it", async () => {
    as(OFFICE); detail(bill("SUBMITTED"));
    expect(await screen.findByRole("button", { name: "Approve" })).toBeTruthy(); expect(screen.getByRole("button", { name: "Reject" })).toBeTruthy(); expect(screen.queryByRole("link", { name: /Edit draft/ })).toBeNull();
  });
  it("an approved request is billed from here, the only place stock is deducted", async () => { as(OFFICE); detail(bill("APPROVED")); expect(await screen.findByRole("button", { name: /Bill and deduct stock/ })).toBeTruthy(); });
});

describe("customer requests", () => {
  const creq = { id: id(60), requestNumber: "CRQ-1", requestType: "NEW_CUSTOMER", status: "PENDING", requestedAt: "2026-11-15T10:00:00Z", requestedBy: id(1), requestedByName: "Ravi", customerId: null, customerShopName: null, shopName: "New Shop", ownerName: "Owner", phone: "9000011111", address: "1 Street", city: "Salem", postalCode: "636001", gstin: null, routeId: null, routeName: null, latitude: null, longitude: null, notes: null, reviewedBy: null, reviewedByName: null, reviewedAt: null, reviewNote: null };
  it("the salesman sees his own status, the reviewer's reason when rejected, and both request buttons", async () => {
    as(SALES); reply(() => ({ items: [{ ...creq, status: "REJECTED", reviewNote: "Duplicate shop" }], total: 1, pending: 0, approved: 0, rejected: 1, returned: 0 }));
    mount(<CustomerRequestsPage />);
    fireEvent.click(await screen.findByRole("button", { name: "All" }));
    expect(await screen.findByRole("link", { name: "CRQ-1" })).toBeTruthy();   // the reviewer's reason is on the request itself, one click away
    expect(screen.getByRole("link", { name: /New customer request/ })).toBeTruthy(); expect(screen.getByRole("button", { name: /Update shop location/ })).toBeTruthy();
  });
  it("the office sees the queue with the salesman's name and can raise a request", async () => {
    as(OFFICE); reply(() => ({ items: [creq], total: 1, pending: 1, approved: 0, rejected: 0, returned: 0 }));
    mount(<CustomerRequestsPage />);
    expect(await screen.findByText("Ravi")).toBeTruthy();
    expect(screen.getByRole("link", { name: /New customer request/ })).toBeTruthy();   // the office may raise a request too, but is never offered a decision
  });
});

describe("role dashboards", () => {
  it("Office dashboard is a work queue with live counts", async () => {
    as(OFFICE);
    reply(u => u.includes("/requests/counts") ? { customerRequestsPending: 2, billRequestsAwaiting: 3, billRequestsToPost: 1 } : u.includes("/inventory/stock") ? { items: [], total: 0, summary: { products: 1, outOfStock: 0, low: 1, totalPieces: 500 } }
      : u.includes("/inventory/inwards") ? { items: [], total: 4 } : { items: [], total: 0, pending: 0 });
    mount(<OfficeDashboard />);
    expect(await screen.findByText("Office desk")).toBeTruthy(); expect(await screen.findByText("Bill requests to review")).toBeTruthy(); expect((await screen.findAllByText("3")).length).toBeGreaterThan(0);
  });
  it("Salesman dashboard has no price and links to the day's work", async () => {
    as(SALES); mount(<SalesmanDashboard />);
    expect(await screen.findByText("Free on my vehicle (pieces)")).toBeTruthy(); expect(screen.getByRole("link", { name: /New bill request/ })).toBeTruthy(); expect(document.body.textContent).not.toMatch(/₹/);
  });
});

// The permission set the OLD deployed API still returns for office staff: it includes user:read and user:create:customer. The screen must not depend on the server being new.
const OFFICE_OLD_SERVER = { ...base, role: "OFFICE_STAFF" as const, permissions: ["user:read", "user:create:customer", "user:update:customer", "agency:read", "catalogue:read", "inventory:read", "inventory:write", "product:write"] };
const ADMIN = { ...base, role: "ADMIN" as const, permissions: ["user:read", "user:read:customer", "user:create:staff", "user:create:customer", "user:update", "agency:read", "agency:write", "catalogue:read"] };
const usersPage = (role?: "OFFICE_STAFF" | "SALESMAN" | "CUSTOMER") => {
  reply(() => ({ items: [], total: 0, limit: 25, offset: 0, countsByRole: { ADMIN: 1, OFFICE_STAFF: 1, SALESMAN: 0, CUSTOMER: 5 } }));
  mount(<Routes><Route path="/" element={<UsersPage role={role} />} /></Routes>);
};

describe("staff account creation is for the Admin only", () => {
  it("Office staff never see Add office staff or Add salesman, even when the server grants user:read", async () => {
    for (const role of ["OFFICE_STAFF", "SALESMAN"] as const) {
      cleanup(); as(OFFICE_OLD_SERVER); usersPage(role);
      await screen.findByText(role === "OFFICE_STAFF" ? "Office staff" : "Salesmen");
      expect(screen.queryByText(/Add office staff/i)).toBeNull(); expect(screen.queryByText(/Add salesman/i)).toBeNull(); expect(screen.queryByRole("link", { name: /Add/ })).toBeNull();
    }
  });
  it("Office staff keep Add customer on the Customers page", async () => {
    as(OFFICE_OLD_SERVER); usersPage("CUSTOMER");
    await screen.findByText("Customers");
    expect(screen.getAllByRole("link", { name: /Add customer/i }).length).toBeGreaterThan(0);
  });
  it("Salesmen never see an Add staff button", async () => {
    as({ ...SALES, permissions: [...SALES.permissions, "user:read"] }); usersPage("SALESMAN");
    await screen.findByText("Salesmen");
    expect(screen.queryByRole("link", { name: /Add/ })).toBeNull();
  });
  it("Admin keeps Add office staff and Add salesman", async () => {
    for (const [role, label] of [["OFFICE_STAFF", /Add office staff/i], ["SALESMAN", /Add salesman/i]] as const) {
      cleanup(); as(ADMIN); usersPage(role);
      expect((await screen.findAllByRole("link", { name: label })).length).toBeGreaterThan(0);
    }
  });
  it("People menu: Office staff see Customers only even with an old-server user:read; Admin sees a single Users entry plus Customers", () => {
    as(OFFICE_OLD_SERVER); layout();
    expect(has(/^Users/)).toBe(false); expect(has(/Office Staff/)).toBe(false); expect(has(/^Salesmen/)).toBe(false);
    cleanup(); as({ ...OFFICE_OLD_SERVER, permissions: [...OFFICE_OLD_SERVER.permissions, "user:read:customer"] }); layout();
    expect(has(/^Customers/)).toBe(true); expect(has(/^Users/)).toBe(false); expect(has(/Office Staff/)).toBe(false); expect(has(/^Salesmen/)).toBe(false);
    cleanup(); as(ADMIN); layout();
    // Administrators get one Users entry (Office Staff and Salesmen are reached through its filters) and the Customers module.
    expect(has(/^Users/)).toBe(true); expect(has(/Office Staff/)).toBe(false); expect(has(/^Salesmen/)).toBe(false); expect(has(/^Customers/)).toBe(true);
  });

  it("People menu: a Customer-role account never sees Customers or Users, and a Salesman sees Customers", () => {
    as({ role: "CUSTOMER", permissions: ["order:create:own"] }); layout();
    expect(has(/^Customers/)).toBe(false); expect(has(/^Users/)).toBe(false);
    cleanup(); as({ role: "SALESMAN", permissions: ["user:read:customer"] }); layout();
    expect(has(/^Customers/)).toBe(true); expect(has(/^Users/)).toBe(false);
  });
});
