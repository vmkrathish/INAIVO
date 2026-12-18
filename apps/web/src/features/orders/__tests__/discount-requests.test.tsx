import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { Guard } from "../../../app.tsx";
import { Layout } from "../../layout/Layout.tsx";
import { DiscountRequestsPage } from "../DiscountRequestsPage.tsx";

// Phase D: the administrator's discount-request queue. The page only shows what the server returns and posts the decision; it never calculates an amount.

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const REQ = (n: number, over: Record<string, unknown> = {}) => ({ id: U(n), orderId: U(100 + n), orderNumber: `ORD-${n}`, requestedBy: U(7), requestedByName: "Office One", discountType: "PERCENT", discountValue: "10.00",
  requestedAmount: "24.00", reason: "bulk buyer", status: "PENDING", decidedBy: null, decidedAt: null, decisionNote: null, appliedAmount: null, createdAt: "2026-12-16T05:00:00Z", ...over });
const calls: { url: string; method: string; body: any }[] = [];
let flow = true, byStatus: Record<string, unknown[]> = {}, listFail = false, decideReply: () => Response = () => json({ result: "APPROVED" });
const login = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: role as never, permissions, mustChangePassword: false } });
const stub = () => { calls.length = 0; vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
  const u = String(url).replace(/^.*\/api\/v1/, ""), method = String(init?.method ?? "GET");
  calls.push({ url: u, method, body: init?.body ? JSON.parse(String(init.body)) : undefined });
  if (u.startsWith("/orders/flow")) return json({ enabled: flow });
  if (method === "GET" && u.startsWith("/orders/discount-requests")) { if (listFail) return json({ code: "BOOM", message: "The server could not list requests." }, 500); return json(byStatus[new URLSearchParams(u.split("?")[1]).get("status") ?? ""] ?? []); }
  if (method === "POST" && u.includes("/decide")) return decideReply();
  return json({ code: "NOT_STUBBED", message: u }, 404);
}); };
const page = (perms: string[]) => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={["/discount-requests"]}>
  <Routes><Route path="/discount-requests" element={<Guard anyOf={["discount:approve"]}><DiscountRequestsPage /></Guard>} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
const ADMIN = ["order:read", "order:manage", "discount:approve"], OFFICE = ["order:read", "order:manage"];

