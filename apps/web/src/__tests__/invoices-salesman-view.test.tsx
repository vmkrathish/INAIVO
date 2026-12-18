import React from "react";
import { cleanup, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { InvoicesPage } from "../features/invoices/InvoicesPage.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { PERMS } from "./perm-fixtures.ts";

// A salesman is a staff-side viewer of the Invoices page. Now that request:bill:create is gone, sale:create is what tells him from a customer.
const base = { id: "00000000-0000-4000-8000-000000000003", fullName: "Test Person", email: null, phone: "9865882977", mustChangePassword: false, avatarFileId: null };
const as = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, role, permissions } as never });
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter><InvoicesPage /></MemoryRouter></QueryClientProvider>);

beforeEach(() => {
  cleanup(); localStorage.clear();
  vi.spyOn(globalThis, "fetch").mockImplementation(async () => new Response(JSON.stringify({ items: [], total: 0, summary: {} }), { status: 200, headers: { "Content-Type": "application/json" } }));
});
afterEach(() => vi.unstubAllGlobals());

describe("Invoices page by role", () => {
  it("a salesman gets the staff page, not the customer's 'My invoices'", async () => {
    as("SALESMAN", PERMS.SALESMAN); mount();
    expect(await screen.findByRole("heading", { name: "Invoices" })).toBeTruthy();
    expect(screen.queryByText("My invoices")).toBeNull();
  });
  it("a customer (no staff permission, no sale:create) still gets 'My invoices'", async () => {
    as("CUSTOMER", ["invoice:read", "order:read"]); mount();
    expect(await screen.findByRole("heading", { name: "My invoices" })).toBeTruthy();
  });
});
