import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { normalize, totalFor } from "../../../lib/qty.ts";
import { boxItems, isCaseLine, isPieceLine } from "../editLines.ts";
import { EditOrderPage } from "../EditOrderPage.tsx";

// Create Bill / Edit order quantities: one calculation, cases + loose pieces on every line, agreed prices kept.

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const hit = (p: number, name: string, per: number, stock = 600) => ({ productId: U(p), productCode: `C${p}`, name, brand: "B", imageFileId: null, casePieces: per, orderablePieces: stock, priced: true,
  units: [{ id: U(p + 1), unitCode: "CASE", pieceQuantity: per, unitPrice: "240.00" }, { id: U(p + 2), unitCode: "PIECE", pieceQuantity: 1, unitPrice: "20.00" }] });
const line = (n: number, p: number, name: string, unit: string, unitId: number, per: number, qty: number) => ({ id: U(n), productId: U(p), packagingOptionId: U(unitId), productCode: `C${p}`, productName: name, unitName: unit,
  unitPieces: per, orderedQuantity: qty, quantityPieces: per * qty, fulfilledPieces: 0, unitPrice: "10.00", lineTotal: `${per * qty * 10}.00` });
const calls: { url: string; method: string; body: any }[] = [];
function open(items: unknown[], catalogue: unknown[], role = "OFFICE_STAFF") {
  calls.length = 0;
  const order = { id: U(50), orderNumber: "ORD-1", orderType: "CUSTOMER_ORDER", status: "SUBMITTED", orderDate: "2026-12-16T05:00:00Z", customerId: U(2), shopName: "Hill Shop", subtotal: "540.00", grandTotal: "540.00",
    salesmanId: null, salesmanName: null, lineCount: items.length, pieces: 1, fulfilledPieces: 0, invoiceNumber: null, notes: null, confirmedAt: null, cancelledAt: null, cancelReason: null, sourceLocation: null, fulfilments: [], invoice: null,
    reservationEvents: [], editable: true, billingRev: 3, items };
  vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
    const u = String(url).replace(/^.*\/api\/v1/, "");
    calls.push({ url: u, method: String(init?.method ?? "GET"), body: init?.body ? JSON.parse(String(init.body)) : undefined });
    if (u.startsWith("/orders/catalogue")) return json(catalogue);
    if (u.endsWith("/edit-preview")) return json({ changes: [], subtotalBefore: "0.00", subtotalAfter: "0.00", notesChanged: false });
    return json(u === `/orders/${U(50)}` ? order : []);
  });
  useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "T", email: null, phone: "1", role: role as never, permissions: ["order:read", "order:manage", "order:create"], mustChangePassword: false } });
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[`/orders/${U(50)}/edit`]}>
    <Routes><Route path="/orders/:id/edit" element={<EditOrderPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
}
const box = (kind: "Cases" | "Loose pieces", name: string) => screen.getByLabelText(`${kind} of ${name}`) as HTMLInputElement;
const type = (kind: "Cases" | "Loose pieces", name: string, value: string) => fireEvent.change(box(kind, name), { target: { value } });
const reviewButton = () => screen.getByRole("button", { name: "Review changes" }) as HTMLButtonElement;
async function review() {
  const before = calls.filter(c => c.url.endsWith("/edit-preview")).length;
  fireEvent.click(reviewButton());
  await waitFor(() => expect(calls.filter(c => c.url.endsWith("/edit-preview")).length).toBe(before + 1));
  return calls.filter(c => c.url.endsWith("/edit-preview")).at(-1)!.body.items;
}
const ready = async (name: string) => { await screen.findByLabelText(`Cases of ${name}`); await waitFor(() => expect(box("Cases", name).disabled).toBe(false)); await screen.findByTestId("product-count"); };

afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.getState().clear(); });

describe("the shared calculation", () => {
  it.each([[12, "1", "0", 12], [12, "3", "5", 41], [9, "2", "4", 22], [30, "2", "0", 60], [30, "0", "7", 7], [24, "1", "25", 49], [12, "", "", 0], [12, "0", "0", 0]])("%i per case: %j cases + %j loose = %i", (per, c, l, total) => {
    expect(totalFor(c, l, per)).toBe(total);
  });
  it("refuses negative, decimal and non-numeric text, and turns a case or more of loose pieces into cases without losing any", () => {
    for (const bad of ["-1", "1.5", "abc", "1e3"]) { expect(totalFor(bad, "0", 12)).toBeNull(); expect(totalFor("0", bad, 12)).toBeNull(); }
    expect(normalize("1", "25", 24)).toEqual({ cases: 2, loose: 1, total: 49 });
  });
  it("an order edit sends kept lines by id, new units by product, and nothing for an empty box", () => {
    expect(boxItems({ productId: "p", cases: 2, loose: 3, caseItemId: "i1", pieceUnitId: "u" })).toEqual([{ itemId: "i1", quantity: 2 }, { productId: "p", packagingOptionId: "u", quantity: 3 }]);
    expect(boxItems({ productId: "p", cases: 0, loose: 4, caseItemId: "i1", pieceItemId: "i2" })).toEqual([{ itemId: "i2", quantity: 4 }]);
    expect([isPieceLine("Piece", 1), isCaseLine("Case", 12), isCaseLine("Half case", 6)]).toEqual([true, true, false]);
  });
});

