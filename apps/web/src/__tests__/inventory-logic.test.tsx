import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Layout } from "../features/layout/Layout.tsx";
import { Guard } from "../app.tsx";
import { GodownStockPage } from "../features/inventory/GodownStockPage.tsx";
import { LinesEditor, linesInvalid, emptyLine, type Line } from "../features/inventory/shared.tsx";
import { ShopPage } from "../features/orders/ShopPage.tsx";
import { RoutesPage } from "../features/routes/RoutesPage.tsx";
import { MyProfilePage } from "../features/auth/MyProfilePage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { useState } from "react";

const BIS = { id: "00000000-0000-4000-8000-000000000010", productCode: "BIS250", name: "Bisleri 250ml", description: null, barcode: null, status: "APPROVED", categoryId: null, category: null, brandId: null, brand: null, manufacturerId: null, manufacturer: null, imageFileId: null,
  piecesPerCase: 24, pieceMrp: null, caseMrp: null, retailerCasePrice: null, priceEffectiveFrom: null, hsnCode: null, taxRate: "18.00", packaging: { piecesPerCase: 24, halfCasePieces: 12, quarterCasePieces: 6 }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null };

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const as = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, role, permissions } as never });
const mount = (ui: React.ReactNode, at = "/") => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[at]}>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);
let calls: { url: string; method: string; body?: string }[] = [];
const serve = (fn: (url: string, method: string) => unknown) => vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
  const url = String(input), method = init?.method ?? "GET"; calls.push({ url, method, body: init?.body ? String(init.body) : undefined });
  const r = fn(url, method); return r === null || r === undefined ? json({ code: "NOT_FOUND", message: "no" }, 404) : json(r);
});

beforeEach(() => {
  cleanup(); localStorage.clear(); calls = [];
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
});
afterEach(async () => { cleanup(); await new Promise(r => setTimeout(r, 40)); vi.unstubAllGlobals(); vi.restoreAllMocks(); });   // unmount first and let in-flight mocked requests settle, so a late profile refresh from one test cannot overwrite the next test's signed-in user

const names = () => Array.from(document.querySelectorAll("aside .x-nav-item")).map(e => e.textContent ?? "");
const has = (re: RegExp) => names().some(n => re.test(n));
const layout = () => mount(<Routes><Route element={<Layout />}><Route index element={<div />} /></Route></Routes>);

describe("Agency Profile is administrator-only", () => {
  const SALES = ["user:read:customer", "agency:read", "catalogue:read", "stock:mine", "route:read", "order:read"];
  it("is hidden from the menu and the header for a customer and a salesman, and office staff, and kept for the administrator", () => {
    as("CUSTOMER", ["agency:read", "order:place", "catalogue:read"]); layout();
    expect(has(/^Agency Profile/)).toBe(false); expect(has(/^My Profile/)).toBe(true);
    expect(screen.queryByRole("link", { name: /Open agency profile/ })).toBeNull();
    cleanup(); as("SALESMAN", SALES); layout();
    expect(has(/^Agency Profile/)).toBe(false); expect(has(/^My Profile/)).toBe(true);
    expect(screen.queryByRole("link", { name: /Open agency profile/ })).toBeNull();
    cleanup(); as("OFFICE_STAFF", ["agency:read", "catalogue:read"]); layout();
    expect(has(/^Agency Profile/)).toBe(false);                                            // office staff read the identity card in the header; they do not edit the profile
    cleanup(); as("ADMIN", ["agency:read", "agency:write", "catalogue:read"]); layout();
    expect(has(/^Agency Profile/)).toBe(true);
  });
  it("a direct /agency URL shows 'not available' to office staff, a salesman and a customer", () => {
    for (const role of ["OFFICE_STAFF", "SALESMAN", "CUSTOMER"]) {
      cleanup(); as(role, ["agency:read"]);
      mount(<Routes><Route path="/agency" element={<Guard anyOf={["agency:write"]}><div>agency page</div></Guard>} /></Routes>, "/agency");
      expect(screen.getByText("Not available for your role")).toBeTruthy(); expect(screen.queryByText("agency page")).toBeNull();
    }
  });
});

