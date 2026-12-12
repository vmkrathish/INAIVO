import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ProductsPage } from "../features/catalogue/ProductsPage.tsx";
import { ToastProvider, forgetPictureLinks } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const U = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const base = { description: null, barcode: null, manufacturerId: null, manufacturer: null, piecesPerCase: 12, pieceMrp: "10.00", caseMrp: "120.00", retailerCasePrice: "100.00", priceEffectiveFrom: null, hsnCode: null, taxRate: "5.00", imageFileId: null,
  packaging: { piecesPerCase: 12, halfCasePieces: 6, quarterCasePieces: 3 }, pendingPrice: null, pendingChangeRequests: 0, rejectionReason: null, categoryId: null, category: null, brandId: null, brand: null };
let calls: string[];
const as = (role: string, perms: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: U(1), fullName: "T", email: null, phone: "9", role, permissions: perms, mustChangePassword: false } as never });
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><ProductsPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
const names = () => Array.from(document.querySelectorAll(".x-pcard-name")).map(e => e.textContent);

beforeEach(() => {
  cleanup(); forgetPictureLinks(); calls = [];
  vi.spyOn(globalThis, "fetch").mockImplementation(async raw => {
    const url = String(raw); calls.push(url.replace(/^.*\/api\/v1/, ""));
    if (url.includes("/products")) {
      const status = new URL(url, "http://x").searchParams.get("status");
      const all = [{ ...base, id: U(1), productCode: "A1", name: "Approved Cola", status: "APPROVED" }, { ...base, id: U(2), productCode: "I1", name: "Old Sample", status: "INACTIVE" }];
      return json(!status ? all.filter(p => p.status === "APPROVED") : status !== "ALL" ? all.filter(p => p.status === status) : all);   // no status = what the server returns to people without product rights
    }
    return json([]);
  });
});
afterEach(() => vi.restoreAllMocks());

describe("Products default filter", () => {
  it("opens on Approved for staff and keeps Inactive one explicit click away", async () => {
    as("ADMIN", ["product:write", "inventory:read"]); mount();
    await waitFor(() => expect(names()).toEqual(["Approved Cola"]));
    expect(calls.find(c => c.startsWith("/products"))).toContain("status=APPROVED");
    expect(screen.getByRole("button", { name: "Approved" }).getAttribute("aria-pressed")).toBe("true");
    fireEvent.click(screen.getByRole("button", { name: "Inactive" }));
    await waitFor(() => expect(names()).toEqual(["Old Sample"]));
    fireEvent.click(screen.getByRole("button", { name: "All" }));
    await waitFor(() => expect(names()).toEqual(["Approved Cola", "Old Sample"]));
  });
  it("gives people without product rights no status filter at all (the server already returns only approved products)", async () => {
    as("CUSTOMER", []); mount();
    await waitFor(() => expect(names()).toEqual(["Approved Cola"]));
    expect(screen.queryByRole("button", { name: "Inactive" })).toBeNull();
    expect(calls.find(c => c.startsWith("/products"))).not.toContain("status=");
  });
});
