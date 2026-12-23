import { afterEach, describe, expect, it } from "vitest";
import { cleanup, render, screen, within } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ReportView } from "../features/dispatch/ReportView.tsx";

afterEach(cleanup);
const split = (cases: number, loose: number, pieces: number) => ({ cases, loose, pieces });
const prod = (n: number, name: string, brand: string | null, pieces: number) => ({ productId: "00000000-0000-4000-8000-0000000000" + n + n, name, code: null, brand, imageFileId: null, piecesPerCase: 12, ordered: split(Math.floor(pieces / 12), pieces % 12, pieces), complementary: split(0, 0, 0), total: split(Math.floor(pieces / 12), pieces % 12, pieces) });
const brandRow = (brand: string | null, productCount: number, pieces: number) => ({ brand, productCount, orderedPieces: pieces, complementaryPieces: 0, totalPieces: pieces, cases: Math.floor(pieces / 12), loose: pieces % 12 });
const totals = { invoiceCount: 0, shopCount: 0, invoiceTotal: "0.00", paid: "0.00", due: "0.00", paidCount: 0, partiallyPaidCount: 0, unpaidCount: 0, orderedPieces: 0, complementaryPieces: 0, totalPieces: 0, complementaryValue: "0.00" };

const show = (brands: unknown) => render(<QueryClientProvider client={new QueryClient()}><ReportView report={{ products: [prod(1, "Cola 1L", "Acme", 24), prod(2, "Cola 2L", "Acme", 18), prod(3, "Plain water", null, 12)], brands, shops: [], totals } as never} /></QueryClientProvider>);

describe("dispatch report grouped by brand", () => {
  it("shows a heading and a subtotal for every brand, products stay under their brand", () => {
    show([brandRow("Acme", 2, 42), brandRow(null, 1, 12)]);
    const heads = screen.getAllByTestId("brand-head").map(h => h.textContent);
    expect(heads).toEqual(["Acme", "No brand"]);
    const subs = screen.getAllByTestId("brand-subtotal");
    expect(subs).toHaveLength(2);
    expect(subs[0]!.textContent).toContain("Acme subtotal"); expect(subs[0]!.textContent).toContain("(2 products)"); expect(within(subs[0]!).getByText("42")).toBeTruthy();
    expect(subs[1]!.textContent).toContain("No brand subtotal"); expect(subs[1]!.textContent).toContain("(1 product)");
    expect(screen.getAllByTestId("product-row")).toHaveLength(3);
  });
  it("still lists the products, without subtotals, when the server sends no brand totals", () => {
    show(undefined);
    expect(screen.getAllByTestId("product-row")).toHaveLength(3);
    expect(screen.queryAllByTestId("brand-subtotal")).toHaveLength(0);
  });
});
