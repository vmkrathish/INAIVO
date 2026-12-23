import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { UserFormPage } from "../features/users/UserFormPage.tsx";
import { UserDetailPage } from "../features/users/UserDetailPage.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { shopLocationError } from "@inaivo/contracts";

// The real map needs a browser canvas; these stand-ins expose the same props so the form's wiring is what is tested.
vi.mock("../components/map/ShopLocationPicker.tsx", () => ({
  default: (p: { latitude: string; longitude: string; onChange: (a: string, b: string) => void }) => (
    <div data-testid="picker">
      <span data-testid="picked">{p.latitude},{p.longitude}</span>
      <button type="button" onClick={() => p.onChange("13.082684", "80.270693")}>pin the shop</button>
      <button type="button" onClick={() => p.onChange("13.0", "")}>half a pin</button>
      <button type="button" onClick={() => p.onChange("", "")}>clear pin</button>
    </div>),
}));
vi.mock("../components/map/ShopLocationMap.tsx", () => ({ default: (p: { latitude: number; longitude: number }) => <div data-testid="shop-map">{p.latitude}/{p.longitude}</div> }));

const admin = { id: "00000000-0000-4000-8000-000000000001", fullName: "Admin", email: null, phone: "9000000000", role: "ADMIN" as const, mustChangePassword: false,
  permissions: ["user:read", "user:create:staff", "user:create:customer", "user:update", "user:update:customer", "product:write", "route:read"] };
const R1 = "11111111-1111-4111-8111-111111111111", R2 = "22222222-2222-4222-8222-222222222222", UID = "33333333-3333-4333-8333-333333333333";
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
let sent: { method: string; path: string; body: Record<string, unknown> | null }[] = [];
let detail: Record<string, unknown> | null = null;

const base = { id: UID, fullName: "Person", phone: "9000000001", email: null, status: "ACTIVE", lastLoginAt: null, createdAt: "2026-01-01T00:00:00Z", mustChangePassword: false, passwordChangedAt: null, shopName: null, routeName: null };
const salesman = (s: Record<string, unknown>) => ({ ...base, role: "SALESMAN", customer: null, salesman: { routeMode: "NONE", activeRouteCount: null, routeId: null, routeName: null, vehicleId: null, vehicleRegistration: null, vehicleName: null, ...s } });
const customer = (c: Record<string, unknown>) => ({ ...base, role: "CUSTOMER", shopName: "Corner Shop", salesman: null, customer: { shopName: "Corner Shop", ownerName: "O", gstin: null, address: "1 Lane", city: "Town", postalCode: "600001", phone: "9000000002", routeId: null, routeName: null, creditLimit: "0.00", status: "ACTIVE", latitude: null, longitude: null, ...c } });

beforeEach(() => {
  cleanup(); sent = []; detail = null; localStorage.clear();
  useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: admin });
  vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
    const path = new URL(String(url), "http://x").pathname.replace("/api/v1", ""), method = (init?.method ?? "GET").toUpperCase();
    if (method !== "GET") { sent.push({ method, path, body: init?.body ? JSON.parse(String(init.body)) : null }); return json(detail ?? { id: UID }, method === "POST" ? 201 : 200); }
    if (path === "/lookups/routes") return json([{ id: R1, name: "Route A", detail: null }, { id: R2, name: "Route B", detail: null }]);
    if (path === "/lookups/vehicles") return json([]);
    if (path === `/users/${UID}`) return json(detail);
    return json({ code: "NOT_FOUND", message: "x" }, 404);
  });
});
afterEach(() => vi.restoreAllMocks());

