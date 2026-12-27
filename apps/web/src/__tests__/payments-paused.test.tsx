import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, render, screen } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { Layout } from "../features/layout/Layout.tsx";
import { PAYMENTS_PAUSED } from "../lib/features.ts";
import { useAuth } from "../lib/auth-store.ts";

// Payments is switched on (as in the app): the entry is a normal link.
const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const base = { id: "00000000-0000-4000-8000-000000000001", fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const as = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, role, permissions } as never });
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={["/"]}>
  <Routes><Route element={<Layout />}><Route index element={<div />} /></Route></Routes></MemoryRouter></ToastProvider></QueryClientProvider>);
beforeEach(() => { cleanup(); vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined })); vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({})); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe("Payments is switched on", () => {
  it("the switch is off", () => expect(PAYMENTS_PAUSED).toBe(false));
  it.each([["ADMIN"], ["OFFICE_STAFF"], ["SALESMAN"], ["CUSTOMER"]])("%s can open Payments from the menu", role => {
    as(role, ["payment:read"]); mount();
    expect(document.querySelector('aside a[href="/payments"]')).toBeTruthy();
  });
});
