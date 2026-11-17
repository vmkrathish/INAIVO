import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { UserFormPage } from "../features/users/UserFormPage.tsx";
import { useAuth } from "../lib/auth-store.ts";

// The real map needs a browser canvas. This stand-in exposes exactly the props the real picker receives (it gets NO address callback), so what is
// tested is the form: nothing a pin, the GPS button or the numbers do can reach the Address field.
vi.mock("../components/map/ShopLocationPicker.tsx", () => ({
  default: (p: { latitude: string; longitude: string; onChange: (a: string, b: string) => void } & Record<string, unknown>) => (
    <div data-testid="picker" data-props={Object.keys(p).sort().join(",")}>
      <span data-testid="picked">{p.latitude},{p.longitude}</span>
      <button type="button" onClick={() => p.onChange("13.082684", "80.270693")}>pin A</button>
      <button type="button" onClick={() => p.onChange("11.740100", "78.959400")}>pin B</button>
      <button type="button" onClick={() => p.onChange("9.925200", "78.119800")}>current location</button>
    </div>),
}));

const admin = { id: "00000000-0000-4000-8000-000000000001", fullName: "Admin", email: null, phone: "9000000000", role: "ADMIN" as const, mustChangePassword: false,
  permissions: ["user:read", "user:create:staff", "user:create:customer", "user:update", "user:update:customer", "product:write", "route:read"] };
const UID = "33333333-3333-4333-8333-333333333333";
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
let sent: { method: string; path: string; body: Record<string, unknown> | null }[] = [];
let detail: Record<string, unknown> | null = null;
let geoCalls: string[] = [];
const customer = (c: Record<string, unknown>) => ({ id: UID, role: "CUSTOMER", fullName: "Person", phone: "9000000001", email: null, status: "ACTIVE", lastLoginAt: null, createdAt: "2026-01-01T00:00:00Z", mustChangePassword: false, passwordChangedAt: null, shopName: "Corner Shop", routeName: null, salesman: null,
  customer: { shopName: "Corner Shop", ownerName: "O", gstin: null, address: "1 Lane", city: "Town", postalCode: "600001", phone: "9000000002", routeId: null, routeName: null, creditLimit: "0.00", status: "ACTIVE", latitude: null, longitude: null, ...c } });

beforeEach(() => {
  cleanup(); sent = []; detail = null; geoCalls = []; localStorage.clear();
  useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: admin });
  vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
    const path = new URL(String(url), "http://x").pathname.replace("/api/v1", ""), method = (init?.method ?? "GET").toUpperCase();
    if (path.startsWith("/geo")) { geoCalls.push(path); return json({ code: "NOT_FOUND", message: "x" }, 404); }
    if (method !== "GET") { sent.push({ method, path, body: init?.body ? JSON.parse(String(init.body)) : null }); return json(detail ?? { id: UID }, method === "POST" ? 201 : 200); }
    if (path === "/lookups/routes" || path === "/lookups/vehicles") return json([]);
    if (path === `/users/${UID}`) return json(detail);
    return json({ code: "NOT_FOUND", message: "x" }, 404);
  });
});
afterEach(() => vi.restoreAllMocks());

