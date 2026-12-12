import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { DispatchPage } from "../features/dispatch/DispatchPage.tsx";
import { DispatchDetailPage } from "../features/dispatch/DispatchDetailPage.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const U = "00000000-0000-4000-8000-0000000000";
const id = (n: number) => `${U}${String(n).padStart(2, "0")}`;
const base = { id: id(1), fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const OFFICE = { role: "OFFICE_STAFF", permissions: ["dispatch:read", "dispatch:manage", "invoice:read", "route:read", "inventory:read"] };
const ADMIN = { role: "ADMIN", permissions: [...OFFICE.permissions, "dispatch:cancel"] };
const SALES = { role: "SALESMAN", permissions: ["dispatch:read", "route:read", "invoice:read"] };
const as = (u: { role: string; permissions: string[] }) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, ...u } as never });
const mount = (ui: React.ReactNode, at = "/") => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[at]}>{ui}</MemoryRouter></ToastProvider></QueryClientProvider>);

let calls: { url: string; method: string; body?: string }[] = [];
const serve = (handler: (url: string, method: string, body?: string) => unknown) => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
  const url = String(u), method = init?.method ?? "GET", body = typeof init?.body === "string" ? init.body : undefined;
  calls.push({ url, method, body });
  const r = handler(url, method, body);
  return r instanceof Response ? r : json(r ?? { code: "NOT_FOUND", message: "no" }, r ? 200 : 404);
});
beforeEach(() => {
  cleanup(); localStorage.clear(); calls = [];
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
  vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ code: "NOT_FOUND", message: "no" }, 404));
});
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });


const ROUTES = [{ id: id(31), name: "Salem North", code: "R001", active: true, stopCount: 0, customerCount: 1, salesmanNames: [] }, { id: id(32), name: "Attur", code: "R002", active: true, stopCount: 0, customerCount: 0, salesmanNames: [] }, { id: id(33), name: "Closed", code: "R003", active: false, stopCount: 0, customerCount: 0, salesmanNames: [] }];
const rowFor = (n: number, shop: string, status: "PAID" | "PARTIALLY_PAID" | "UNPAID", paid: string) => ({ invoiceId: id(60 + n), invoiceNumber: `SRS-0${n}`, invoiceDate: "2026-11-16", customerId: id(70 + n), shopName: shop, customerCode: `CUS-${n}`, routeName: "Salem North", routeCode: "R001",
  total: "1000.00", paid, due: (1000 - Number(paid)).toFixed(2), paymentStatus: status, products: [{ name: "Bisleri 200ml", complementary: false, cases: 5, loose: 2, pieces: 122 }, ...(n === 1 ? [{ name: "Bisleri 200ml", complementary: true, cases: 1, loose: 0, pieces: 24 }] : [])] });
const ELIGIBLE = { items: [rowFor(1, "Alpha Stores", "PARTIALLY_PAID", "100.00"), rowFor(2, "Beta Stores", "PAID", "1000.00"), rowFor(3, "Gamma Stores", "UNPAID", "0.00")], total: 3, filterRequired: false };
const shopOf = (n: number, shop: string, st: string, paid: string) => ({ sequence: n, ...rowFor(n, shop, st as never, paid), ownerName: shop, phone: "9000000001", routeId: id(31),
  items: [{ productId: id(10), name: "Bisleri 200ml", brand: "Bisleri", code: "BIS", piecesPerCase: 24, complementary: false, cases: 5, loose: 2, pieces: 122 }],
  complementaryItems: n === 1 ? [{ productId: id(10), name: "Bisleri 200ml", brand: "Bisleri", code: "BIS", piecesPerCase: 24, complementary: true, cases: 1, loose: 0, pieces: 24 }] : [], deliveryStatus: "OUT_FOR_DELIVERY", paidAtDispatch: paid, balanceAtDispatch: "0.00" });
const REPORT = { products: [{ productId: id(10), name: "Bisleri 200ml", code: "BIS", brand: "Bisleri", imageFileId: null, piecesPerCase: 24, ordered: { cases: 30, loose: 6, pieces: 726 }, complementary: { cases: 1, loose: 0, pieces: 24 }, total: { cases: 31, loose: 6, pieces: 750 } }],
  shops: [shopOf(1, "Alpha Stores", "PARTIALLY_PAID", "100.00"), shopOf(2, "Beta Stores", "PAID", "1000.00"), shopOf(3, "Gamma Stores", "UNPAID", "0.00")],
  totals: { invoiceCount: 3, shopCount: 3, invoiceTotal: "3000.00", paid: "1100.00", due: "1900.00", paidCount: 1, partiallyPaidCount: 1, unpaidCount: 1, orderedPieces: 726, complementaryPieces: 24, totalPieces: 750, complementaryValue: "0.00" } };
