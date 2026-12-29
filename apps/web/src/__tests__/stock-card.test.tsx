import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { GodownStockPage } from "../features/inventory/GodownStockPage.tsx";
import { qtyView } from "../features/inventory/StockCard.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { locationLabel } from "../lib/locationName.ts";

/** Godown Stock redesign: picture or neutral placeholder, packaging, Physical / Reserved / Available tiles, status badges, threshold row, filters, display name. */
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ADMIN = { id: id(1), fullName: "Admin", email: null, phone: "9000000001", role: "ADMIN" as const, mustChangePassword: false, permissions: ["inventory:read", "inventory:write", "catalogue:read"] };
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><GodownStockPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
const row = (n: number, name: string, over: Record<string, unknown> = {}) => ({
  productId: id(n), productCode: `C-${n}`, productName: name, brand: "Sparkle", category: "Drinks", locationId: id(900), location: "[DEMO] Main godown", piecesPerCase: 12, cases: 300, loosePieces: 10, totalPieces: 3610, status: "IN_STOCK",
  lowStockAt: 12, lastMovementAt: "2026-11-14T10:00:00Z", pendingInwardPieces: 0, pendingOutPieces: 0, reservedPieces: 10, damagedPieces: 0, availablePieces: 3600, loadedPieces: 0, soldPieces: 0, returnedPieces: 0, openingPieces: 0, remainingPieces: 0, ...over,
});
const product = (n: number, imageFileId: string | null) => ({
  id: id(n), productCode: `C-${n}`, name: `P${n}`, description: null, barcode: null, status: "APPROVED", categoryId: null, category: null, brandId: null, brand: null, manufacturerId: null, manufacturer: null, imageFileId,
  piecesPerCase: 12, pieceMrp: "10.00", caseMrp: "120.00", retailerCasePrice: "100.00", priceEffectiveFrom: null, hsnCode: null, taxRate: "5.00", packaging: { piecesPerCase: 12, halfCasePieces: 6, quarterCasePieces: 3 },
  pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null,
});
function serve(items: unknown[], products: unknown[] = []) {
  const urls: string[] = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async input => {
    const u = String(input); urls.push(u);
    if (u.includes("/files/download-urls")) { const ids = new URL(u, "http://x").searchParams.get("ids")?.split(",") ?? []; return json({ items: ids.map(i => ({ fileId: i, url: `http://f.fake/${i}.png`, expiresInSeconds: 3600 })), missing: [] }); }
    if (u.includes("/products")) return json(products);
    return json({ items, total: items.length, summary: { products: items.length, outOfStock: 1, low: 1, totalPieces: 5000 }, categories: [{ id: id(701), name: "Drinks", products: 2, totalPieces: 1, low: 0, outOfStock: 0 }, { id: id(702), name: "Snacks", products: 1, totalPieces: 1, low: 0, outOfStock: 0 }] });
  });
  return urls;
}
const card = async (name: string) => (await screen.findByText(name)).closest("article")!;

beforeEach(() => { cleanup(); useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: ADMIN }); });
afterEach(() => vi.restoreAllMocks());

describe("quantity layout (same arithmetic as describe())", () => {
  it("cases + loose pieces and the total", () => {
    expect(qtyView(3610, 12)).toEqual({ primary: "300 cases", loose: "+ 10 pieces", total: "3,610 pieces" });
    expect(qtyView(15, 1)).toEqual({ primary: "15 cases", loose: null, total: "15 pieces" });
    expect(qtyView(0, 12)).toEqual({ primary: "0 pieces", loose: null, total: null });
    expect(qtyView(5, 12)).toEqual({ primary: "5 pieces", loose: null, total: null });      // less than a case: loose only, never rounded up
    expect(qtyView(120, 12)).toEqual({ primary: "10 cases", loose: null, total: "120 pieces" });
    expect(qtyView(7, null)).toEqual({ primary: "7 pieces", loose: null, total: null });    // no case size on record
    expect(qtyView(1234567, 24).primary).toBe("51,440 cases");                              // Indian digit grouping
  });
  it("display name: the demo prefix and capitalisation are presentation only", () => {
    expect(locationLabel("[DEMO] Main godown")).toBe("Main Godown"); expect(locationLabel("[demo]   Main godown")).toBe("Main Godown"); expect(locationLabel("Main godown")).toBe("Main Godown");
    expect(locationLabel("Vehicle TN52L1392")).toBe("Vehicle TN52L1392"); expect(locationLabel("[DEMO] Overflow shed")).toBe("Overflow shed"); expect(locationLabel(null)).toBe("");
  });
});

