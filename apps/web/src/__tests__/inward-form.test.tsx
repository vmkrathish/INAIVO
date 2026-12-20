import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { StockInwardPage } from "../features/inventory/StockInwardPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const USER = { id: id(2), fullName: "Office", email: null, phone: "9000000002", role: "OFFICE_STAFF" as const, mustChangePassword: false, permissions: ["inventory:read", "inventory:write", "catalogue:read"] };
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><StockInwardPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
const prod = (n: number, name: string, per: number | null = 12) => ({
  id: id(n), productCode: `P${n}`, name, description: null, barcode: null, status: "APPROVED", categoryId: null, category: null, brandId: null, brand: null, manufacturerId: null, manufacturer: null, imageFileId: null, hsnCode: null, taxRate: "5.00",
  piecesPerCase: per, pieceMrp: "10.00", caseMrp: "90.00", retailerCasePrice: "80.00", priceEffectiveFrom: null, packaging: { piecesPerCase: per ?? 1, halfCasePieces: 5, quarterCasePieces: 3 }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null,
});
const PRODUCTS = [prod(100, "Sample Soap"), prod(101, "Blue Cola"), prod(102, "Loose Item", null), prod(103, "Green Tea")];
const created = { id: id(500), inwardNumber: "GRN-1", status: "PENDING", inwardDate: "2026-11-14T10:00:00Z", notes: null, supplierInvoiceNumber: null, documentFileId: null, supplierId: null, supplier: null, submittedBy: id(2), submittedByName: "Office", approvedBy: null, approvedByName: null, approvedAt: null, decisionNote: null, items: [] };

let posts: unknown[] = [], postStatus = 201;
beforeEach(() => {
  cleanup(); posts = []; postStatus = 201;
  useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: USER });
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const u = String(input);
    if (init?.method === "POST" && u.endsWith("/inventory/inwards")) { posts.push(JSON.parse(String(init.body))); return postStatus === 201 ? json(created, 201) : json({ code: "INTERNAL", message: "Server said no" }, 500); }
    if (u.includes("/products")) return json(PRODUCTS);
    if (u.includes("/suppliers")) return json([]);
    if (u.includes("/inventory/inwards/")) return json(created);
    return json({ items: [], total: 0 });
  });
});
afterEach(() => vi.restoreAllMocks());

const open = async () => { mount(); fireEvent.click((await screen.findAllByRole("button", { name: /New stock inward/ }))[0]!); await screen.findByTestId("inward-form"); };
const picker = async () => { fireEvent.click(screen.getAllByRole("button", { name: /^Add (more )?products$/ })[0]!); const pk = await screen.findByTestId("product-picker"); await within(pk).findByLabelText(/Sample Soap/); };
const inPicker = () => within(screen.getByTestId("product-picker"));
const tick = (name: RegExp) => fireEvent.click(inPicker().getByLabelText(name));
const addBtn = () => screen.getAllByRole("button").find(b => /^Add (\d+ products?|selected products)$/.test(b.textContent ?? ""))!;
const submit = () => screen.getByRole("button", { name: "Submit for approval" }) as HTMLButtonElement;
const confirm = () => screen.getByTestId("confirm-inward") as HTMLInputElement;
const cards = () => screen.queryAllByTestId("inward-card");
const fill = (card: HTMLElement, label: RegExp, v: string) => fireEvent.change(within(card).getByLabelText(label), { target: { value: v } });
const addAll = async (...names: RegExp[]) => { if (!screen.queryByTestId("inward-form")) await open(); await picker(); names.forEach(tick); fireEvent.click(addBtn()); await waitFor(() => expect(cards().length).toBeGreaterThan(0)); };