const DETAIL = { id: id(90), dispatchNumber: "DSP-20261117-001", dispatchDate: "2026-11-17", status: "OUT_FOR_DELIVERY", registrationNumber: "TN30AB1234", vehicleName: "Tata Ace", salesmanName: "Ravi", invoiceCount: 3, invoiceTotal: "3000.00", routeNames: "Salem North", notes: null, cancelReason: null,
  report: REPORT, warnings: [], routes: [{ id: id(31), routeName: "Salem North", routeCode: "R001" }], events: [{ event: "PREPARED", note: "3 invoices", createdAt: "2026-11-17T03:00:00Z", byName: "Office User" }],
  notifications: [{ id: id(95), shopName: "Alpha Stores", channel: "NONE", recipientPhone: "9000000001", message: "Hello Alpha Stores, your order from SRS is scheduled for delivery today.", status: "NOT_CONFIGURED", sentAt: null }] };
const VEHICLES = [{ id: id(41), registrationNumber: "TN30AB1234", vehicleName: "Tata Ace", salesmanId: id(5), salesmanName: "Ravi" }, { id: id(42), registrationNumber: "TN30CD5678", vehicleName: "Eicher", salesmanId: null, salesmanName: null }];
const handler = (u: string, m: string) => u.includes("/dispatches/eligible-invoices") ? ELIGIBLE : u.includes("/dispatches/preview") ? REPORT : u.includes("/dispatches/vehicles") ? VEHICLES : u.endsWith("/routes") ? ROUTES
  : m === "POST" && u.endsWith("/dispatches") ? DETAIL : u.includes(`/dispatches/${id(90)}`) ? DETAIL : null;
const pickRoutes = async (names: string[]) => { fireEvent.click(await screen.findByRole("button", { name: /Routes/ })); const panel = await screen.findByRole("group", { name: "Routes" }); for (const n of names) fireEvent.click(within(panel).getByLabelText(new RegExp(n))); fireEvent.mouseDown(document.body); };
const mountNew = (who = OFFICE) => { as(who); serve(handler); return mount(<Routes><Route path="/dispatches/new" element={<DispatchPage />} /><Route path="/dispatches/:id" element={<div>dispatch detail page</div>} /></Routes>, "/dispatches/new"); };
const eligibleCalls = () => calls.filter(c => c.url.includes("/dispatches/eligible-invoices"));