describe("Godown Stock card", () => {
  it("name, code, brand, category, packaging, the three tiles with the real figures, the threshold row and \"Main Godown\"", async () => {
    serve([row(1, "Sparkle Cola 1.25L")]);
    mount();
    const c = await card("Sparkle Cola 1.25L");
    expect(within(c).getByText("C-1")).toBeTruthy(); expect(within(c).getByText("Sparkle")).toBeTruthy(); expect(within(c).getByText("Drinks")).toBeTruthy(); expect(within(c).getByText("12 pieces per case")).toBeTruthy();
    expect(c.querySelector(".x-sc-tile--phys")!.textContent).toBe("Physical Stock300 cases+ 10 pieces3,610 pieces");
    expect(c.querySelector(".x-sc-tile--res")!.textContent).toBe("Reserved Stock10 pieces");
    expect(c.querySelector(".x-sc-tile--avail")!.textContent).toBe("Available Stock300 cases3,600 pieces");   // 3610 - 10, as sent by the server
    expect(c.textContent).toContain("Alert threshold: 1 case (12 pieces)");
    expect(within(c).getByText("Main Godown")).toBeTruthy(); expect(c.textContent).not.toContain("[DEMO]");
  });

  it("three statuses come from the server: In stock, Low stock, Out of stock", async () => {
    serve([row(1, "Full"), row(2, "Few", { status: "LOW", totalPieces: 12, cases: 1, loosePieces: 0, reservedPieces: 0, availablePieces: 12 }), row(3, "None", { status: "OUT_OF_STOCK", totalPieces: 0, cases: 0, loosePieces: 0, reservedPieces: 0, availablePieces: 0 })]);
    mount();
    expect(within(await card("Full")).getByText("In stock").className).toContain("success");
    expect(within(await card("Few")).getByText("Low stock").className).toContain("warn");
    const none = await card("None");
    expect(within(none).getByText("Out of stock").className).toContain("danger");
    expect(none.querySelector(".x-sc-tile--phys")!.textContent).toBe("Physical Stock0 pieces");
  });

  it("different packaging sizes and no case size", async () => {
    serve([row(1, "Pack 1", { piecesPerCase: 1, totalPieces: 15, reservedPieces: 0, availablePieces: 15, lowStockAt: 1 }), row(2, "Pack 24", { piecesPerCase: 24, totalPieces: 100, reservedPieces: 4, availablePieces: 96, lowStockAt: 24 }),
      row(3, "Pack 40", { piecesPerCase: 40, totalPieces: 85, reservedPieces: 0, availablePieces: 85, lowStockAt: 40 }), row(4, "Loose only", { piecesPerCase: null, totalPieces: 7, reservedPieces: 2, availablePieces: 5, lowStockAt: 3, brand: null, category: null })]);
    mount();
    expect((await card("Pack 1")).querySelector(".x-sc-tile--phys")!.textContent).toBe("Physical Stock15 cases15 pieces");
    expect((await card("Pack 24")).querySelector(".x-sc-tile--phys")!.textContent).toBe("Physical Stock4 cases+ 4 pieces100 pieces");   // 100 at 24 per case
    expect((await card("Pack 24")).querySelector(".x-sc-tile--avail")!.textContent).toBe("Available Stock4 cases96 pieces");
    expect((await card("Pack 40")).querySelector(".x-sc-tile--phys")!.textContent).toBe("Physical Stock2 cases+ 5 pieces85 pieces");
    const loose = await card("Loose only");
    expect(within(loose).getByText("Sold in pieces")).toBeTruthy(); expect(loose.textContent).toContain("Alert threshold: 3 pieces");
    expect(loose.querySelector(".x-sc-tag.brand")).toBeNull(); expect(loose.querySelector(".x-sc-tag.cat")).toBeNull();
  });

  it("a damaged and an incoming line appear only when there is some", async () => {
    serve([row(1, "A", { damagedPieces: 4, pendingInwardPieces: 24 }), row(2, "B")]);
    mount();
    expect((await card("A")).textContent).toContain("Damaged (kept apart, not sellable): 4 pieces"); expect((await card("A")).textContent).toContain("+2 cases (24 pieces) awaiting approval");
    expect((await card("B")).textContent).not.toContain("Damaged");
  });

  it("pictures: a product with a picture gets it from the shared picture cache; one without shows the neutral placeholder", async () => {
    const urls = serve([row(1, "Has picture"), row(2, "No picture"), row(3, "Same picture again")], [product(1, id(800)), product(2, null), product(3, id(800))]);
    mount();
    const withPic = await card("Has picture");
    await waitFor(() => expect(withPic.querySelector("img")).toBeTruthy());
    expect(withPic.querySelector("img")!.getAttribute("src")).toBe(`http://f.fake/${id(800)}.png`);
    expect((await card("No picture")).querySelector("img")).toBeNull(); expect((await card("No picture")).querySelector(".x-thumb svg")).toBeTruthy();
    await waitFor(() => expect((screen.getByText("Same picture again").closest("article")!).querySelector("img")).toBeTruthy());
    expect(urls.filter(u => u.includes("/files/download-urls")).join(",").split(id(800)).length - 1).toBeLessThanOrEqual(urls.filter(u => u.includes("/files/download-urls")).length);   // asked for once per request, never twice in one
  });

  it("a failed products list never breaks the stock list: placeholders, no error", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async input => String(input).includes("/products") ? json({ message: "no" }, 500) : json({ items: [row(1, "A")], total: 1, summary: { products: 1, outOfStock: 0, low: 0, totalPieces: 1 }, categories: [] }));
    mount();
    const c = await card("A");
    expect(c.querySelector(".x-thumb svg")).toBeTruthy();
  });

  it("filters: the chosen one is pressed (filled) and each refetches with the same parameters as before", async () => {
    const urls = serve([row(1, "A")]);
    mount();
    await card("A");
    expect(screen.getByText("Total products")).toBeTruthy(); expect(screen.getByText("Stock in hand")).toBeTruthy();
    expect(screen.getByRole("button", { name: "All" }).getAttribute("aria-pressed")).toBe("true");
    fireEvent.click(screen.getByRole("button", { name: /^Low/ }));
    await waitFor(() => expect(urls.some(u => u.includes("status=LOW"))).toBe(true));
    expect(screen.getByRole("button", { name: /^Low/ }).getAttribute("aria-pressed")).toBe("true");
    fireEvent.click(await screen.findByRole("button", { name: /^Snacks/ }));
    await waitFor(() => expect(urls.some(u => u.includes(`categoryId=${id(702)}`))).toBe(true));
  });
});
