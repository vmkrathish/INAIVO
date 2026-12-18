import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../../../components/ui.tsx";
import { useAuth } from "../../../lib/auth-store.ts";
import { CreateBillPage } from "../CreateBillPage.tsx";

// Opening Create Bill from a customer's profile preselects that customer, but only when the server's own picker offers them to this user.

const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const HILL = { id: U(2), customerCode: "CUS-0002", shopName: "Hill Shop", ownerName: "Mani", city: "Kallakurichi", phone: "9000000002" };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
let pickerRows: unknown[] = [HILL];
const asks: string[] = [];

beforeEach(() => {
  asks.length = 0;
  pickerRows = [HILL];
  vi.spyOn(globalThis, "fetch").mockImplementation(async url => {
    const u = String(url).replace(/^.*\/api\/v1/, ""), path = u.split("?")[0]!;
    asks.push(u);
    if (path === "/orders/flow") return json({ enabled: true });
    if (path === "/orders/customer-picker") return json(pickerRows);
    if (path === "/orders/catalogue") return json([]);
    return json({ code: "NOT_STUBBED", message: path }, 404);
  });
  useAuth.setState({ accessToken: "t", refreshToken: "r", user: { id: U(99), fullName: "Tester", email: null, phone: "1", role: "OFFICE_STAFF" as never, permissions: ["order:read", "order:create", "order:manage", "catalogue:read"], mustChangePassword: false } as never });
});
afterEach(() => { cleanup(); vi.restoreAllMocks(); });

const open = (qs: string) => render(
  <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={[`/create-bill${qs}`]}>
    <Routes><Route path="/create-bill" element={<CreateBillPage />} /></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);

describe("Create Bill opened from a customer profile", () => {
  it("preselects the customer when the picker offers them", async () => {
    open(`?customer=${HILL.id}&q=CUS-0002`);
    const picked = await screen.findByTestId("picked-customer");
    expect(picked.textContent).toContain("Hill Shop");
    expect(asks.some(a => a.startsWith("/orders/customer-picker") && a.includes("search=CUS-0002"))).toBe(true);
  });

  it("does not preselect a customer the picker does not offer (for example a salesman's off-route shop) and says so", async () => {
    pickerRows = [];
    open(`?customer=${HILL.id}&q=CUS-0002`);
    expect(await screen.findByText(/cannot be selected here/)).toBeTruthy();
    expect(screen.queryByTestId("picked-customer")).toBeNull();
  });

  it("without a customer in the address the picker is left alone", async () => {
    open("");
    await screen.findByLabelText(/Order for/);
    await waitFor(() => expect(asks.some(a => a.startsWith("/orders/customer-picker"))).toBe(false));
    expect(screen.queryByTestId("picked-customer")).toBeNull();
  });
});