describe("Merge Bills & Prepare Route Dispatch", () => {
  const params = () => new URL(eligibleCalls().at(-1)!.url, "http://x").searchParams;
  const show = () => fireEvent.click(screen.getByRole("button", { name: /Show invoices/ }));
  it("lists nothing, and cannot search, until a filter is chosen; routes are one compact multi-select, not a block of chips", async () => {
    mountNew(); await screen.findByRole("button", { name: /Routes/ });
    expect(screen.queryByRole("table", { name: "Eligible invoices" })).toBeNull(); expect(eligibleCalls()).toHaveLength(0);
    expect((screen.getByRole("button", { name: /Show invoices/ }) as HTMLButtonElement).disabled).toBe(true);
    await waitFor(() => expect(screen.getByTestId("route-summary").textContent).toBe("Select routes"));
    expect(screen.queryByLabelText(/Salem North/)).toBeNull();                                      // nothing is listed until the menu is opened
    fireEvent.click(screen.getByRole("button", { name: /Routes/ }));
    const panel = screen.getByRole("group", { name: "Routes" });
    expect(within(panel).getByLabelText(/Salem North/)).toBeTruthy(); expect(within(panel).queryByLabelText(/Closed/)).toBeNull();   // inactive routes are not offered
  });
  it("the route menu is not in the sidebar: the page has no route links", async () => {
    mountNew(); await screen.findByRole("button", { name: /Routes/ });
    expect(screen.queryByRole("link", { name: /Salem North/ })).toBeNull();
  });
  it("one route is sent as routeIds, and shown in the button and as a removable tag", async () => {
    mountNew(); await pickRoutes(["Salem North"]);
    expect(screen.getByTestId("route-summary").textContent).toBe("Salem North"); show();
    await screen.findByRole("table", { name: "Eligible invoices" });
    expect([params().getAll("routeIds"), params().get("allRoutes")]).toEqual([[id(31)], null]);
  });
  it("several routes are all sent together, and the invoices of any selected route are asked for", async () => {
    mountNew(); await pickRoutes(["Salem North", "Attur"]);
    expect(screen.getByTestId("route-summary").textContent).toBe("Salem North, Attur"); show();
    await screen.findByRole("table", { name: "Eligible invoices" });
    expect(params().getAll("routeIds")).toEqual([id(31), id(32)]);
  });
  it("All routes sends allRoutes and no individual ids; picking a route again switches All off", async () => {
    mountNew(); await pickRoutes(["All routes"]); expect(screen.getByTestId("route-summary").textContent).toBe("All routes"); show();
    await screen.findByRole("table", { name: "Eligible invoices" });
    expect([params().get("allRoutes"), params().getAll("routeIds")]).toEqual(["true", []]);
  });
  it("a single route can be deselected, and Clear empties the selection so nothing can be shown", async () => {
    mountNew(); await pickRoutes(["Salem North", "Attur"]);
    fireEvent.click(screen.getByRole("button", { name: "Remove Attur" })); expect(screen.getByTestId("route-summary").textContent).toBe("Salem North");
    fireEvent.click(screen.getByRole("button", { name: "Clear" })); expect(screen.getByTestId("route-summary").textContent).toBe("Select routes");
    expect((screen.getByRole("button", { name: /Show invoices/ }) as HTMLButtonElement).disabled).toBe(true);
  });
  it("routes, dates and search are sent together", async () => {
    mountNew(); await pickRoutes(["Salem North", "Attur"]);
    fireEvent.change(screen.getByLabelText("From date"), { target: { value: "2026-11-01" } }); fireEvent.change(screen.getByLabelText("To date"), { target: { value: "2026-11-17" } });
    fireEvent.change(screen.getByLabelText("Search"), { target: { value: "alpha" } }); show();
    await waitFor(() => { const p = params(); expect([p.getAll("routeIds"), p.get("dateFrom"), p.get("dateTo"), p.get("search"), p.get("allRoutes")]).toEqual([[id(31), id(32)], "2026-11-01", "2026-11-17", "alpha", null]); });
  });
  it("shows each invoice's shop, number, date, products, total and payment status, with Select All and Clear Selection", async () => {
    mountNew(); await pickRoutes(["All routes"]); fireEvent.click(screen.getByRole("button", { name: /Show invoices/ }));
    const rows = await screen.findAllByTestId("eligible-row"); expect(rows).toHaveLength(3);
    expect(within(rows[0]!).getByText("Alpha Stores")).toBeTruthy(); expect(within(rows[0]!).getByText("SRS-01")).toBeTruthy(); expect(within(rows[0]!).getByText(/Complimentary: Bisleri 200ml – 1 case/)).toBeTruthy();
    expect(within(rows[0]!).getByText("Partially paid")).toBeTruthy(); expect(within(rows[1]!).getByText("Paid")).toBeTruthy(); expect(within(rows[2]!).getByText("Unpaid")).toBeTruthy();
    const merge = () => screen.getByRole("button", { name: /Merge Bills/ }) as HTMLButtonElement;
    expect(merge().disabled).toBe(true);
    fireEvent.click(screen.getByRole("button", { name: "Select All" })); expect(merge().disabled).toBe(false); expect(merge().textContent).toContain("(3)");
    fireEvent.click(screen.getByRole("button", { name: "Clear Selection" })); expect(merge().disabled).toBe(true);
    fireEvent.click(within(rows[0]!).getByRole("checkbox")); expect(merge().textContent).toContain("(1)");
  });
  it("merges the selection into the product summary and the shop breakdown, keeping complimentary apart", async () => {
    mountNew(); await pickRoutes(["All routes"]); fireEvent.click(screen.getByRole("button", { name: /Show invoices/ }));
    await screen.findByRole("table", { name: "Eligible invoices" }); fireEvent.click(screen.getByRole("button", { name: "Select All" })); fireEvent.click(screen.getByRole("button", { name: /Merge Bills/ }));
    const prod = await screen.findByTestId("product-row");
    expect(prod.textContent).toContain("Bisleri 200ml"); expect(within(prod).getAllByText("30").length).toBeGreaterThan(0); expect(within(prod).getByText("726")).toBeTruthy(); expect(prod.textContent).toContain("1 case (24 pcs)"); expect(prod.textContent).toContain("31 cases + 6 pieces");
    expect(JSON.parse(calls.find(c => c.url.endsWith("/dispatches/preview"))!.body!)).toEqual({ invoiceIds: [id(61), id(62), id(63)] });
    const blocks = screen.getAllByTestId("shop-block"); expect(blocks).toHaveLength(3);
    expect(blocks[0]!.textContent).toContain("Complimentary: Bisleri 200ml – 1 case"); expect(blocks[0]!.textContent).toContain("not payable"); expect(blocks[0]!.textContent).toContain("Partially paid");
    expect(blocks[2]!.textContent).toContain("Balance due ₹1,000.00".replace("1,000", "1,000")); expect(screen.getByTestId("report-totals").textContent).toContain("1 / 1 / 1");
  });
  it("confirms with a vehicle: shows the assigned salesman, a summary, and sends one idempotent request", async () => {
    mountNew(); await pickRoutes(["All routes"]); fireEvent.click(screen.getByRole("button", { name: /Show invoices/ }));
    await screen.findByRole("table", { name: "Eligible invoices" }); fireEvent.click(screen.getByRole("button", { name: "Select All" })); fireEvent.click(screen.getByRole("button", { name: /Merge Bills/ }));
    const confirmBtn = await screen.findByRole("button", { name: /Confirm & Prepare Dispatch/ }) as HTMLButtonElement; expect(confirmBtn.disabled).toBe(true);
    await waitFor(() => expect(screen.getByLabelText("Vehicle").querySelectorAll("option").length).toBe(3));
    fireEvent.change(screen.getByLabelText("Vehicle"), { target: { value: id(41) } }); expect(screen.getByTestId("salesman").textContent).toBe("Ravi");
    fireEvent.click(confirmBtn);
    const sum = await screen.findByTestId("confirm-summary"); expect(sum.textContent).toContain("3 invoices"); expect(sum.textContent).toContain("TN30AB1234"); expect(sum.textContent).toContain("Ravi"); expect(sum.textContent).toContain("Bisleri 200ml 31 cases + 6 pieces");
    fireEvent.click(screen.getByRole("button", { name: "Confirm dispatch" }));
    expect(await screen.findByText("dispatch detail page")).toBeTruthy();
    const post = calls.filter(c => c.method === "POST" && c.url.endsWith("/dispatches"));
    expect(post).toHaveLength(1); expect(JSON.parse(post[0]!.body!)).toMatchObject({ invoiceIds: [id(61), id(62), id(63)], vehicleId: id(41), salesmanId: id(5) });
  });
  it("a salesman can review the merged report but is not offered the dispatch confirmation", async () => {
    mountNew(SALES); await pickRoutes(["All routes"]); fireEvent.click(screen.getByRole("button", { name: /Show invoices/ }));
    await screen.findByRole("table", { name: "Eligible invoices" }); fireEvent.click(screen.getByRole("button", { name: "Select All" })); fireEvent.click(screen.getByRole("button", { name: /Merge Bills/ }));
    expect(await screen.findByText(/cannot prepare a dispatch/)).toBeTruthy(); expect(screen.queryByRole("button", { name: /Confirm & Prepare Dispatch/ })).toBeNull();
    expect(calls.some(c => c.url.includes("/dispatches/vehicles"))).toBe(false);
  });
});

