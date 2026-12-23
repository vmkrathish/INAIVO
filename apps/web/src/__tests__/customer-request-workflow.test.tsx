import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { CustomerRequestDetailPage, CustomerRequestsPage } from "../features/requests/CustomerRequests.tsx";
import { CustomerRequestFormPage, shopErrors, EMPTY_SHOP } from "../features/requests/CustomerRequestForm.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

vi.mock("../components/map/ShopLocationPicker.tsx", () => ({ default: ({ onChange }: { onChange: (a: string, b: string) => void }) => <button onClick={() => onChange("11.664300", "78.146000")}>Pin here</button> }));
vi.mock("../components/map/ShopLocationMap.tsx", () => ({ default: ({ latitude, longitude }: { latitude: number; longitude: number }) => <div data-testid="shop-map">{latitude},{longitude}</div> }));

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const id = (n: number) => `00000000-0000-4000-8000-0000000000${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const ADMIN = { role: "ADMIN", permissions: ["request:review", "request:customer:approve", "request:customer:create", "route:read"] };
const OFFICE = { role: "OFFICE_STAFF", permissions: ["request:review", "request:customer:create", "request:bill:create", "route:read"] };
const SALES = { role: "SALESMAN", permissions: ["request:customer:create", "request:bill:create", "route:read"] };
const as = (u: { role: string; permissions: string[] }) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, ...u } as never });
const mount = (ui: React.ReactNode, at: string) => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[at]}>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);
const R1 = id(70);
const route = (i: string, name: string, active: boolean) => ({ id: i, name, code: null, description: null, active, stopCount: 0, customerCount: 0, salesmanNames: [] });
const routes = [route(R1, "Salem road", true), route(id(71), "Closed road", false)];
const req = (o: object = {}) => ({ id: id(60), requestNumber: "CRQ-9", requestType: "NEW_CUSTOMER", status: "PENDING", requestedAt: "2026-12-01T10:00:00Z", requestedBy: id(5), requestedByName: "Ravi", requestedByRole: "SALESMAN",
  shopName: "Fresh Mart", ownerName: "Owner", phone: "9000011111", altPhone: "9000022222", address: "5 Temple Road", city: "Salem", district: "Salem", state: "Tamil Nadu", postalCode: "636007", routeId: R1, routeName: "Salem road",
  latitude: null, longitude: null, notes: "near the bus stand", events: [{ id: id(80), event: "SUBMITTED", createdAt: "2026-12-01T10:00:00Z", actorName: "Ravi" }], editable: false, decidable: false, ...o });
let calls: { url: string; method: string; body?: string }[] = [];
let capable = true;   // does the server's database have migration 0059?
const LIST = { items: [req()], total: 1, pending: 1, approved: 2, rejected: 3, returned: 4 };
const serve = (detail: object | null = null, list: object = LIST) => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
  const path = String(u).replace(/^.*\/api(\/v1)?/, ""); calls.push({ url: path, method: init?.method ?? "GET", body: init?.body as string | undefined });
  if (path.startsWith("/capabilities")) return json({ customerRequestDetails: capable });
  if (path.startsWith("/routes")) return json(routes);
  if (path.startsWith("/requests/salesmen")) return json([{ id: id(5), fullName: "Ravi" }]);
  if (init?.method === "POST" && path === "/customer-requests") return json(req({ id: id(61), requestNumber: "CRQ-10" }), 201);
  if (init?.method === "POST" || init?.method === "PUT") return json(detail ?? req());
  if (/^\/customer-requests\/[0-9a-f-]{36}/.test(path)) return json(detail ?? req());
  if (path.startsWith("/customer-requests")) return json(list);
  return json({ code: "NOT_FOUND", message: "no" }, 404);
});
beforeEach(() => { cleanup(); localStorage.clear(); calls = []; capable = true; as(ADMIN); vi.stubGlobal("matchMedia", (q: string) => ({ matches: false, media: q, addEventListener: () => undefined, removeEventListener: () => undefined })); });
afterEach(() => { vi.restoreAllMocks(); vi.unstubAllGlobals(); });
const detail = (d: object) => { serve(d); mount(<Routes><Route path="/customer-requests/:id" element={<CustomerRequestDetailPage />} /></Routes>, `/customer-requests/${id(60)}`); };
const fill = (label: RegExp, value: string) => fireEvent.change(screen.getByLabelText(label), { target: { value } });

describe("Customer requests: list", () => {
  it("shows the summary cards, the real active routes in the route filter, and one row per request with its pin state", async () => {
    serve(); mount(<Routes><Route path="/customer-requests" element={<CustomerRequestsPage />} /></Routes>, "/customer-requests");
    expect(await screen.findByRole("link", { name: "CRQ-9" })).toBeTruthy();
    expect(screen.getAllByText("Pending approval").length).toBeGreaterThan(0); expect(screen.getAllByText("Returned").length).toBeGreaterThan(0);
    const opts = Array.from(screen.getByLabelText("Route").querySelectorAll("option")).map(o => o.textContent);
    expect(opts).toContain("Salem road"); expect(opts).not.toContain("Closed road");
    expect(screen.getByText("Not set")).toBeTruthy();
  });
  it("filters ask the server (route, status, dates) and combine", async () => {
    serve(); mount(<Routes><Route path="/customer-requests" element={<CustomerRequestsPage />} /></Routes>, "/customer-requests");
    await screen.findByRole("link", { name: "CRQ-9" });
    fireEvent.change(screen.getByLabelText("Route"), { target: { value: R1 } }); fireEvent.change(screen.getByLabelText("From"), { target: { value: "2026-12-01" } });
    await waitFor(() => expect(calls.at(-1)!.url).toMatch(/routeId=.*dateFrom=2026-12-01/));
    expect(calls.at(-1)!.url).toContain("status=PENDING");
  });
  it("an empty result says so", async () => {
    serve(null, { items: [], total: 0, pending: 0 }); mount(<Routes><Route path="/customer-requests" element={<CustomerRequestsPage />} /></Routes>, "/customer-requests");
    expect(await screen.findByText(/No requests match|No customer requests yet/)).toBeTruthy();
  });
});

describe("Customer requests: roles on the detail page", () => {
  it("an administrator is offered Approve, Return and Reject on a pending request", async () => {
    detail(req({ decidable: true }));
    expect(await screen.findByRole("button", { name: "Approve" })).toBeTruthy(); expect(screen.getByRole("button", { name: /Return for correction/ })).toBeTruthy(); expect(screen.getByRole("button", { name: "Reject" })).toBeTruthy();
  });
  it("without migration 0059 a reviewer can approve or reject but is not offered Return for correction", async () => {
    capable = false; detail(req({ decidable: true }));
    expect(await screen.findByRole("button", { name: "Approve" })).toBeTruthy(); expect(screen.getByRole("button", { name: "Reject" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Return for correction/ })).toBeNull();
  });
  it("a request the server marks as not decidable offers no decision buttons", async () => {
    as(OFFICE); detail(req({ decidable: false }));
    expect(await screen.findByText("Fresh Mart")).toBeTruthy(); expect(screen.queryByRole("button", { name: "Approve" })).toBeNull(); expect(screen.queryByRole("button", { name: "Reject" })).toBeNull();
    expect(screen.getByText(/Waiting for the office to review/)).toBeTruthy();
  });
  it("the owner of a returned request sees the reason and a way to correct it", async () => {
    as(SALES); detail(req({ status: "RETURNED", reviewNote: "Add the GPS point", reviewedByName: "Admin", editable: true }));
    expect(await screen.findByText(/Returned for correction/, { selector: "b" })).toBeTruthy(); expect(screen.getByText(/Add the GPS point/)).toBeTruthy(); expect(screen.getByRole("link", { name: /Correct and resend/ })).toBeTruthy();
  });
  it("a pinned request shows the map; approved says a customer was registered; rejected says none was", async () => {
    detail(req({ status: "APPROVED", latitude: "11.664300", longitude: "78.146000", createdCustomerId: id(99), reviewedByName: "Admin", reviewedAt: "2026-12-02T10:00:00Z" }));
    expect(await screen.findByTestId("shop-map")).toBeTruthy(); expect(screen.getByText(/The customer is registered/)).toBeTruthy();
    cleanup(); detail(req({ status: "REJECTED", reviewNote: "Not a real shop", reviewedByName: "Admin" }));
    expect(await screen.findByText(/No customer was created/)).toBeTruthy();
  });
  it("rejecting needs a reason and sends it", async () => {
    detail(req({ decidable: true }));
    fireEvent.click(await screen.findByRole("button", { name: "Reject" }));
    expect((screen.getAllByRole("button", { name: "Reject" }).at(-1) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/Reason/), { target: { value: "Not a real shop" } });
    fireEvent.click(screen.getAllByRole("button", { name: "Reject" }).at(-1)!);
    await waitFor(() => expect(calls.some(c => c.url.endsWith("/reject") && c.body === JSON.stringify({ reason: "Not a real shop" }))).toBe(true));
  });
  it("approving a new customer needs a route, then sends it", async () => {
    detail(req({ decidable: true, routeId: null, routeName: null }));
    fireEvent.click(await screen.findByRole("button", { name: "Approve" }));
    fireEvent.click(screen.getByRole("button", { name: /Approve and register customer/ }));
    expect((await screen.findByRole("alert")).textContent).toMatch(/Choose a route/); expect(calls.some(c => c.url.endsWith("/approve"))).toBe(false);
    fireEvent.change(await screen.findByLabelText(/^Route/), { target: { value: R1 } });
    fireEvent.click(screen.getByRole("button", { name: /Approve and register customer/ }));
    await waitFor(() => expect(calls.some(c => c.url.endsWith("/approve") && JSON.parse(c.body!).routeId === R1)).toBe(true));
  });
});

describe("Customer requests: the form", () => {
  const open = () => { serve(); mount(<Routes><Route path="/customer-requests/new" element={<CustomerRequestFormPage />} /></Routes>, "/customer-requests/new"); };
  it("validation lists what is missing and blocks the next section", async () => {
    open(); fireEvent.click(await screen.findByRole("button", { name: "Next" }));
    expect(await screen.findByText("Enter the shop name.")).toBeTruthy(); expect(screen.getByText("Enter a 10-digit phone number.")).toBeTruthy(); expect(screen.getByText("Enter the 6-digit PIN code.")).toBeTruthy();
    expect(screen.getByLabelText(/Shop name/)).toBeTruthy();
  });
  it("without migration 0059 the extra shop details are hidden and never sent", async () => {
    capable = false; open(); await screen.findByLabelText(/Shop name/);
    expect(screen.queryByLabelText(/Alternate phone/)).toBeNull(); expect(screen.queryByLabelText(/District/)).toBeNull(); expect(screen.queryByLabelText(/^State/)).toBeNull();
    fill(/Shop name/, "Fresh Mart"); fill(/Owner name/, "Owner"); fill(/^Phone/, "9000011111"); fill(/Shop address/, "5 Temple Road"); fill(/City/, "Salem"); fill(/PIN code/, "636007");
    for (let i = 0; i < 4; i++) fireEvent.click(await screen.findByRole("button", { name: "Next" }));
    fireEvent.click(await screen.findByRole("button", { name: /Submit for approval/ }));
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url === "/customer-requests")).toBe(true));
    const sent = JSON.parse(calls.find(c => c.method === "POST")!.body!);
    expect(sent.shopName).toBe("Fresh Mart"); expect("altPhone" in sent || "district" in sent || "state" in sent).toBe(false);
  });
  it("walks the five sections, shows a review, and submits every field including the pinned location", async () => {
    open(); await screen.findByLabelText(/Shop name/);
    fill(/Shop name/, "Fresh Mart"); fill(/Owner name/, "Owner"); fill(/^Phone/, "9000011111"); fill(/Alternate phone/, "9000022222"); fill(/Shop address/, "5 Temple Road"); fill(/City/, "Salem"); fill(/District/, "Salem"); fill(/PIN code/, "636007");
    fireEvent.click(screen.getByRole("button", { name: "Next" }));
    fireEvent.change(await screen.findByLabelText(/^Route/), { target: { value: R1 } });
    expect(Array.from(screen.getByLabelText(/^Route/).querySelectorAll("option")).map(o => o.textContent)).not.toContain("Closed road");
    fireEvent.click(screen.getByRole("button", { name: "Next" }));
    fireEvent.click(await screen.findByRole("button", { name: "Pin here" }));
    fireEvent.click(screen.getByRole("button", { name: "Next" })); fireEvent.click(screen.getByRole("button", { name: "Next" }));
    expect(await screen.findByText("Review and submit")).toBeTruthy(); expect(screen.getByText("11.664300, 78.146000")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: /Submit for approval/ }));
    await waitFor(() => expect(calls.some(c => c.method === "POST" && c.url === "/customer-requests")).toBe(true));
    const sent = JSON.parse(calls.find(c => c.method === "POST")!.body!);
    expect(sent).toMatchObject({ requestType: "NEW_CUSTOMER", shopName: "Fresh Mart", altPhone: "9000022222", district: "Salem", state: "Tamil Nadu", routeId: R1, latitude: "11.664300", longitude: "78.146000" });
  });
  it("an unfinished request is restored after a reload", async () => {
    localStorage.setItem("inaivo.customer-request.draft", JSON.stringify({ ...EMPTY_SHOP, shopName: "Half done" }));
    open();
    expect(await screen.findByText(/unfinished request was restored/)).toBeTruthy(); expect((screen.getByLabelText(/Shop name/) as HTMLInputElement).value).toBe("Half done");
  });
  it("shopErrors: GPS is optional, but one coordinate alone or an impossible one is refused", () => {
    const ok = { ...EMPTY_SHOP, shopName: "A", ownerName: "B", phone: "9000011111", address: "x", city: "c", postalCode: "636007" };
    expect(shopErrors(ok)).toEqual({}); expect(shopErrors({ ...ok, latitude: "11.6" }).latitude).toBeTruthy(); expect(shopErrors({ ...ok, latitude: "95", longitude: "78" }).latitude).toBeTruthy();
    expect(shopErrors({ ...ok, latitude: "11.664300", longitude: "78.146000" })).toEqual({}); expect(shopErrors({ ...ok, altPhone: "12" }).altPhone).toBeTruthy();
  });
});