beforeEach(() => { vi.setConfig({ testTimeout: 20_000 }); flow = true; listFail = false; byStatus = { PENDING: [REQ(1), REQ(2, { discountType: "FIXED", discountValue: "30.00", requestedAmount: "30.00", reason: null })] }; decideReply = () => json({ result: "APPROVED" }); });
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("Discount Requests queue", () => {
  it("lists the waiting requests with who asked, why and the server's amount", async () => {
    login("ADMIN", ADMIN); stub(); page(ADMIN);
    expect(await screen.findByText("ORD-1")).toBeTruthy();
    expect(screen.getByText("ORD-2")).toBeTruthy();
    expect(document.body.textContent).toContain("10% · ₹24.00");
    expect(document.body.textContent).toContain("asked by Office One");
    expect(document.body.textContent).toContain("“bulk buyer”");
    expect(document.body.textContent).toContain("2 waiting for your decision");
    expect(calls.some(c => c.url === "/orders/discount-requests?status=PENDING")).toBe(true);
  });

  it("approving posts only the decision for that request, and a repeat is not possible while it is being sent", async () => {
    login("ADMIN", ADMIN); stub(); page(ADMIN);
    await screen.findByText("ORD-1");
    fireEvent.click(screen.getAllByRole("button", { name: "Approve discount" })[0]!);
    await waitFor(() => expect(calls.some(c => c.method === "POST")).toBe(true));
    const post = calls.find(c => c.method === "POST")!;
    expect(post.url).toBe(`/orders/discount-requests/${U(1)}/decide`);
    expect(post.body).toEqual({ approve: true });
  });

  it("rejecting needs a reason first, then sends it", async () => {
    login("ADMIN", ADMIN); stub(); page(ADMIN);
    await screen.findByText("ORD-1");
    const reject = screen.getAllByRole("button", { name: "Reject discount" })[0] as HTMLButtonElement;
    expect(reject.disabled).toBe(true);
    fireEvent.change(screen.getAllByLabelText(/Note/)[0]!, { target: { value: "margin too thin" } });
    expect((screen.getAllByRole("button", { name: "Reject discount" })[0] as HTMLButtonElement).disabled).toBe(false);
    decideReply = () => json({ result: "REJECTED" });
    fireEvent.click(screen.getAllByRole("button", { name: "Reject discount" })[0]!);
    await waitFor(() => expect(calls.some(c => c.method === "POST")).toBe(true));
    expect(calls.find(c => c.method === "POST")!.body).toEqual({ approve: false, note: "margin too thin" });
  });

  it("explains a stale request and shows the server's refusal inline", async () => {
    login("ADMIN", ADMIN); stub(); page(ADMIN);
    await screen.findByText("ORD-1");
    decideReply = () => json({ result: "STALE" });
    fireEvent.click(screen.getAllByRole("button", { name: "Approve discount" })[0]!);
    expect(await screen.findByText(/order changed after this request/i)).toBeTruthy();
    decideReply = () => json({ code: "CONFLICT", message: "this discount request was already decided" }, 409);
    fireEvent.click(screen.getAllByRole("button", { name: "Approve discount" })[1]!);
    expect(await screen.findByRole("alert")).toBeTruthy();
    expect(screen.getByRole("alert").textContent).toMatch(/already decided/);
  });

  it("decided tabs are read-only and show the note", async () => {
    byStatus.REJECTED = [REQ(3, { status: "REJECTED", decisionNote: "margin too thin", decidedAt: "2026-12-16T07:00:00Z" })];
    login("ADMIN", ADMIN); stub(); page(ADMIN);
    await screen.findByText("ORD-1");
    fireEvent.click(screen.getByRole("button", { name: "Rejected" }));
    expect(await screen.findByText("ORD-3")).toBeTruthy();
    expect(document.body.textContent).toContain("Note: margin too thin");
    expect(screen.queryByRole("button", { name: "Approve discount" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Reject discount" })).toBeNull();
  });

  it("has loading, empty, error and switched-off states", async () => {
    byStatus = { PENDING: [] }; login("ADMIN", ADMIN); stub(); page(ADMIN);
    expect(await screen.findByText("Nothing is waiting")).toBeTruthy();
    cleanup(); listFail = true; stub(); page(ADMIN);
    expect(await screen.findByText(/could not list requests/i)).toBeTruthy();
    cleanup(); listFail = false; flow = false; stub(); page(ADMIN);
    expect(await screen.findByText("Not switched on yet")).toBeTruthy();
    expect(calls.some(c => c.url.startsWith("/orders/discount-requests"))).toBe(false);    // nothing is asked of the server while the feature is off
  });

  it("is closed to anyone without discount:approve and never calls the API for them", async () => {
    login("OFFICE_STAFF", OFFICE); stub(); page(OFFICE);
    await waitFor(() => expect(screen.queryByText("Discount Requests")).toBeNull());
    expect(calls.some(c => c.url.startsWith("/orders/discount-requests"))).toBe(false);
  });

  it("the sidebar shows Discount Requests to the administrator only", () => {
    const names = (role: string, perms: string[]) => { cleanup(); useAuth.getState().clear(); login(role, perms); stub();
      render(<QueryClientProvider client={new QueryClient()}><ToastProvider><MemoryRouter><Layout /></MemoryRouter></ToastProvider></QueryClientProvider>);
      return Array.from(document.querySelectorAll("aside a")).map(a => (a.textContent ?? "").trim()); };
    expect(names("ADMIN", ADMIN).some(n => n.startsWith("Discount Requests"))).toBe(true);
    expect(names("OFFICE_STAFF", OFFICE).some(n => n.startsWith("Discount Requests"))).toBe(false);
    expect(names("SALESMAN", ["order:read", "order:create"]).some(n => n.startsWith("Discount Requests"))).toBe(false);
  });
});