describe("Stock inward form: product picker", () => {
  it("starts empty with Submit and the confirmation disabled", async () => {
    await open();
    expect(screen.getByTestId("no-products")).toBeTruthy();
    expect(submit().disabled).toBe(true); expect(confirm().disabled).toBe(true);
    expect(screen.getByTestId("blockers").textContent).toMatch(/Add at least one product/);
  });

  it("the Add button is disabled at zero and counts one and many", async () => {
    await open(); await picker();
    expect((addBtn() as HTMLButtonElement).disabled).toBe(true);
    tick(/Sample Soap/); expect(screen.getByRole("button", { name: "Add 1 product" })).toBeTruthy();
    tick(/Blue Cola/); tick(/Green Tea/); expect(screen.getByRole("button", { name: "Add 3 products" })).toBeTruthy();
    tick(/Blue Cola/); expect(screen.getByRole("button", { name: "Add 2 products" })).toBeTruthy();   // deselect
    expect(screen.getByTestId("picked-count").textContent).toMatch(/2 selected/);
  });

  it("keeps selections while searching, then adds them all and closes the picker", async () => {
    await open(); await picker();
    tick(/Sample Soap/);
    fireEvent.change(screen.getByPlaceholderText(/Search products/), { target: { value: "cola" } });
    expect(inPicker().queryByLabelText(/Sample Soap/)).toBeNull();
    tick(/Blue Cola/);
    expect(screen.getByRole("button", { name: "Add 2 products" })).toBeTruthy();
    fireEvent.change(screen.getByPlaceholderText(/Search products/), { target: { value: "zzz" } });
    expect(screen.getByTestId("picker-empty")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Add 2 products" })).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Add 2 products" }));
    await waitFor(() => expect(screen.queryByTestId("product-picker")).toBeNull());
    expect(cards().map(c => c.getAttribute("aria-label"))).toEqual(["Sample Soap", "Blue Cola"]);
  });

  it("never lists a product twice and keeps what was typed when more are added", async () => {
    await addAll(/Sample Soap/);
    fill(cards()[0]!, /Cases received/, "2");
    await picker();
    const dup = inPicker().getByLabelText(/Sample Soap/) as HTMLInputElement;
    expect(dup.disabled).toBe(true); expect(dup.checked).toBe(true);
    tick(/Green Tea/); fireEvent.click(screen.getByRole("button", { name: "Add 1 product" }));
    await waitFor(() => expect(cards().length).toBe(2));
    expect((within(cards()[0]!).getByLabelText(/Cases received/) as HTMLInputElement).value).toBe("2");
  });

  it("removing one product leaves the others untouched", async () => {
    await addAll(/Sample Soap/, /Blue Cola/, /Green Tea/);
    fill(cards()[1]!, /Loose pieces received/, "5");
    fireEvent.click(screen.getByRole("button", { name: "Remove Sample Soap" }));
    expect(cards().map(c => c.getAttribute("aria-label"))).toEqual(["Blue Cola", "Green Tea"]);
    expect((within(cards()[0]!).getByLabelText(/Loose pieces received/) as HTMLInputElement).value).toBe("5");
    expect(screen.getByTestId("sum-products").textContent).toBe("2");
  });
});