const client = () => new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } });
const at = (route: string, el: JSX.Element, path: string) => render(<QueryClientProvider client={client()}><ToastProvider><MemoryRouter initialEntries={[route]}><Routes><Route path={path} element={el} /><Route path="*" element={<div>elsewhere</div>} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
const fill = (label: RegExp | string, v: string) => fireEvent.change(screen.getByLabelText(label), { target: { value: v } });
const staffBasics = () => { fill(/Full name/, "Van Seller"); fill(/Phone number/, "9876543210"); };
const customerBasics = () => { staffBasics(); fill(/Shop name/, "Corner Shop"); fill(/Owner name/, "Owner"); fill(/Address/, "1 Lane"); fill(/^City/, "Town"); fill(/PIN code/, "600001"); };
const submit = (name: RegExp) => fireEvent.click(screen.getByRole("button", { name }));
const lastPost = () => sent.find(s => s.method === "POST" && s.path === "/users")!.body!;

describe("salesman route assignment form", () => {
  it("offers All Routes plus every individual route", async () => {
    at("/users/new?role=SALESMAN", <UserFormPage />, "/users/new");
    const sel = (await screen.findByLabelText("Route")) as HTMLSelectElement;
    await waitFor(() => expect(Array.from(sel.options).map(o => o.text)).toEqual(expect.arrayContaining(["Route A", "Route B"])));
    expect(Array.from(sel.options).map(o => o.text)[1]).toMatch(/^All Routes/);
  });

  it("All Routes is sent as routeMode ALL, never as a route id", async () => {
    at("/users/new?role=SALESMAN", <UserFormPage />, "/users/new");
    staffBasics(); const sel = (await screen.findByLabelText("Route")) as HTMLSelectElement;
    await waitFor(() => expect(sel.options.length).toBeGreaterThan(2));
    fireEvent.change(sel, { target: { value: "ALL" } }); submit(/Create salesman/i);
    await waitFor(() => expect(sent.length).toBe(1));
    expect(lastPost()).toMatchObject({ role: "SALESMAN", routeMode: "ALL" }); expect(lastPost()).not.toHaveProperty("routeId");
  });

  it("a specific route is sent as that route's id only", async () => {
    at("/users/new?role=SALESMAN", <UserFormPage />, "/users/new");
    staffBasics(); const sel = (await screen.findByLabelText("Route")) as HTMLSelectElement;
    await waitFor(() => expect(sel.options.length).toBeGreaterThan(2));
    fireEvent.change(sel, { target: { value: R2 } }); submit(/Create salesman/i);
    await waitFor(() => expect(sent.length).toBe(1));
    expect(lastPost()).toMatchObject({ routeId: R2 }); expect(lastPost()).not.toHaveProperty("routeMode");
  });

  it("editing an All-Routes salesman shows All Routes selected, and switching to one route sends just that route", async () => {
    detail = salesman({ routeMode: "ALL", activeRouteCount: 2 });
    at(`/users/${UID}/edit`, <UserFormPage />, "/users/:id/edit");
    const sel = (await screen.findByLabelText("Route")) as HTMLSelectElement;
    await waitFor(() => expect(sel.value).toBe("ALL"));
    expect(screen.getByText(/every active route, including routes added later/i)).toBeTruthy();
    fireEvent.change(sel, { target: { value: R1 } }); submit(/Save changes/i);
    await waitFor(() => expect(sent.length).toBe(1));
    expect(sent[0].body).toMatchObject({ routeId: R1 }); expect(sent[0].body).not.toHaveProperty("routeMode");
  });

  it("editing keeps a specific salesman on that route, and 'No route' clears it", async () => {
    detail = salesman({ routeMode: "SPECIFIC", routeId: R1, routeName: "Route A" });
    at(`/users/${UID}/edit`, <UserFormPage />, "/users/:id/edit");
    const sel = (await screen.findByLabelText("Route")) as HTMLSelectElement;
    await waitFor(() => expect(sel.value).toBe(R1));
    fireEvent.change(sel, { target: { value: "" } }); submit(/Save changes/i);
    await waitFor(() => expect(sent.length).toBe(1)); expect(sent[0].body).toMatchObject({ clearRoute: true });
  });
});

describe("customer shop location form", () => {
  it("has no required marker, and a customer with no pin is created without any coordinates", async () => {
    at("/users/new?role=CUSTOMER", <UserFormPage />, "/users/new");
    customerBasics();
    const heading = await screen.findByRole("heading", { name: /Shop location/ });
    expect(heading.textContent).toMatch(/optional/i); expect(heading.querySelector(".req")).toBeNull();
    expect((await screen.findByTestId("picked")).textContent).toBe(",");
    submit(/Create customer/i); await waitFor(() => expect(sent.length).toBe(1));
    expect(lastPost()).not.toHaveProperty("latitude"); expect(lastPost()).not.toHaveProperty("longitude");
  });

  it("a pinned shop sends numeric latitude and longitude", async () => {
    at("/users/new?role=CUSTOMER", <UserFormPage />, "/users/new");
    customerBasics(); fireEvent.click(await screen.findByText("pin the shop")); submit(/Create customer/i);
    await waitFor(() => expect(sent.length).toBe(1));
    expect(lastPost()).toMatchObject({ latitude: 13.082684, longitude: 80.270693 });
  });

  it("half a location is refused before anything is sent", async () => {
    at("/users/new?role=CUSTOMER", <UserFormPage />, "/users/new");
    customerBasics(); fireEvent.click(await screen.findByText("half a pin")); submit(/Create customer/i);
    expect(await screen.findByText(/both latitude and longitude/i)).toBeTruthy(); expect(sent.length).toBe(0);
  });

  it("editing loads the saved pin, and clearing it sends clearLocation", async () => {
    detail = customer({ latitude: 13.5, longitude: 80.25 });
    at(`/users/${UID}/edit`, <UserFormPage />, "/users/:id/edit");
    await waitFor(() => expect(screen.getByTestId("picked").textContent).toBe("13.5,80.25"));
    fireEvent.click(screen.getByText("clear pin")); submit(/Save changes/i);
    await waitFor(() => expect(sent.length).toBe(1));
    expect(sent[0].body).toMatchObject({ clearLocation: true }); expect(sent[0].body).not.toHaveProperty("latitude");
  });

  it("editing a customer who never had a pin does not send any location fields", async () => {
    detail = customer({});
    at(`/users/${UID}/edit`, <UserFormPage />, "/users/:id/edit");
    await screen.findByTestId("picker"); submit(/Save changes/i);
    await waitFor(() => expect(sent.length).toBe(1));
    expect(sent[0].body).not.toHaveProperty("latitude"); expect(sent[0].body).not.toHaveProperty("clearLocation");
  });

  it("other roles have no location section", async () => {
    at("/users/new?role=SALESMAN", <UserFormPage />, "/users/new");
    await screen.findByLabelText("Route"); expect(screen.queryByTestId("picker")).toBeNull();
  });
});

describe("details page", () => {
  it("shows All Routes clearly for a salesman", async () => {
    detail = salesman({ routeMode: "ALL", activeRouteCount: 3 });
    at(`/users/${UID}`, <UserDetailPage />, "/users/:id");
    expect(await screen.findByText("All Routes")).toBeTruthy(); expect(screen.getByText(/3 now/)).toBeTruthy();
  });
  it("shows a specific route as limited to it", async () => {
    detail = salesman({ routeMode: "SPECIFIC", routeId: R1, routeName: "Route A" });
    at(`/users/${UID}`, <UserDetailPage />, "/users/:id");
    expect(await screen.findByText("Specific route")).toBeTruthy(); expect(screen.getByText("Route A")).toBeTruthy();
  });
  it("shows the saved shop location on a map with its coordinates", async () => {
    detail = customer({ latitude: 13.082684, longitude: 80.270693 });
    at(`/users/${UID}`, <UserDetailPage />, "/users/:id");
    expect((await screen.findByTestId("shop-map")).textContent).toBe("13.082684/80.270693");
    expect(screen.getByText("13.082684, 80.270693")).toBeTruthy();
  });
  it("says so plainly when no location is saved, and invents nothing", async () => {
    detail = customer({});
    at(`/users/${UID}`, <UserDetailPage />, "/users/:id");
    expect(await screen.findByText(/No location saved/)).toBeTruthy(); expect(screen.queryByTestId("shop-map")).toBeNull();
  });
});

describe("shopLocationError", () => {
  it.each([["", "", null], ["13.08", "80.27", null], ["13.08", "", "both"], ["", "80", "both"], ["91", "80", "Latitude"], ["10", "181", "Longitude"], ["abc", "80", "Latitude"]])("%s,%s", (a, b, want) => {
    const r = shopLocationError(a, b); want === null ? expect(r).toBeNull() : expect(r).toMatch(new RegExp(want, "i"));
  });
});
