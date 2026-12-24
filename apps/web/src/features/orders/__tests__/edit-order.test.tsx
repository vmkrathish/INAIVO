import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { EditOrderPage } from "../EditOrderPage.tsx";

// Editing before approval: the original unit and agreed price are shown and sent back as they are, and nothing is saved before the change list is confirmed.

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const item = (n: number, name: string, unit: string, perUnit: number, qty: number, price: string, total: string) => ({ id: U(n), productId: U(n + 100), packagingOptionId: U(n + 200), productCode: `P${n}`, productName: name, unitName: unit,
  unitPieces: perUnit, orderedQuantity: qty, quantityPieces: perUnit * qty, fulfilledPieces: 0, unitPrice: price, lineTotal: total });
const order = { id: U(50), orderNumber: "ORD-2612-00050", orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-16T05:00:00Z", customerId: U(2), shopName: "Hill Shop", subtotal: "540.00", grandTotal: "540.00",
  salesmanId: null, salesmanName: null, lineCount: 2, pieces: 54, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null, sourceLocation: null, fulfilments: [], invoice: null,
  reservationEvents: [], editable: true, billingRev: 3, items: [item(1, "Cola", "Box", 24, 2, "10.00", "480.00"), item(2, "Soda", "Piece", 1, 6, "10.00", "60.00")] };
const calls: { url: string; method: string; body: any }[] = [];
const stub = () => { calls.length = 0; vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
  const u = String(url).replace(/^.*\/api\/v1/, ""), method = String(init?.method ?? "GET");
  calls.push({ url: u, method, body: init?.body ? JSON.parse(String(init.body)) : undefined });
  if (u.endsWith("/edit-preview")) return json({ changes: [{ kind: "QUANTITY", productName: "Cola", unitName: "Box", quantityBefore: 2, quantityAfter: 3, unitPrice: "10.00", lineTotalBefore: "480.00", lineTotalAfter: "720.00" },
    { kind: "REMOVED", productName: "Soda", unitName: "Piece", quantityBefore: 6, quantityAfter: null, unitPrice: "10.00", lineTotalBefore: "60.00", lineTotalAfter: null }], subtotalBefore: "540.00", subtotalAfter: "720.00", notesChanged: false });
  return u === `/orders/${U(50)}` ? json(order) : json([]);
}); };

afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("edit a submitted order", () => {
  it("keeps the original unit and price, lists the changes and saves only after confirmation", async () => {
    useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Office", email: null, phone: "1", role: "OFFICE_STAFF" as never, permissions: ["order:read", "order:manage", "order:create"], mustChangePassword: false } });
    stub();
    render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[`/orders/${U(50)}/edit`]}>
      <Routes><Route path="/orders/:id/edit" element={<EditOrderPage />} /><Route path="/orders/:id" element={<div>saved</div>} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
    const qty = await screen.findByLabelText("Quantity of Cola in Box");
    expect((qty as HTMLInputElement).value).toBe("2");
    expect(screen.getByText(/Box of 24 pieces · .*10\.00 a piece \(agreed\)/)).toBeTruthy();
    fireEvent.change(qty, { target: { value: "3" } });
    fireEvent.click(screen.getByRole("button", { name: "Remove Soda Piece" }));
    fireEvent.click(screen.getByRole("button", { name: "Review changes" }));
    const summary = await screen.findByTestId("change-summary");
    expect(summary.textContent).toContain("quantity 2 → 3");
    expect(summary.textContent).toContain("removed (was 6");
    expect(calls.some(c => c.method === "PUT")).toBe(false);
    fireEvent.click(screen.getByRole("button", { name: /Confirm and save/ }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT")).toBe(true));
    expect(calls.find(c => c.method === "PUT")!.body).toEqual({ items: [{ itemId: U(1), quantity: 3 }], expectedRev: 3 });
  });
});