const client = () => new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } });
const at = (route: string, el: JSX.Element, path: string) => render(<QueryClientProvider client={client()}><ToastProvider><MemoryRouter initialEntries={[route]}><Routes><Route path={path} element={el} /><Route path="*" element={<div>elsewhere</div>} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
const fill = (label: RegExp | string, v: string) => fireEvent.change(screen.getByLabelText(label), { target: { value: v } });
const addr = () => (screen.getByLabelText(/^Address/) as HTMLTextAreaElement).value;
const picked = () => screen.getByTestId("picked").textContent;
const basics = () => { fill(/Full name/, "Shop Person"); fill(/Phone number/, "9876543210"); fill(/Shop name/, "Corner Shop"); fill(/Owner name/, "Owner"); fill(/^City/, "Town"); fill(/PIN code/, "600001"); };
const submit = (name: RegExp) => fireEvent.click(screen.getByRole("button", { name }));
const lastPost = () => sent.find(s => s.method === "POST" && s.path === "/users")!.body!;
const FULL = "12, Salem Main Road, Near the Temple, Kallakurichi";

describe.each([["Create customer", "/users/new?role=CUSTOMER", "/users/new", /Create customer/i], ["Edit customer", `/users/${UID}/edit`, "/users/:id/edit", /Save changes/i]])("%s", (mode, route, pattern, button) => {
  const open = async () => { if (mode === "Edit customer") detail = customer({}); at(route, <UserFormPage />, pattern); await screen.findByTestId("picker"); if (mode === "Edit customer") await waitFor(() => expect(addr()).toBe("1 Lane")); else basics(); };

  it("the picker is given only coordinates, never an address callback", async () => {
    await open();
    expect(screen.getByTestId("picker").getAttribute("data-props")).toBe("addressHint,latitude,longitude,onChange");
  });

  it("1. a typed address survives choosing a different map location", async () => {
    await open(); fill(/^Address/, FULL);
    fireEvent.click(screen.getByText("pin A")); fireEvent.click(screen.getByText("pin B"));
    expect(addr()).toBe(FULL); expect(picked()).toBe("11.740100,78.959400");
  });

  it("2. choosing a pin without an address leaves the address empty", async () => {
    await open(); fill(/^Address/, "");
    fireEvent.click(screen.getByText("pin A"));
    expect(addr()).toBe(""); expect(picked()).toBe("13.082684,80.270693");
  });

  it("3. the current location updates the coordinates but not the address", async () => {
    await open(); fill(/^Address/, FULL);
    fireEvent.click(screen.getByText("current location"));
    expect(picked()).toBe("9.925200,78.119800"); expect(addr()).toBe(FULL);
  });

  it("4. moving the pin several times never changes the address", async () => {
    await open(); fill(/^Address/, FULL);
    for (const b of ["pin A", "pin B", "current location", "pin A", "pin B"]) { fireEvent.click(screen.getByText(b)); expect(addr()).toBe(FULL); }
    await new Promise(r => setTimeout(r, 30));
    expect(addr()).toBe(FULL); expect(geoCalls).toEqual([]);        // and nothing looks an address up
  });

  it("6. an address with no coordinates is saved without any coordinates", async () => {
    await open(); fill(/^Address/, FULL); submit(button);
    await waitFor(() => expect(sent.length).toBe(1));
    const body = sent[0].body!; expect(body).toMatchObject({ address: FULL });
    expect(body).not.toHaveProperty("latitude"); expect(body).not.toHaveProperty("longitude");
  });

  it("8. both values entered independently are both saved as entered", async () => {
    await open(); fill(/^Address/, FULL); fireEvent.click(screen.getByText("pin A")); submit(button);
    await waitFor(() => expect(sent.length).toBe(1));
    expect(sent[0].body).toMatchObject({ address: FULL, latitude: 13.082684, longitude: 80.270693 });
  });

  it("7. coordinates with no address: the address stays empty and is still required, and the pin is kept", async () => {
    await open(); fill(/^Address/, ""); fireEvent.click(screen.getByText("pin A")); submit(button);
    expect(await screen.findByText("Enter the address")).toBeTruthy();
    expect(sent.length).toBe(0); expect(addr()).toBe(""); expect(picked()).toBe("13.082684,80.270693");
    fill(/^Address/, FULL); submit(button);                          // typing the address by hand completes the save
    await waitFor(() => expect(sent.length).toBe(1));
    expect(sent[0].body).toMatchObject({ address: FULL, latitude: 13.082684, longitude: 80.270693 });
  });
});

describe("edit customer: stored values load independently", () => {
  it("5. address and coordinates both load, and each can be changed without touching the other", async () => {
    detail = customer({ address: "7 Old Street, Salem", latitude: 12.5, longitude: 79.25 });
    at(`/users/${UID}/edit`, <UserFormPage />, "/users/:id/edit");
    await waitFor(() => expect(addr()).toBe("7 Old Street, Salem")); expect(picked()).toBe("12.5,79.25");
    fireEvent.click(screen.getByText("pin B"));                      // move the pin: the address is untouched
    expect(addr()).toBe("7 Old Street, Salem");
    fill(/^Address/, "9 New Street, Salem");                         // edit the address: the pin is untouched
    expect(picked()).toBe("11.740100,78.959400");
    submit(/Save changes/i); await waitFor(() => expect(sent.length).toBe(1));
    expect(sent[0].body).toMatchObject({ address: "9 New Street, Salem", latitude: 11.7401, longitude: 78.9594 });
  });

  it("5b. saving only an address edit does not send, and so cannot change, the stored coordinates", async () => {
    detail = customer({ address: "7 Old Street, Salem", latitude: 12.5, longitude: 79.25 });
    at(`/users/${UID}/edit`, <UserFormPage />, "/users/:id/edit");
    await waitFor(() => expect(addr()).toBe("7 Old Street, Salem"));
    fill(/^Address/, "9 New Street, Salem"); submit(/Save changes/i);
    await waitFor(() => expect(sent.length).toBe(1));
    expect(sent[0].body).toMatchObject({ address: "9 New Street, Salem", latitude: 12.5, longitude: 79.25 });
    expect(sent[0].body).not.toHaveProperty("clearLocation");
  });
});
