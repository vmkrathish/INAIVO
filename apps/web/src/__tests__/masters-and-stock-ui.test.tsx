import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MastersPage } from "../features/catalogue/MastersPage.tsx";
import { ProductsPage } from "../features/catalogue/ProductsPage.tsx";
import { GodownStockPage } from "../features/inventory/GodownStockPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { brandTint, categoryTint } from "../lib/tag-colors.ts";

/** Categories / Brands list redesign and Godown Stock card features: search, status filter, edit/add, counts, image lightbox, threshold chip, brand and category colours. */
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ADMIN = { id: id(1), fullName: "Admin", email: null, phone: "9000000001", role: "ADMIN" as const, mustChangePassword: false, permissions: ["product:write", "master:write", "master:deactivate", "inventory:read", "inventory:write", "catalogue:read"] };
const qc = () => new QueryClient({ defaultOptions: { queries: { retry: false } } });
const master = (n: number, name: string, over: Record<string, unknown> = {}) => ({ id: id(n), name, description: null, active: true, productCount: 0, manufacturerId: null, manufacturer: null, categoryId: null, category: null, ...over });

const CATS = [master(30, "Packaged Drinking Water", { productCount: 4, description: "Bottled water" }), master(31, "Soft Drinks", { productCount: 9 }), master(32, "Energy Drinks", { active: false })];
const BRANDS = [master(10, "Bisleri", { productCount: 4, category: "Packaged Drinking Water", categoryId: id(30), manufacturer: "Kali", manufacturerId: id(20) }), master(11, "Sprite", { productCount: 7, category: "Soft Drinks", categoryId: id(31), manufacturer: "Coke", manufacturerId: id(21) })];

function serveMasters(calls: { url: string; method: string; body?: string }[]) {
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const u = String(input), method = init?.method ?? "GET"; calls.push({ url: u, method, body: init?.body as string | undefined });
    if (method !== "GET") return json({ ...CATS[0], name: "Saved" });
    if (u.includes("/masters/categories")) return json(CATS);
    if (u.includes("/masters/brands")) return json(BRANDS);
    return json([master(20, "Kali"), master(21, "Coke")]);
  });
}
const mountMasters = (kind: "categories" | "brands") => render(<QueryClientProvider client={qc()}><ToastProvider><MemoryRouter><MastersPage kind={kind} /></MemoryRouter></ToastProvider></QueryClientProvider>);

beforeEach(() => { cleanup(); useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: ADMIN }); });
afterEach(() => vi.restoreAllMocks());

