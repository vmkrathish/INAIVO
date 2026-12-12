import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ProductFormPage, PENDING_MESSAGE } from "../features/catalogue/ProductFormPage.tsx";
import { ApprovalsPage } from "../features/approvals/ApprovalsPage.tsx";
import { DashboardPage } from "../features/dashboard/DashboardPage.tsx";
import { OfficeDashboard } from "../features/dashboard/RoleDashboards.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const uid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const product = (over: Record<string, unknown> = {}) => ({
  id: uid(1), productCode: "BIS-2L", name: "Bisleri 2L", description: null, barcode: null, status: "APPROVED", categoryId: uid(30), category: "Soft Drinks", brandId: uid(10), brand: "Bovonto",
  manufacturerId: uid(20), manufacturer: "Kali", imageFileId: null, piecesPerCase: 9, pieceMrp: "30.00", caseMrp: "270.00", retailerCasePrice: "220.00",
  priceEffectiveFrom: null, hsnCode: null, taxRate: "0.00", packaging: { piecesPerCase: 9, halfCasePieces: null, quarterCasePieces: null }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null, ...over,
});
const asRole = (role: string, perms: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: uid(2), fullName: "Test User", email: null, phone: "9865882977", role, permissions: perms, mustChangePassword: false } as never });
const wrap = (el: React.ReactNode, path = "/") => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[path]}>{el}</MemoryRouter></ToastProvider></QueryClientProvider>);

beforeEach(() => cleanup());
afterEach(() => vi.restoreAllMocks());

describe("office staff editing an approved product", () => {
  const mountForm = () => {
    const calls: Array<{ url: string; method: string; body?: string }> = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const url = String(input), method = init?.method ?? "GET";
      calls.push({ url, method, body: init?.body as string | undefined });
      if (url.includes("/masters/brands")) return json([{ id: uid(10), name: "Bovonto", active: true, description: null, manufacturerId: uid(20), manufacturer: "Kali", categoryId: uid(30), category: "Soft Drinks", productCount: 0 }]);
      if (url.includes("/masters/")) return json([]);
      if (url.endsWith("/packaging")) return json({ ...product(), updateOutcome: { applied: [], pending: ["packaging"], requestId: uid(9), message: PENDING_MESSAGE } }, 202);
      if (method === "PATCH") return json({ ...product({ name: "Bisleri 2 Litre" }), updateOutcome: { applied: ["name"], pending: [], requestId: null, message: null } });
      return json(product());
    });
    wrap(<Routes><Route path="/products/:id/edit" element={<ProductFormPage />} /></Routes>, `/products/${uid(1)}/edit`);
    return calls;
  };

  it("a packaging change goes to approval and shows the exact submitted message; the price section is not offered", async () => {
    asRole("OFFICE_STAFF", ["product:write", "product:read"]);
    const calls = mountForm();
    await screen.findByDisplayValue("Bisleri 2L");   // the form is filled from the product in an effect: edit only after that, or the fill can overwrite the edit
    const ppc = await screen.findByLabelText(/^Pieces per case/);
    expect(screen.queryByTestId("price-retail")).toBeNull();
    fireEvent.change(ppc, { target: { value: "12" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(calls.some(c => c.url.endsWith("/packaging") && c.method === "PUT")).toBe(true));
    expect(JSON.parse(calls.find(c => c.url.endsWith("/packaging"))!.body!).piecesPerCase).toBe(12);
    expect(await screen.findByText(PENDING_MESSAGE)).toBeTruthy();
    expect(calls.some(c => c.url.includes("/pricing"))).toBe(false);
  });

  it("a name-only change is saved at once: no pending message", async () => {
    asRole("OFFICE_STAFF", ["product:write", "product:read"]);
    const calls = mountForm();
    const name = await screen.findByDisplayValue("Bisleri 2L");   // found only once the form has been filled from the product (see the packaging test above)
    fireEvent.change(name, { target: { value: "Bisleri 2 Litre" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(calls.some(c => c.method === "PATCH")).toBe(true));
    expect(await screen.findByText("Product saved.")).toBeTruthy();
    expect(screen.queryByText(PENDING_MESSAGE)).toBeNull();
  });
});

describe("Admin approvals: product modifications", () => {
  const change = { id: uid(5), productId: uid(1), productCode: "BIS-2L", productName: "Bisleri 2L", requestType: "Product Modification", proposedData: { description: "New" }, requestedByName: "Office One", createdAt: "2026-11-25T09:00:00Z", status: "PENDING", conflict: true,
    changes: [{ field: "description", label: "Description", current: "Old text", requested: "New", conflict: true }] };
  const mountApprovals = (approveResponses: Response[]) => {
    const calls: Array<{ url: string; method: string; body?: string }> = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const url = String(input), method = init?.method ?? "GET";
      calls.push({ url, method, body: init?.body as string | undefined });
      if (url.endsWith("/approvals")) return json({ products: [], prices: [], changeRequests: [change], stockInwards: 0, total: 1 });
      if (url.endsWith("/approve")) return approveResponses.shift() ?? json({});
      return json({});
    });
    asRole("ADMIN", ["product:write", "product:approve"]);
    wrap(<ApprovalsPage />);
    return calls;
  };

  it("shows request type, requester, status and a field-by-field current vs requested comparison, flagging a conflict", async () => {
    mountApprovals([]);
    const card = await screen.findByTestId("change-request");
    expect(within(card).getByText(/Product Modification/)).toBeTruthy();
    expect(within(card).getByText(/Office One/)).toBeTruthy();
    expect(within(card).getByText("Old text")).toBeTruthy();
    expect(within(card).getByText("New")).toBeTruthy();
    expect(within(card).getByText("PENDING")).toBeTruthy();
    expect(within(card).getByText(/changed after the request was made/i)).toBeTruthy();
  });

  it("Approve asks for confirmation first, and nothing is sent until confirmed", async () => {
    const calls = mountApprovals([json({})]);
    const card = await screen.findByTestId("change-request");
    fireEvent.click(within(card).getByRole("button", { name: "Approve" }));
    expect(calls.some(c => c.url.endsWith("/approve"))).toBe(false);
    fireEvent.click(screen.getAllByRole("button", { name: "Approve" }).at(-1)!);
    await waitFor(() => expect(calls.some(c => c.url.endsWith("/approve"))).toBe(true));
  });

  it("a stale request (409) asks for a second, explicit confirmation before approving over the newer product", async () => {
    const stale = json({ code: "STALE_REQUEST", message: "The product changed after this request was made." }, 409);
    const calls = mountApprovals([stale, json({})]);
    const card = await screen.findByTestId("change-request");
    fireEvent.click(within(card).getByRole("button", { name: "Approve" }));
    fireEvent.click(screen.getAllByRole("button", { name: "Approve" }).at(-1)!);
    const anyway = await screen.findByRole("button", { name: "Approve anyway" });
    fireEvent.click(anyway);
    await waitFor(() => expect(calls.filter(c => c.url.endsWith("/approve")).length).toBe(2));
    expect(JSON.parse(calls.filter(c => c.url.endsWith("/approve"))[1].body!)).toEqual({ acknowledgeConflict: true });
  });

  it("Reject asks for confirmation and sends an optional reason", async () => {
    const calls = mountApprovals([]);
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const url = String(input), method = init?.method ?? "GET";
      calls.push({ url, method, body: init?.body as string | undefined });
      return url.endsWith("/approvals") ? json({ products: [], prices: [], changeRequests: [change], stockInwards: 0, total: 1 }) : json({});
    });
    const card = await screen.findByTestId("change-request");
    fireEvent.click(within(card).getByRole("button", { name: "Reject" }));
    fireEvent.click(screen.getAllByRole("button", { name: "Reject" }).at(-1)!);
    await waitFor(() => expect(calls.some(c => c.url.endsWith("/reject"))).toBe(true));
  });
});