describe("Edit order", () => {
  for (const role of ["ADMIN", "OFFICE_STAFF"]) {
    it(`${role}: existing case and loose lines load into both boxes, stay editable and keep their ids`, async () => {
      open([line(1, 10, "Cola", "Case", 11, 12, 3), line(2, 10, "Cola", "Piece", 12, 1, 5)], [hit(10, "Cola", 12)], role);
      await ready("Cola");
      expect([box("Cases", "Cola").value, box("Loose pieces", "Cola").value]).toEqual(["3", "5"]);
      expect(screen.getByTestId("row-pieces").textContent).toBe("Total quantity: 41 pieces");
      type("Cases", "Cola", "4");
      expect(screen.getByTestId("row-pieces").textContent).toBe("Total quantity: 53 pieces");
      expect(await review()).toEqual([{ itemId: U(1), quantity: 4 }, { itemId: U(2), quantity: 5 }]);
    });
  }

  it("a new product takes cases and loose pieces; a removed one can be selected again and returns with its agreed lines", async () => {
    open([line(1, 10, "Cola", "Case", 11, 12, 2)], [hit(10, "Cola", 12), hit(20, "Mango", 9)]);
    await ready("Cola");
    expect((screen.getByRole("button", { name: "Cola selected" }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(screen.getByRole("button", { name: "Select Mango" }));
    expect([box("Cases", "Mango").value, box("Loose pieces", "Mango").value]).toEqual(["", ""]);
    expect(reviewButton().disabled).toBe(true);   // zero is refused
    type("Cases", "Mango", "2"); type("Loose pieces", "Mango", "4");
    fireEvent.click(screen.getByRole("button", { name: "Remove Cola" }));
    expect(screen.queryByLabelText("Cases of Cola")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Select Cola" }));
    expect(box("Cases", "Cola").value).toBe("2");
    expect(await review()).toEqual([{ productId: U(20), packagingOptionId: U(21), quantity: 2 }, { productId: U(20), packagingOptionId: U(22), quantity: 4 }, { itemId: U(1), quantity: 2 }]);
  });

  it("says loose pieces added to a case-only line use the agreed price", async () => {
    open([line(1, 10, "Cola", "Case", 11, 12, 2)], [hit(10, "Cola", 12)]);
    await ready("Cola");
    type("Loose pieces", "Cola", "3");
    expect(within(screen.getByTestId("edit-line")).getByText("Loose pieces are added at the agreed price.")).toBeTruthy();
    expect(await review()).toEqual([{ itemId: U(1), quantity: 2 }, { productId: U(10), packagingOptionId: U(12), quantity: 3 }]);
  });

  it("decimals and minus signs change nothing and say so; more than the stock is kept, explained and blocks review; loose pieces become cases", async () => {
    open([line(1, 10, "Cola", "Case", 11, 12, 2)], [hit(10, "Cola", 12, 60)]);
    await ready("Cola");
    for (const bad of ["1.5", "-3", "ab"]) {
      type("Cases", "Cola", bad);
      expect(box("Cases", "Cola").value).toBe("2"); expect(screen.getByTestId("qty-invalid")).toBeTruthy();
    }
    type("Loose pieces", "Cola", "13");
    expect([box("Cases", "Cola").value, box("Loose pieces", "Cola").value]).toEqual(["3", "1"]); expect(screen.queryByTestId("qty-invalid")).toBeNull();
    type("Cases", "Cola", "9");
    expect([box("Cases", "Cola").value, box("Loose pieces", "Cola").value]).toEqual(["9", "1"]);
    expect(screen.getByText("Not enough stock. Requested 9 cases + 1 loose = 109 pieces; available 5 cases (60 pieces).")).toBeTruthy();
    expect((screen.getByRole("button", { name: "Review changes" }) as HTMLButtonElement).disabled).toBe(true);
  });
});
