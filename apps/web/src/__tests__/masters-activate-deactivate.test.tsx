import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MastersPage } from "../features/catalogue/MastersPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

/** Activate / Deactivate on Categories, Brands and Manufacturers: confirmation, PUT payload, messages, inactive look, per-role controls. */
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const user = (role: "ADMIN" | "OFFICE_STAFF" | "SALESMAN" | "CUSTOMER", permissions: string[]) => ({ id: id(1), fullName: role, email: null, phone: "9000000001", role, mustChangePassword: false, permissions });
const ADMIN = user("ADMIN", ["product:write", "master:write", "master:deactivate", "catalogue:read"]);
const master = (n: number, name: string, over: Record<string, unknown> = {}) => ({ id: id(n), name, description: null, active: true, productCount: 0, manufacturerId: null, manufacturer: null, categoryId: null, category: null, ...over });
const qc = () => new QueryClient({ defaultOptions: { queries: { retry: false } } });

const DATA: Record<string, unknown[]> = {
  categories: [master(30, "Soft Drinks", { productCount: 9 }), master(31, "Energy Drinks", { active: false })],
  manufacturers: [master(20, "Kali", { productCount: 5 }), master(21, "Old Maker", { active: false })],
  brands: [master(10, "Sprite", { productCount: 7, categoryId: id(30), category: "Soft Drinks", manufacturerId: id(20), manufacturer: "Kali" }),
    master(11, "Blocked Brand", { categoryId: id(31), category: "Energy Drinks", manufacturerId: id(20), manufacturer: "Kali" }),
    master(12, "Retired", { active: false, categoryId: id(30), category: "Soft Drinks", manufacturerId: id(20), manufacturer: "Kali" })],
};
function serve(calls: { url: string; method: string; body?: string }[], failPut?: string) {
  vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
    const url = String(input), method = init?.method ?? "GET"; calls.push({ url, method, body: init?.body as string | undefined });
    if (method === "PUT") return failPut ? json({ code: "X", message: failPut }, 400) : json({ ...(DATA.categories[0] as object) });
    const kind = ["categories", "brands", "manufacturers"].find(k => url.includes(`/masters/${k}`));
    return json(kind ? DATA[kind] : []);
  });
}
const mount = (kind: "categories" | "brands" | "manufacturers") => render(<QueryClientProvider client={qc()}><ToastProvider><MemoryRouter><MastersPage kind={kind} /></MemoryRouter></ToastProvider></QueryClientProvider>);
beforeEach(() => { cleanup(); useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: ADMIN }); });
afterEach(() => vi.restoreAllMocks());

describe.each([["categories", "category", "Soft Drinks", "Energy Drinks"], ["brands", "brand", "Sprite", "Retired"], ["manufacturers", "manufacturer", "Kali", "Old Maker"]] as const)("%s", (kind, one, activeName, inactiveName) => {
  it("Deactivate asks first, explains the effect, then PUTs active=false and confirms", async () => {
    const calls: { url: string; method: string; body?: string }[] = []; serve(calls); mount(kind);
    fireEvent.click(await screen.findByRole("button", { name: `Deactivate ${activeName}` }));
    expect(await screen.findByText(`Deactivate this ${one}?`)).toBeTruthy();
    expect(screen.getByText(/no longer be available for new assignments/)).toBeTruthy();
    expect(screen.getByText(/Existing products and historical records will remain unchanged/)).toBeTruthy();
    expect(calls.some(c => c.method === "PUT")).toBe(false);                      // nothing is sent before the confirmation
    fireEvent.click(screen.getByRole("button", { name: "Deactivate" }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT")).toBe(true));
    const put = calls.find(c => c.method === "PUT")!;
    expect(put.url).toContain(`/masters/${kind}/`);
    expect(JSON.parse(put.body!)).toMatchObject({ name: activeName, active: false });
    expect(await screen.findByText(new RegExp(`${activeName} deactivated`))).toBeTruthy();
  });
  it("Cancel sends nothing; an inactive row shows Inactive, the not-available note and an Activate button that needs no confirmation", async () => {
    const calls: { url: string; method: string; body?: string }[] = []; serve(calls); mount(kind);
    fireEvent.click(await screen.findByRole("button", { name: `Deactivate ${activeName}` }));
    fireEvent.click(await screen.findByRole("button", { name: "Cancel" }));
    expect(calls.some(c => c.method === "PUT")).toBe(false);
    const row = screen.getAllByTestId("master-row").find(r => within(r).queryByText(inactiveName))!;
    expect(row.className).toContain("off");
    expect(within(row).getByText("Inactive")).toBeTruthy();
    expect(within(row).getByText(/Not available for new assignments/)).toBeTruthy();
    fireEvent.click(within(row).getByRole("button", { name: `Activate ${inactiveName}` }));
    await waitFor(() => expect(JSON.parse(calls.find(c => c.method === "PUT")!.body!)).toMatchObject({ name: inactiveName, active: true }));
    expect(await screen.findByText(/activated\. It can be used for new assignments again/)).toBeTruthy();
  });
  it("a refused change is shown as an error and nothing pretends to have worked", async () => {
    const calls: { url: string; method: string }[] = []; serve(calls, "Could not save."); mount(kind);
    fireEvent.click(await screen.findByRole("button", { name: `Deactivate ${activeName}` }));
    fireEvent.click(await screen.findByRole("button", { name: "Deactivate" }));
    expect(await screen.findByText("Could not save.")).toBeTruthy();
    expect(screen.queryByText(new RegExp(`${activeName} deactivated`))).toBeNull();
  });
});

describe("brand whose category is inactive", () => {
  it("is flagged and explained, so it is clear why new products cannot use it", async () => {
    serve([]); mount("brands");
    const row = (await screen.findAllByTestId("master-row")).find(r => within(r).queryByText("Blocked Brand"))!;
    expect(await within(row).findByText("Category inactive")).toBeTruthy();
    expect(within(row).getByText(/New products cannot use this brand until its category is active again/)).toBeTruthy();
    expect(within(screen.getAllByTestId("master-row").find(r => within(r).queryByText("Sprite"))!).queryByText("Category inactive")).toBeNull();
  });
});

describe("who sees the controls", () => {
  it("ADMIN gets Activate / Deactivate and the Active checkbox", async () => {
    serve([]); mount("categories");
    expect(await screen.findByRole("button", { name: "Deactivate Soft Drinks" })).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Edit Soft Drinks" }));
    expect(await screen.findByRole("checkbox", { name: /Active/ })).toBeTruthy();
  });
  it("OFFICE_STAFF can edit but gets no Activate / Deactivate and no Active checkbox (administrator only)", async () => {
    useAuth.setState({ user: user("OFFICE_STAFF", ["product:write", "master:write", "catalogue:read"]) }); serve([]); mount("categories");
    expect(await screen.findByRole("button", { name: "Edit Soft Drinks" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /^(Deactivate|Activate) / })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Edit Soft Drinks" }));
    expect(await screen.findByText("Edit category")).toBeTruthy();
    expect(screen.queryByRole("checkbox", { name: /Active/ })).toBeNull();
  });
  it.each([["SALESMAN"], ["CUSTOMER"]] as const)("%s sees no lists and no controls", async role => {
    useAuth.setState({ user: user(role, ["catalogue:read"]) }); serve([]); mount("categories");
    await waitFor(() => expect(screen.queryByRole("button", { name: /Deactivate|Activate|Edit/ })).toBeNull());
    expect(screen.queryAllByTestId("master-row")).toHaveLength(0);
  });
});