describe("Stock inward form: quantities and summary", () => {
  it("cases only, loose only and combined all feed one summary; extra loose pieces become cases as before", async () => {
    await addAll(/Sample Soap/, /Blue Cola/, /Green Tea/);
    const [a, b, c] = cards() as HTMLElement[];
    fill(a!, /Cases received/, "2");                            // 24 pieces
    fill(b!, /Loose pieces received/, "7");                      // 7 pieces
    fill(c!, /Cases received/, "1"); fill(c!, /Loose pieces received/, "13");   // 13 loose at 12/case -> 2 cases + 1 loose = 25
    expect((within(c!).getByLabelText(/Cases received/) as HTMLInputElement).value).toBe("2");
    expect((within(c!).getByLabelText(/Loose pieces received/) as HTMLInputElement).value).toBe("1");
    expect(screen.getByTestId("sum-products").textContent).toBe("3");
    expect(screen.getByTestId("sum-cases").textContent).toBe("4");
    expect(screen.getByTestId("sum-loose").textContent).toBe("8");
    expect(screen.getByTestId("sum-pieces").textContent).toBe("56");
  });

  it("blocks zero, shows the reason, and allows a product with no case size only as loose pieces", async () => {
    await addAll(/Sample Soap/, /Loose Item/);
    expect(submit().disabled).toBe(true);
    expect(screen.getByTestId("blockers").textContent).toMatch(/Sample Soap: Enter a quantity greater than zero/);
    expect((within(cards()[1]!).getByLabelText(/Cases received/) as HTMLInputElement).disabled).toBe(true);
    fill(cards()[0]!, /Cases received/, "-3");                  // a minus sign is not a digit
    expect((within(cards()[0]!).getByLabelText(/Cases received/) as HTMLInputElement).value).not.toMatch(/-/);
  });

  it("rejects a malformed cost but accepts an empty one (recorded as 0)", async () => {
    await addAll(/Sample Soap/);
    fill(cards()[0]!, /Cases received/, "1");
    fill(cards()[0]!, /Cost per piece/, "1.2.3");
    expect(screen.getByTestId("blockers").textContent).toMatch(/enter the cost as a number/);
    fill(cards()[0]!, /Cost per piece/, "");
    expect(screen.getByTestId("blockers").textContent).toMatch(/Tick the confirmation/);
  });
});

describe("Stock inward form: confirmation and submit", () => {
  const ready = async () => { await addAll(/Sample Soap/, /Blue Cola/); fill(cards()[0]!, /Cases received/, "2"); fill(cards()[1]!, /Loose pieces received/, "3"); fill(cards()[1]!, /Cost per piece/, "12.50"); };

  it("stays disabled until the confirmation is ticked, and any edit un-ticks it", async () => {
    await ready();
    expect(submit().disabled).toBe(true);
    expect(confirm().checked).toBe(false); expect(confirm().disabled).toBe(false);
    fireEvent.click(confirm()); expect(submit().disabled).toBe(false);
    fill(cards()[0]!, /Cases received/, "3");
    expect(confirm().checked).toBe(false); expect(submit().disabled).toBe(true);
    fireEvent.click(confirm()); fireEvent.change(screen.getByLabelText(/Supplier invoice number/), { target: { value: "INV-9" } });
    expect(confirm().checked).toBe(false);
    fireEvent.click(confirm());
    fireEvent.click(screen.getByRole("button", { name: "Remove Blue Cola" }));
    expect(confirm().checked).toBe(false);
  });

  it("sends the unchanged payload to the existing endpoint and opens the new inward", async () => {
    await ready();
    expect(screen.getByText("I confirm that all product quantities and purchase details entered above are correct.")).toBeTruthy();
    fireEvent.click(confirm()); fireEvent.click(submit());
    await waitFor(() => expect(posts.length).toBe(1));
    expect(posts[0]).toEqual({ items: [{ productId: id(100), cases: 2, loose: 0, unitCost: 0 }, { productId: id(101), cases: 0, loose: 3, unitCost: 12.5 }], supplierId: null, supplierInvoiceNumber: null, notes: null });
  });

  it("a double click sends only one request", async () => {
    await ready(); fireEvent.click(confirm());
    fireEvent.click(submit()); fireEvent.click(submit());
    await waitFor(() => expect(posts.length).toBe(1));
    await new Promise(r => setTimeout(r, 50)); expect(posts.length).toBe(1);
  });

  it("shows a failure, keeps everything typed and allows another try", async () => {
    postStatus = 500; await ready(); fireEvent.click(confirm()); fireEvent.click(submit());
    expect(await screen.findByText(/Server said no/)).toBeTruthy();
    expect(cards().length).toBe(2); expect(confirm().checked).toBe(true);
    await waitFor(() => expect(submit().disabled).toBe(false));
    postStatus = 201; fireEvent.click(submit());
    await waitFor(() => expect(posts.length).toBe(2));
  });
});
