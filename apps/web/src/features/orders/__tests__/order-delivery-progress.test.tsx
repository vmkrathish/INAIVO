import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { OrderDetailPage } from "../OrdersPage.tsx";

// Phase D: what each role sees and can do on the order screen. Every fact shown is the server's; these tests only drive the page against a stubbed API.

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const base = (over: Record<string, unknown> = {}) => ({ id: U(50), orderNumber: "ORD-2612-00050", orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-16T05:00:00Z", customerId: U(2), shopName: "Hill Shop",
  subtotal: "240.00", grandTotal: "240.00", salesmanId: null, salesmanName: null, lineCount: 1, pieces: 24, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null,
  sourceLocation: null, items: [], fulfilments: [], invoice: null, reservationEvents: [], ...over });
const login = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: role as never, permissions, mustChangePassword: false } });
const STAFF = ["order:read", "order:manage", "order:create", "order:cancel"], SALES = ["order:read", "order:create"], CUSTOMER = ["order:read", "order:place", "order:cancel"];
const calls: { url: string; method: string; body: unknown }[] = [];
let order: Record<string, unknown> = base();
const stub = () => { calls.length = 0; vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
  const u = String(url).replace(/^.*\/api\/v1/, ""), method = String(init?.method ?? "GET");
  calls.push({ url: u, method, body: init?.body ? JSON.parse(String(init.body)) : undefined });
  return u.startsWith("/orders/flow") ? json({ enabled: true }) : json(order);
}); };
const page = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[`/orders/${U(50)}`]}>
  <Routes><Route path="/orders/:id" element={<OrderDetailPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);

const progress = (over: Record<string, unknown> = {}) => ({ status: "OUT_FOR_DELIVERY", deliveryId: U(77), deliveryNumber: "DLV-2612-00077", deliveredPieces: 0, ...over });

describe("order screen: what reached the door versus what the office released", () => {
  it("an order released for 100 pieces whose delivery is still out reads 0/100 delivered, not 100/100", async () => {
    order = base({ status: "DELIVERED", pieces: 100, fulfilledPieces: 100, deliveryProgress: progress() });
    login("OFFICE_STAFF", [...STAFF, "delivery:read"]); stub(); page();
    const badge = await screen.findByText(/Delivery DLV-2612-00077: Out for delivery · 0\/100 pcs delivered · 100 released from stock/);
    expect(badge.closest("a")?.getAttribute("href")).toBe(`/deliveries/${U(77)}`);
  });
  it("a delivered order shows the delivered count and nothing about stock that was released", async () => {
    order = base({ status: "DELIVERED", pieces: 100, fulfilledPieces: 100, deliveryProgress: progress({ status: "DELIVERED", deliveredPieces: 100 }) });
    login("OFFICE_STAFF", STAFF); stub(); page();
    const badge = await screen.findByText(/Delivery DLV-2612-00077: Delivered · 100\/100 pcs delivered$/);
    expect(badge.closest("a")).toBeNull();      // no delivery:read, so no link to the Deliveries module
  });
  it("an order with no live delivery shows no delivery badge", async () => {
    order = base({ status: "CONFIRMED", deliveryProgress: null });
    login("OFFICE_STAFF", STAFF); stub(); page();
    await screen.findByText("ORD-2612-00050");
    expect(screen.queryByText(/Delivery DLV/)).toBeNull();
  });
});