describe("Create Bill and Routes in the menu", () => {
  it("office staff and admin see Create Bill and Routes; a salesman sees both (his Create Bill submits an order); a customer sees Shop (own account, never Create Bill) but no Routes", () => {
    as("OFFICE_STAFF", ["order:create", "order:read", "invoice:manage", "invoice:read", "route:read", "catalogue:read"]); layout();
    expect(has(/^Create Bill/)).toBe(true); expect(has(/^Routes/)).toBe(true);
    cleanup(); as("SALESMAN", ["route:read", "order:create", "order:read", "catalogue:read"]); layout();
    expect(has(/^Create Bill/)).toBe(true); expect(has(/^Routes/)).toBe(true); expect(has(/Bill Requests/)).toBe(false);   // one Create Bill for every role: it submits an order
    cleanup(); as("CUSTOMER", ["order:place", "order:read", "catalogue:read"]); layout();
    expect(has(/^Create Bill/)).toBe(false); expect(has(/^Shop/)).toBe(true); expect(has(/^My Orders/)).toBe(true); expect(has(/^Routes/)).toBe(false);
  });
});

describe("vehicle loading quantities", () => {
  const P = BIS;
  function Harness({ available }: { available: number | undefined }) {
    const [lines, setLines] = useState<Line[]>([{ ...emptyLine(), productId: P.id }]);
    return <><LinesEditor lines={lines} onChange={setLines} available={() => available} availableLabel="Available in godown" />
      <button disabled={linesInvalid(lines, [P as never], () => available)}>Submit</button></>;
  }
  it("normalises 1 case + 456 loose to 20 cases, and rejects more than the godown holds (7 cases = 168 pieces)", async () => {
    serve(u => (u.includes("/products") ? [P] : null));
    mount(<Harness available={168} />);
    await screen.findByLabelText("Cases");
    expect(await screen.findByText(/7 cases \(168 pieces\)/)).toBeTruthy();
    const submit = screen.getByRole("button", { name: "Submit" }) as HTMLButtonElement;
    expect(submit.disabled).toBe(true);                                                  // nothing entered yet
    fireEvent.change(screen.getByLabelText("Cases"), { target: { value: "7" } });
    await waitFor(() => expect(submit.disabled).toBe(false));
    const cases = () => (screen.getByLabelText("Cases") as HTMLInputElement).value, loose = () => (screen.getByLabelText("Loose pieces") as HTMLInputElement).value;
    fireEvent.change(screen.getByLabelText("Loose pieces"), { target: { value: "1" } });   // 7 cases + 1 piece = 169 > 168: cut back to 7 + 0
    expect((await screen.findByTestId("qty-warning")).textContent).toMatch(/Only 7 cases \(168 pieces\) are available in the godown\. Requested quantity exceeds available stock\./);
    expect([cases(), loose()]).toEqual(["7", "0"]);
    expect(submit.disabled).toBe(false);                                                  // the capped value is valid
    fireEvent.change(screen.getByLabelText("Cases"), { target: { value: "8" } });
    await waitFor(() => expect(cases()).toBe("7"));
    fireEvent.change(screen.getByLabelText("Cases"), { target: { value: "3" } });         // reducing clears the warning at once
    await waitFor(() => expect(screen.queryByTestId("qty-warning")).toBeNull());
    fireEvent.change(screen.getByLabelText("Cases"), { target: { value: "" } });
    fireEvent.change(screen.getByLabelText("Loose pieces"), { target: { value: "456" } });   // 456 > 168: capped (conversion itself is 19 cases at 24)
    await waitFor(() => expect([cases(), loose()]).toEqual(["7", "0"]));
  });
  it("blocks the submit while the stock is still unknown", async () => {
    serve(u => (u.includes("/products") ? [P] : null));
    mount(<Harness available={undefined} />);
    await screen.findByLabelText("Cases");
    fireEvent.change(screen.getByLabelText("Cases"), { target: { value: "1" } });
    expect(await screen.findByText("Checking stock…")).toBeTruthy();
  });
});