describe("Categories page", () => {
  it("lists names, descriptions, product counts and Active / Inactive badges", async () => {
    serveMasters([]); mountMasters("categories");
    const rows = await screen.findAllByTestId("master-row");
    expect(rows).toHaveLength(3);
    expect(within(rows[0]).getByText("Packaged Drinking Water")).toBeTruthy();
    expect(within(rows[0]).getByText("Bottled water")).toBeTruthy();
    expect(within(rows[0]).getByText("4")).toBeTruthy();
    expect(within(rows[0]).getByText("Active")).toBeTruthy();
    expect(within(rows[2]).getByText("Inactive")).toBeTruthy();
    expect(within(rows[2]).getByText("No description")).toBeTruthy();
  });
  it("search and the status filter narrow the list", async () => {
    serveMasters([]); mountMasters("categories");
    await screen.findAllByTestId("master-row");
    fireEvent.change(screen.getByPlaceholderText(/search categories/i), { target: { value: "soft" } });
    expect(screen.getAllByTestId("master-row")).toHaveLength(1);
    fireEvent.change(screen.getByPlaceholderText(/search categories/i), { target: { value: "" } });
    fireEvent.click(screen.getByRole("button", { name: /^Inactive/ }));
    const rows = screen.getAllByTestId("master-row");
    expect(rows).toHaveLength(1); expect(within(rows[0]).getByText("Energy Drinks")).toBeTruthy();
  });
  it("Edit opens the form with the current values and saves with PUT; Add saves with POST", async () => {
    const calls: { url: string; method: string; body?: string }[] = []; serveMasters(calls); mountMasters("categories");
    await screen.findAllByTestId("master-row");
    fireEvent.click(screen.getByRole("button", { name: "Edit Soft Drinks" }));
    const name = await screen.findByLabelText(/^Name/) as HTMLInputElement; expect(name.value).toBe("Soft Drinks");
    fireEvent.change(name, { target: { value: "Fizzy Drinks" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT" && c.url.endsWith(`/masters/categories/${id(31)}`) && c.body?.includes("Fizzy Drinks"))).toBe(true));
    fireEvent.click(await screen.findByRole("button", { name: /Add category/ }));
    fireEvent.change(await screen.findByLabelText(/^Name/), { target: { value: "Cola" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.body?.includes("Cola"))).toBe(true));
  });
});

describe("Brands page", () => {
  it("shows brand, category, manufacturer, product count and status together", async () => {
    serveMasters([]); mountMasters("brands");
    const rows = await screen.findAllByTestId("master-row");
    expect(rows).toHaveLength(2);
    expect(within(rows[0]).getByText("Bisleri")).toBeTruthy();
    expect(within(rows[0]).getByText("Packaged Drinking Water")).toBeTruthy();
    expect(within(rows[0]).getByText("Kali")).toBeTruthy();
    expect(within(rows[0]).getByText("4")).toBeTruthy();
    expect(within(rows[0]).getByText("Active")).toBeTruthy();
  });
  it("a new brand cannot be saved without a category and a manufacturer (rule unchanged)", async () => {
    serveMasters([]); mountMasters("brands");
    fireEvent.click(await screen.findByRole("button", { name: /Add brand/ }));
    fireEvent.change(await screen.findByLabelText(/^Name/), { target: { value: "Tilo" } });
    expect((screen.getByRole("button", { name: "Save" }) as HTMLButtonElement).disabled).toBe(true);
  });
  it("search filters by brand name", async () => {
    serveMasters([]); mountMasters("brands");
    await screen.findAllByTestId("master-row");
    fireEvent.change(screen.getByPlaceholderText(/search brands/i), { target: { value: "spri" } });
    expect(screen.getAllByTestId("master-row")).toHaveLength(1);
  });
});

const stockRow = (over: Record<string, unknown> = {}) => ({
  productId: id(1), productCode: "BIS-1", productName: "Bisleri 1L", brand: "Bisleri", category: "Packaged Drinking Water", locationId: id(900), location: "Main godown", piecesPerCase: 12, cases: 10, loosePieces: 0, totalPieces: 120, status: "IN_STOCK",
  lowStockAt: 24, lastMovementAt: null, pendingInwardPieces: 0, pendingOutPieces: 0, reservedPieces: 0, damagedPieces: 0, availablePieces: 120, loadedPieces: 0, soldPieces: 0, returnedPieces: 0, openingPieces: 0, remainingPieces: 0, imageFileId: id(500), ...over,
});
function serveStock(items: unknown[]) {
  vi.spyOn(globalThis, "fetch").mockImplementation(async input => {
    const u = String(input);
    if (u.includes("/files/download-urls")) { const ids = new URL(u, "http://x").searchParams.get("ids")?.split(",") ?? []; return json({ items: ids.map(i => ({ fileId: i, url: `http://f.fake/${i}.png`, expiresInSeconds: 3600 })), missing: [] }); }
    if (u.includes("/products")) return json([]);
    return json({ items, total: items.length, summary: { products: items.length, outOfStock: 0, low: 0, totalPieces: 1 }, categories: [] });
  });
}
const mountStock = () => render(<QueryClientProvider client={qc()}><ToastProvider><MemoryRouter><GodownStockPage /></MemoryRouter></ToastProvider></QueryClientProvider>);

describe("Godown Stock cards", () => {
  it("clicking the product picture opens the centred lightbox; the X, Escape and an outside click close it", async () => {
    serveStock([stockRow()]); mountStock();
    const open = async () => fireEvent.click(await screen.findByRole("button", { name: "View picture of Bisleri 1L" }));
    await open();
    const dlg = await screen.findByRole("dialog", { name: /Picture: Bisleri 1L/ });
    expect(within(dlg).getByRole("button", { name: "Close picture" })).toBeTruthy();
    fireEvent.click(within(dlg).getByRole("button", { name: "Close picture" })); await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    await open(); await screen.findByRole("dialog"); fireEvent.keyDown(window, { key: "Escape" }); await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    await open(); fireEvent.click(await screen.findByRole("dialog")); await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
  });
  it("opening the picture does not open the product stock details", async () => {
    serveStock([stockRow()]); mountStock();
    fireEvent.click(await screen.findByRole("button", { name: "View picture of Bisleri 1L" }));
    await screen.findByRole("dialog", { name: /Picture:/ });
    expect(screen.queryByText("View movements")).toBeNull();
  });
  it("the alert threshold is a highlighted chip with the unchanged quantity text", async () => {
    serveStock([stockRow({ lowStockAt: 24 })]); mountStock();
    const chip = await screen.findByTestId("alert-threshold");
    expect(chip.className).toContain("x-sc-threshold");
    expect(chip.textContent).toContain("Alert threshold");
    expect(chip.textContent).toContain("2 cases");
  });
  it("brand and category tags carry their mapped colours, and unknown names fall back to neutral", async () => {
    serveStock([stockRow(), stockRow({ productId: id(2), productName: "Mystery Cola", brand: "Zorro", category: "Odd Things", imageFileId: null })]); mountStock();
    const b = (await screen.findByText("Bisleri")).closest(".x-sc-tag") as HTMLElement, c = (await screen.findByText("Packaged Drinking Water")).closest(".x-sc-tag") as HTMLElement;
    const hex = (v: string) => v.toLowerCase();
    const rgb = (h: string) => { const n = parseInt(h.slice(1), 16); return `rgb(${n >> 16}, ${(n >> 8) & 255}, ${n & 255})`; };
    expect(b.style.color).toBe(rgb(hex(brandTint("Bisleri").fg)));
    expect(c.style.borderColor).toBe(rgb(hex(categoryTint("Packaged Drinking Water").accent)));
    expect(b.className).not.toBe(c.className);
    const z = (await screen.findByText("Zorro")).closest(".x-sc-tag") as HTMLElement;
    expect(z.style.color).toBe(rgb(hex(brandTint("Zorro").fg)));
    expect(brandTint("Zorro")).toBe(brandTint("anything else unknown"));
  });
});

describe("Products page cards", () => {
  const prod = (n: number, name: string, over: Record<string, unknown> = {}) => ({
    id: id(n), productCode: `PC-${n}`, name, description: null, barcode: null, status: "APPROVED", categoryId: id(30), category: "Packaged Drinking Water", brandId: id(10), brand: "Bisleri", manufacturerId: id(20), manufacturer: "Kali", imageFileId: null,
    piecesPerCase: 12, pieceMrp: "20.00", caseMrp: "240.00", retailerCasePrice: "200.00", priceEffectiveFrom: null, hsnCode: null, taxRate: "0.00", packaging: { piecesPerCase: 12, halfCasePieces: null, quarterCasePieces: null }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null, ...over });
  it("shows the four price values from the API, separate coloured brand and category tags, and the same colours as Godown Stock", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json([prod(1, "Bisleri 1L"), prod(2, "Mystery 500ml", { brand: "Zorro", category: "Odd Things", piecesPerCase: 24, pieceMrp: "15.50", caseMrp: "372.00", retailerCasePrice: "300.00" })]));
    render(<QueryClientProvider client={qc()}><ToastProvider><MemoryRouter><ProductsPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
    const li = (await screen.findByText("Bisleri 1L")).closest("li")!;
    const dd = (l: string) => within(li).getByText(l).parentElement!.querySelector("dd")!.textContent;
    expect([dd("Pieces / case"), dd("Piece MRP"), dd("Case MRP"), dd("Retailer price / case")]).toEqual(["12", "₹20.00", "₹240.00", "₹200.00"]);
    const brand = li.querySelector(".x-sc-tag.brand") as HTMLElement, cat = li.querySelector(".x-sc-tag.cat") as HTMLElement;
    expect(brand.textContent).toBe("Bisleri"); expect(cat.textContent).toBe("Packaged Drinking Water"); expect(brand).not.toBe(cat);
    const rgb = (h: string) => { const n = parseInt(h.slice(1), 16); return `rgb(${n >> 16}, ${(n >> 8) & 255}, ${n & 255})`; };
    expect(brand.style.color).toBe(rgb(brandTint("Bisleri").fg)); expect(cat.style.borderColor).toBe(rgb(categoryTint("Packaged Drinking Water").accent));
    const other = (await screen.findByText("Mystery 500ml")).closest("li")!;
    expect((other.querySelector(".x-sc-tag.brand") as HTMLElement).style.color).toBe(rgb(brandTint("Zorro").fg));
    expect(within(other).getByText("₹372.00")).toBeTruthy();
  });
  it("keeps search, status filter, category and brand filters, refresh and Add product", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json([prod(1, "Bisleri 1L")]));
    render(<QueryClientProvider client={qc()}><ToastProvider><MemoryRouter><ProductsPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
    await screen.findByText("Bisleri 1L");
    for (const n of [/Search name, code/i]) expect(screen.getByPlaceholderText(n)).toBeTruthy();
    expect(screen.getByLabelText("Filter by category")).toBeTruthy(); expect(screen.getByLabelText("Filter by brand")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Refresh products" })).toBeTruthy(); expect(screen.getByText("Add product")).toBeTruthy(); expect(screen.getByRole("button", { name: /^Pending/ })).toBeTruthy();
  });
});
