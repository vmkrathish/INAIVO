import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, render, screen, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ProductDetailPage } from "../features/catalogue/ProductDetailPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

/** Product detail pricing panel: Pieces per case, Individual piece MRP, Total case MRP and Retailer selling price / case must all be VISIBLE.
 *  Regression: the panel used the class `x-hero`, which the role dashboards style with `color: #fff`; the three plain values rendered white on the white price cells (only the green
 *  retailer price stayed readable). The API data was always complete. */
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const uid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const product = (over: Record<string, unknown> = {}) => ({
  id: uid(1), productCode: "BIS-2L", name: "Bisleri 2L", description: "Packaged drinking water", barcode: null, status: "APPROVED", categoryId: uid(30), category: "Packaged Drinking Water", brandId: uid(10), brand: "Bisleri",
  manufacturerId: uid(20), manufacturer: "Kali", imageFileId: null, piecesPerCase: 9, pieceMrp: "30.00", caseMrp: "270.00", retailerCasePrice: "220.00",
  priceEffectiveFrom: "2026-11-01T00:00:00Z", hsnCode: null, taxRate: "0.00", packaging: { piecesPerCase: 9, halfCasePieces: null, quarterCasePieces: null }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null, ...over,
});
const asRole = (role: string, perms: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: uid(2), fullName: "Test User", email: null, phone: "9865882977", role, permissions: perms, mustChangePassword: false } as never });
const mount = (p: Record<string, unknown>) => {
  vi.spyOn(globalThis, "fetch").mockImplementation(async () => json(p));
  return render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[`/products/${p.id}`]}>
    <Routes><Route path="/products/:id" element={<ProductDetailPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
};
const cell = (label: string) => {
  const grid = screen.getByLabelText("Pricing");
  const k = within(grid).getByText(label);
  return k.parentElement!;
};

beforeEach(() => cleanup());
afterEach(() => vi.restoreAllMocks());

const VARIETIES = [
  { name: "Bisleri 2L (9 per case)", over: { piecesPerCase: 9, pieceMrp: "30.00", caseMrp: "270.00", retailerCasePrice: "220.00" }, expect: ["9", "₹30.00", "₹270.00", "₹220.00"] },
  { name: "Maaza 600 ml (12 per case)", over: { piecesPerCase: 12, pieceMrp: "40.00", caseMrp: "480.00", retailerCasePrice: "430.50" }, expect: ["12", "₹40.00", "₹480.00", "₹430.50"] },
  { name: "Coca-Cola 250 ml glass (24 per tray)", over: { piecesPerCase: 24, pieceMrp: "20.00", caseMrp: "480.00", retailerCasePrice: "910.00" }, expect: ["24", "₹20.00", "₹480.00", "₹910.00"] },
  { name: "Kinley 1L (12 per case, large MRP)", over: { piecesPerCase: 12, pieceMrp: "1250.00", caseMrp: "15000.00", retailerCasePrice: "12000.00" }, expect: ["12", "₹1,250.00", "₹15,000.00", "₹12,000.00"] },
  { name: "Single-pack product (1 per case)", over: { piecesPerCase: 1, pieceMrp: "5.00", caseMrp: "5.00", retailerCasePrice: "4.00" }, expect: ["1", "₹5.00", "₹5.00", "₹4.00"] },
];

describe("product detail pricing panel", () => {
  it.each(VARIETIES)("$name shows all four values exactly as the API sent them", async ({ over, expect: want }) => {
    asRole("ADMIN", ["product:write", "product:approve", "catalogue:read"]);
    mount(product(over));
    await screen.findByLabelText("Pricing");
    const got = ["Pieces per case", "Individual piece MRP", "Total case MRP", "Retailer selling price / case"].map(l => cell(l).querySelector(".v")!.textContent);
    expect(got).toEqual(want);
  });

  it("an approved-price-less product shows dashes for the MRPs it has not got and says the price is not approved, instead of inventing numbers", async () => {
    asRole("ADMIN", ["product:write", "product:approve", "catalogue:read"]);
    mount(product({ pieceMrp: null, caseMrp: null, retailerCasePrice: null, priceEffectiveFrom: null }));
    await screen.findByLabelText("Pricing");
    expect(cell("Individual piece MRP").querySelector(".v")!.textContent).toBe("—");
    expect(cell("Total case MRP").querySelector(".v")!.textContent).toBe("—");
    expect(cell("Retailer selling price / case").textContent).toContain("Price not yet approved");
  });

  it("the pricing panel does not carry any class that the stylesheet colours white (the cause of the invisible values)", async () => {
    asRole("ADMIN", ["product:write", "product:approve", "catalogue:read"]);
    const { container } = mount(product());
    await screen.findByLabelText("Pricing");
    const css = readFileSync(resolve(__dirname, "../styles.css"), "utf8");
    // every ancestor of the price grid up to the page content: none of its classes may set a white (or near-white) text colour
    let el: HTMLElement | null = screen.getByLabelText("Pricing");
    const offenders: string[] = [];
    while (el && el !== container) {
      for (const cls of Array.from(el.classList)) {
        const re = new RegExp(`(^|[},\\s])\\.${cls.replace(/[-/\\^$*+?.()|[\]{}]/g, "\\$&")}\\s*\\{([^}]*)\\}`, "g");
        for (const m of css.matchAll(re)) if (/(^|;|\s)color\s*:\s*(#fff\b|#ffffff\b|white\b)/i.test(m[2])) offenders.push(`.${cls}`);
      }
      el = el.parentElement;
    }
    expect(offenders).toEqual([]);
  });

  it("the role-dashboard hero class is no longer used by the product page", async () => {
    asRole("ADMIN", ["product:write", "product:approve", "catalogue:read"]);
    const { container } = mount(product());
    await screen.findByLabelText("Pricing");
    expect(container.querySelector(".x-hero")).toBeNull();
    expect(container.querySelector(".p-pricing .x-price-grid")).not.toBeNull();   // the prices sit in their own panel under the product header
    expect(container.querySelector(".x-product-hero")).not.toBeNull();
  });
});