describe("Dashboard godown card", () => {
  const dash = (stock: Record<string, unknown>) => ({
    products: { total: 1, approved: 1, pending: 0, inactive: 0, rejected: 0 }, people: { customers: 0, officeStaff: 0, salesmen: 0, admins: 1 },
    stock: { godownPieces: 53695, godownCases: 4120, godownLoosePieces: 215, lowStockThresholdCases: 5, lowStockCount: 0, lowStock: [], byCategory: [], ...stock },
    approvals: { products: 0, prices: 0, changeRequests: 0, stockInwards: 0, total: 0 }, sales: { hasData: false, orders: 0, payments: 0, invoicedTotal: "0.00", collectedTotal: "0.00" }, bestSellers: [], recentActivity: [],
  });
  const mountDash = (d: unknown) => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input) => String(input).includes("/notifications") ? json({ unread: 0, items: [] }) : String(input).includes("/dashboard") ? json(d) : json({ pending: 0 }));
    asRole("ADMIN", ["dashboard:read", "product:approve", "product:write", "inventory:read"]);
    wrap(<DashboardPage />);
  };

  it("keeps the pieces total and adds smaller Cases and Loose Pieces lines", async () => {
    mountDash(dash({}));
    expect(await screen.findByText("53,695")).toBeTruthy();
    expect(screen.getByText("Pieces on hand")).toBeTruthy();
    expect(screen.getByTestId("godown-cases").textContent).toContain("4,120 Cases");
    expect(screen.getByTestId("godown-loose").textContent).toBe("215 Loose Pieces");
  });

  it("shows zeros, not blanks, for an empty godown", async () => {
    mountDash(dash({ godownPieces: 0, godownCases: 0, godownLoosePieces: 0 }));
    await screen.findByText("Pieces on hand");
    expect(screen.getByTestId("godown-cases").textContent).toContain("0 Cases");
    expect(screen.getByTestId("godown-loose").textContent).toBe("0 Loose Pieces");
  });
});

describe("Office dashboard godown tile", () => {
  it("shows the same pieces, cases and loose pieces as the Admin card, from the stock summary", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input) => String(input).includes("/inventory/stock") ? json({ items: [], total: 0, categories: [], summary: { products: 3, outOfStock: 1, low: 2, totalPieces: 53695, totalCases: 4120, totalLoosePieces: 215 } }) : String(input).includes("/notifications") ? json({ unread: 0, items: [] }) : json({}));
    asRole("OFFICE_STAFF", ["product:write", "inventory:read"]);
    wrap(<OfficeDashboard />);
    expect(await screen.findByText("53,695")).toBeTruthy();
    expect(screen.getByTestId("godown-cases").textContent).toContain("4,120 Cases");
    expect(screen.getByTestId("godown-loose").textContent).toBe("215 Loose Pieces");
  });
});