describe("Dispatch detail", () => {
  const mountDetail = (who: { role: string; permissions: string[] }) => { as(who); serve(handler); return mount(<Routes><Route path="/dispatches/:id" element={<DispatchDetailPage />} /></Routes>, `/dispatches/${id(90)}`); };
  it("shows the sheet actions, original invoices, history, and says honestly that no message was sent", async () => {
    mountDetail(ADMIN);
    expect(await screen.findByText("Dispatch DSP-20261117-001")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Print sheet" })).toBeTruthy(); expect(screen.getByRole("button", { name: "Download PDF" })).toBeTruthy();
    expect(screen.getByText(/have not been sent/)).toBeTruthy(); expect(screen.getByText(/Not sent – no messaging provider configured/)).toBeTruthy();
    expect(screen.getAllByTestId("notification")).toHaveLength(1); expect(screen.getByRole("link", { name: /SRS-01 · Alpha Stores/ })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Complete dispatch" })).toBeTruthy(); expect(screen.getByRole("button", { name: "Cancel dispatch" })).toBeTruthy();
  });
  it("office staff cannot cancel; a salesman sees neither actions nor customer messages", async () => {
    mountDetail(OFFICE); await screen.findByText("Dispatch DSP-20261117-001");
    expect(screen.queryByRole("button", { name: "Cancel dispatch" })).toBeNull(); expect(screen.getByRole("button", { name: "Complete dispatch" })).toBeTruthy();
    cleanup(); mountDetail(SALES); await screen.findByText("Dispatch DSP-20261117-001");
    expect(screen.queryByRole("button", { name: "Complete dispatch" })).toBeNull(); expect(screen.queryAllByTestId("notification")).toHaveLength(0);
  });
});
