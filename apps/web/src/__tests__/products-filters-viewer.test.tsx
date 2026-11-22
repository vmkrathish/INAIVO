import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { AgencyCardPage } from "../features/agency/AgencyCardPage.tsx";
import { ProductsPage } from "../features/catalogue/ProductsPage.tsx";
import { ToastProvider, forgetPictureLinks } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const base = { description: null, barcode: null, status: "APPROVED", manufacturerId: null, manufacturer: null, piecesPerCase: 12, pieceMrp: "10.00", caseMrp: "120.00", retailerCasePrice: "100.00", priceEffectiveFrom: null, hsnCode: null, taxRate: "5.00",
  packaging: { piecesPerCase: 12, halfCasePieces: 6, quarterCasePieces: 3 }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null };
const P = (n: number, name: string, cat: string | null, brand: string | null, img = true) => ({ ...base, id: U(n), productCode: `P${n}`, name, categoryId: cat ? U(100 + cat.charCodeAt(0)) : null, category: cat, brandId: brand ? U(200 + brand.charCodeAt(0)) : null, brand,
  imageFileId: img ? U(900 + n) : null });
const LIST = [P(1, "Almond Biscuit", "Biscuits", "Britannia"), P(2, "Cream Biscuit", "Biscuits", "Parle"), P(3, "Dark Soap", "Soap", "Parle"), P(4, "Eco Soap", "Soap", "Lifebuoy", false)];
const LOGO = U(777);
let calls: string[];
const names = () => Array.from(document.querySelectorAll(".x-pcard-name")).map(e => e.textContent);
const as = (role: string, perms: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: U(1), fullName: "T", email: null, phone: "9", role, permissions: perms, mustChangePassword: false } } as never);
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><ProductsPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
const pick = (label: string, text: string) => fireEvent.change(screen.getByLabelText(label), { target: { value: Array.from((screen.getByLabelText(label) as HTMLSelectElement).options).find(o => o.text === text)!.value } });

beforeEach(() => {
  cleanup(); forgetPictureLinks(); try { localStorage.clear(); } catch { /* none */ } calls = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async raw => {
    const url = String(raw); calls.push(url.replace(/^.*\/api\/v1/, ""));
    if (url.includes("/products?") || url.endsWith("/products")) return json(LIST);
    if (url.includes("/inventory/availability")) return json([]);
    if (url.includes("/agency/profile")) return json({ displayName: "SRS Agency", legalName: "", ownerName: null, logoFileId: LOGO, phone: "9", city: "Sankari" });
    const m = url.match(/download-urls\?ids=([0-9a-f,-]+)/);
    if (m) return json({ items: m[1].split(",").map(id => ({ fileId: id, url: `https://f.example/${id}.png`, expiresInSeconds: 3600 })), missing: [] });
    return json({});
  });
});
afterEach(() => vi.restoreAllMocks());

describe.each([["ADMIN", ["product:write", "inventory:read"]], ["OFFICE_STAFF", ["product:write", "inventory:read"]], ["SALESMAN", ["inventory:read"]], ["CUSTOMER", []]])("product filters as %s", (role, perms) => {
  it("filters by category, by brand and by both, with All, Clear filters and no extra requests", async () => {
    as(role, perms); mount();
    await waitFor(() => expect(names()).toEqual(["Almond Biscuit", "Cream Biscuit", "Dark Soap", "Eco Soap"]));
    const before = calls.filter(c => c.startsWith("/products")).length;
    pick("Filter by category", "Soap");
    expect(names()).toEqual(["Dark Soap", "Eco Soap"]);
    pick("Filter by brand", "Parle");
    expect(names()).toEqual(["Dark Soap"]);
    expect(screen.getByLabelText("Selected filters").textContent).toMatch(/Category: Soap.*Brand: Parle/);
    fireEvent.click(screen.getByRole("button", { name: "Clear filters" }));
    expect(names().length).toBe(4);
    pick("Filter by brand", "Parle"); expect(names()).toEqual(["Cream Biscuit", "Dark Soap"]);
    pick("Filter by brand", "All brands"); expect(names().length).toBe(4);
    expect(calls.filter(c => c.startsWith("/products")).length).toBe(before);
  });
  it("offers only combinations that exist", async () => {
    as(role, perms); mount(); await waitFor(() => expect(names().length).toBe(4));
    pick("Filter by category", "Biscuits");
    expect(Array.from((screen.getByLabelText("Filter by brand") as HTMLSelectElement).options).map(o => o.text)).toEqual(["All brands", "Britannia", "Parle"]);
  });
});

describe("full-screen picture viewer", () => {
  it("opens from a product picture, zooms, and closes with the X, Esc and a tap outside", async () => {
    as("ADMIN", ["product:write"]); mount();
    const open = await screen.findByRole("button", { name: "View picture of Almond Biscuit" });
    expect(screen.queryByRole("button", { name: "View picture of Eco Soap" })).toBeNull();
    fireEvent.click(open);
    const dlg = await screen.findByRole("dialog"), img = await within(dlg).findByRole("img") as HTMLImageElement;
    expect(img.src).toMatch(/f\.example/);
    fireEvent.click(within(dlg).getByRole("button", { name: "Zoom in" })); expect(img.dataset.zoom).toBe("1.5");
    fireEvent.click(within(dlg).getByRole("button", { name: "Reset zoom" })); expect(img.dataset.zoom).toBe("1");
    fireEvent.doubleClick(img); expect(img.dataset.zoom).toBe("2.5");
    fireEvent.doubleClick(img); expect(img.dataset.zoom).toBe("1");
    fireEvent.click(within(dlg).getByRole("button", { name: "Close picture" })); await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    fireEvent.click(open); fireEvent.keyDown(window, { key: "Escape" }); await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    fireEvent.click(open); const d2 = await screen.findByRole("dialog"); fireEvent.click(d2); await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
  });
});

describe.each([["ADMIN"], ["OFFICE_STAFF"], ["SALESMAN"], ["CUSTOMER"]])("agency card as %s", role => {
  it("opens the agency logo in the viewer; the viewer shows the logo's current link", async () => {
    as(role, []);
    render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter><AgencyCardPage /></MemoryRouter></QueryClientProvider>);
    fireEvent.click(await screen.findByRole("button", { name: "View picture of SRS Agency logo" }));
    const dlg = await screen.findByRole("dialog");
    expect(((await within(dlg).findByRole("img")) as HTMLImageElement).src).toContain(LOGO);
    fireEvent.click(within(dlg).getByRole("button", { name: "Close picture" }));
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
  });
});