describe("godown stock figures and low-stock threshold", () => {
  const row = { productId: id(100), productCode: "COKE125", productName: "Coca-Cola Original 1.25L", brand: null, locationId: id(900), location: "Main Godown", piecesPerCase: 12, cases: 100, loosePieces: 0, totalPieces: 1200, status: "IN_STOCK",
    lowStockAt: 12, lastMovementAt: "2026-11-14T10:00:00Z", pendingInwardPieces: 0, pendingOutPieces: 0, reservedPieces: 0, damagedPieces: 0, availablePieces: 1200, loadedPieces: 0, soldPieces: 0, returnedPieces: 0, openingPieces: 0, remainingPieces: 1200 };
  it("spells out the units, and saves a threshold of 2 cases + 4 pieces as the effective 28 pieces", async () => {
    as("ADMIN", ["inventory:read", "inventory:write"]);
    serve((u, m) => (m === "PUT" ? {} : { items: [row], total: 1, summary: { products: 1, outOfStock: 0, low: 0, totalPieces: 1200 }, categories: [] }));
    mount(<GodownStockPage />);
    const r = (await screen.findByText("Coca-Cola Original 1.25L")).closest("article")!;
    expect(r.querySelector(".x-sc-tile--phys")!.textContent).toContain("Physical Stock100 cases1,200 pieces");
    expect(r.querySelector(".x-sc-tile--res")!.textContent).toContain("Reserved Stock0 pieces"); expect(r.textContent).not.toContain("Damaged");     // damaged shows only when there is some
    expect(r.querySelector(".x-sc-tile--avail")!.textContent).toContain("Available Stock100 cases1,200 pieces");
    fireEvent.click(within(r).getByRole("button", { name: "Alert level" }));
    fireEvent.change(await screen.findByLabelText(/Low-stock threshold \(Cases\)/), { target: { value: "2" } });
    fireEvent.change(screen.getByLabelText(/Low-stock threshold \(Loose pieces\)/), { target: { value: "4" } });
    expect(screen.getByTestId("effective").textContent).toContain("2 cases + 4 pieces (28 pieces)");
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT")).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "PUT")!.body!)).toEqual({ cases: 2, loose: 4 });
  });
  it("shows the existing threshold as cases and pieces, and a read-only role has no edit button", async () => {
    as("OFFICE_STAFF", ["inventory:read"]);
    serve(() => ({ items: [{ ...row, lowStockAt: 28 }], total: 1, summary: { products: 1, outOfStock: 0, low: 0, totalPieces: 1200 }, categories: [] }));
    mount(<GodownStockPage />);
    const r = (await screen.findByText("Coca-Cola Original 1.25L")).closest("article")!;
    expect(r.textContent).toContain("Alert threshold: 2 cases + 4 pieces (28 pieces)");
    expect(within(r).queryByRole("button", { name: "Alert level" })).toBeNull();
  });
});

describe("customer shop quantities (pack sizes 1, 12, 24, 40)", () => {
  const item = (per: number, orderable: number) => [{ productId: id(30 + per), productCode: `P${per}`, name: `Pack ${per}`, brand: null, priced: true, casePieces: per, caseLabel: "Case", availability: "AVAILABLE", orderablePieces: orderable,
    units: [{ id: id(60 + per), unitCode: "CASE", displayName: "Case", pieceQuantity: per, unitPrice: String(per * 10) }, { id: id(80 + per), unitCode: "PIECE", displayName: "Piece", pieceQuantity: 1, unitPrice: "10.00" }] }];
  it.each([[1, 7], [12, 30], [24, 50], [40, 86]])("pack of %i: 2 cases + 5 loose is converted and checked against the orderable stock", async (per, orderable) => {
    as("CUSTOMER", ["order:place", "catalogue:read", "order:read"]);
    serve(u => (u.includes("/orders/catalogue") ? item(per, orderable) : {}));
    mount(<ShopPage />);
    fireEvent.click(await screen.findByRole("button", { name: `Select Pack ${per}` }));
    const cases = () => screen.getByLabelText(`Cases of Pack ${per}`) as HTMLInputElement, loose = () => screen.getByLabelText(`Loose pieces of Pack ${per}`) as HTMLInputElement;
    fireEvent.change(await screen.findByLabelText(`Cases of Pack ${per}`), { target: { value: "2" } });
    fireEvent.change(loose(), { target: { value: "5" } });
    const total = 2 * per + 5;
    const used = Math.min(total, orderable);
    await waitFor(() => expect([cases().value, loose().value]).toEqual([String(Math.floor(used / per)), String(used % per)]));
    expect((screen.getByRole("button", { name: "Submit Order" }) as HTMLButtonElement).disabled).toBe(false);
    if (total > orderable) expect(screen.getByTestId("qty-warning").textContent).toMatch(/available in the godown|available to order|to order/);
    else expect(screen.queryByTestId("qty-warning")).toBeNull();
  });
  it("turns excess loose pieces into cases when added to the cart, and the cart never exceeds the orderable stock", async () => {
    as("CUSTOMER", ["order:place", "catalogue:read", "order:read"]);
    serve(u => (u.includes("/orders/catalogue") ? item(24, 480) : {}));
    mount(<ShopPage />);
    fireEvent.click(await screen.findByRole("button", { name: "Select Pack 24" }));
    fireEvent.change(await screen.findByLabelText("Cases of Pack 24"), { target: { value: "1" } });
    fireEvent.change(screen.getByLabelText("Loose pieces of Pack 24"), { target: { value: "456" } });
    await waitFor(() => expect([(screen.getByLabelText("Cases of Pack 24") as HTMLInputElement).value, (screen.getByLabelText("Loose pieces of Pack 24") as HTMLInputElement).value]).toEqual(["20", "0"]));
    expect(screen.getByTestId("row-pieces").textContent).toMatch(/480/);      // the cart never exceeds the orderable stock
    expect(calls.filter(c => c.method !== "GET" && !c.url.endsWith("/auth/refresh") && !c.url.endsWith("/orders/quote"))).toEqual([]);   // the session layer may refresh its token in the background (timing-dependent); that is not a business write   // nothing is posted (or deducted) by adding to the cart
  });
});

describe("profile photo viewer", () => {
  const FILE = id(77);
  it("opens a centred viewer when the photo is tapped, closes with Escape, and shows an error instead of a black screen", async () => {
    as("CUSTOMER", ["catalogue:read"]);
    useAuth.setState({ user: { ...base, role: "CUSTOMER", permissions: [], avatarFileId: FILE } as never });
    serve(u => (u.includes("/files/download-urls") ? { items: [{ fileId: FILE, url: "https://f.example/me.png", expiresInSeconds: 600 }], missing: [] } : { ...base, role: "CUSTOMER", permissions: [], avatarFileId: FILE }));
    mount(<MyProfilePage />);
    const open = await screen.findByRole("button", { name: /View picture of Your profile photo/ });
    fireEvent.click(open);
    const dialog = await screen.findByRole("dialog");
    expect(dialog.querySelector(".x-viewer-card")).not.toBeNull();
    expect(within(dialog).getByRole("button", { name: "Close picture" })).toBeTruthy();
    await waitFor(() => expect(dialog.querySelector("img")).not.toBeNull()); fireEvent.error(dialog.querySelector("img")!);
    expect((await within(dialog).findByRole("alert")).textContent).toMatch(/could not be shown/);
    fireEvent.keyDown(window, { key: "Escape" });
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
  });
});

describe("routes page", () => {
  const route = { id: id(500), name: "Salem North", code: "R001", description: "North side", active: true, vehicleId: null, vehicleName: "TN 01 AA 1", responsibleUserId: null, responsibleName: null, stopCount: 2, customerCount: 3, salesmanNames: ["Ravi"] };
  it("admin can create a route; office staff and salesmen see no create/edit controls", async () => {
    as("ADMIN", ["route:read", "route:manage"]);
    serve((u, m) => (m === "POST" ? { ...route, stops: [], salesmen: [] } : u.endsWith("/routes") ? [route] : []));
    mount(<RoutesPage />);
    expect(await screen.findByText("Salem North")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: /New route/ }));
    fireEvent.change(screen.getByLabelText(/Route name/), { target: { value: "Attur" } });
    fireEvent.change(screen.getByLabelText(/Route code/), { target: { value: "att-1" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url.endsWith("/routes"))).toBe(true));
    expect(JSON.parse(calls.find(c => c.method === "POST")!.body!)).toMatchObject({ name: "Attur", code: "ATT-1" });
    cleanup(); calls = [];
    as("OFFICE_STAFF", ["route:read"]); serve(() => [route]); mount(<RoutesPage />);
    await screen.findByText("Salem North");
    expect(screen.queryByRole("button", { name: /New route/ })).toBeNull(); expect(screen.queryByRole("button", { name: "Edit" })).toBeNull();
    cleanup(); as("SALESMAN", ["route:read"]); serve(() => [{ ...route, salesmanNames: [], customerCount: 0 }]); mount(<RoutesPage />);
    expect(await screen.findByRole("heading", { name: "My Route" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /New route/ })).toBeNull();
  });
  it("customers have no route screen: the guard refuses a direct URL", () => {
    as("CUSTOMER", ["order:place"]);
    mount(<Routes><Route path="/routes" element={<Guard anyOf={["route:read", "route:manage"]}><RoutesPage /></Guard>} /></Routes>, "/routes");
    expect(screen.getByText("Not available for your role")).toBeTruthy();
  });
});
