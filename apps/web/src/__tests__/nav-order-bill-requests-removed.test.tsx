import React from "react";
import { cleanup, render } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Layout } from "../features/layout/Layout.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { PERMS } from "./perm-fixtures.ts";

// The sidebar, exactly as each role sees it: Business Operations first, Inventory below it, Create Bill directly above Orders, no Bill Requests anywhere, Agency Profile for the administrator only.
const base = { id: "00000000-0000-4000-8000-000000000002", fullName: "Test Person", email: null, phone: "9865882977", mustChangePassword: false, avatarFileId: null };
const as = (role: string, permissions: string[]) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, role, permissions } as never });
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter><Routes><Route element={<Layout />}><Route index element={<div />} /></Route></Routes></MemoryRouter></QueryClientProvider>);
const titles = () => Array.from(document.querySelectorAll("aside .x-nav-title")).map(e => e.textContent ?? "");
const items = () => Array.from(document.querySelectorAll("aside .x-nav-item")).map(e => (e.textContent ?? "").replace(/\d+$/, "").replace(/(Paused|Soon)$/, "").trim());
const section = (name: string) => {
  const out: string[] = []; let on = false;
  for (const el of Array.from(document.querySelectorAll("aside .x-nav-title, aside .x-nav-item"))) {
    if (el.classList.contains("x-nav-title")) on = el.textContent === name; else if (on) out.push((el.textContent ?? "").replace(/\d+$/, "").replace(/(Paused|Soon)$/, "").trim());
  }
  return out;
};
const BUSINESS = ["Create Bill", "Orders", "Invoices", "Routes", "Deliveries", "Payments", "Returns", "Daily Closing"];
const INVENTORY = ["Godown Stock", "Stock Inward", "Vehicles & Loading", "Route Dispatches", "Stock Movements", "Damage & Adjustments", "Stock Reports"];

beforeEach(() => {
  cleanup(); localStorage.clear();
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: /min-width/.test(q), media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
  vi.spyOn(globalThis, "fetch").mockImplementation(async () => new Response(JSON.stringify({ code: "NOT_FOUND" }), { status: 404, headers: { "Content-Type": "application/json" } }));
});
afterEach(() => vi.unstubAllGlobals());

describe.each([["ADMIN"], ["OFFICE_STAFF"], ["SALESMAN"]] as const)("%s sidebar", role => {
  it("lists Business Operations before Inventory, with Create Bill directly above Orders, and no Bill Requests", () => {
    as(role, PERMS[role]); mount();
    const t = titles();
    expect(t.indexOf("People")).toBeLessThan(t.indexOf("Business Operations"));
    expect(t.indexOf("Business Operations")).toBeLessThan(t.indexOf("Inventory"));
    expect(t.indexOf("Inventory")).toBeLessThan(t.indexOf("Administration"));
    const biz = section("Business Operations");
    expect(biz.indexOf("Create Bill")).toBeGreaterThanOrEqual(0);
    expect(biz.indexOf("Orders")).toBe(biz.indexOf("Create Bill") + 1);
    expect(items().some(n => /Bill Requests/i.test(n))).toBe(false);
  });
});

describe("the exact order, for the role that holds every permission", () => {
  it("administrator: People, Business Operations, Inventory, Administration in the requested order", () => {
    as("ADMIN", PERMS.ADMIN); mount();
    expect(titles().filter(t => ["People", "Business Operations", "Inventory", "Administration"].includes(t))).toEqual(["People", "Business Operations", "Inventory", "Administration"]);
    expect(section("People")).toEqual(["Users", "Customers"]);
    expect(section("Business Operations").filter(n => BUSINESS.includes(n))).toEqual(BUSINESS);
    expect(section("Inventory").filter(n => INVENTORY.includes(n))).toEqual(INVENTORY);
    const admin = section("Administration");
    expect(admin.indexOf("Approvals")).toBeLessThan(admin.indexOf("Password Reset Requests"));
    expect(admin).toContain("Agency Profile");
  });
});

describe("Agency Profile and Create Bill by role", () => {
  it("only the administrator sees Agency Profile", () => {
    for (const role of ["OFFICE_STAFF", "SALESMAN"] as const) { cleanup(); as(role, PERMS[role]); mount(); expect(items().some(n => /^Agency Profile/.test(n)), role).toBe(false); }
    cleanup(); as("ADMIN", PERMS.ADMIN); mount(); expect(items().some(n => /^Agency Profile/.test(n))).toBe(true);
  });
  it("every role's Create Bill opens the one order screen (/create-bill); nobody gets two, and it sits directly above Orders", () => {
    for (const [role, to] of [["ADMIN", "/create-bill"], ["OFFICE_STAFF", "/create-bill"], ["SALESMAN", "/create-bill"]] as const) {
      cleanup(); as(role, PERMS[role]); mount();
      const links = Array.from(document.querySelectorAll("aside a")).filter(a => (a.textContent ?? "").startsWith("Create Bill"));
      expect(links.length, role).toBe(1); expect(links[0].getAttribute("href"), role).toBe(to);
      const names = Array.from(document.querySelectorAll("aside a")).map(a => a.textContent ?? "");
      expect(names.findIndex(n => n.startsWith("Orders")) - names.findIndex(n => n.startsWith("Create Bill")), role).toBe(1);
    }
  });
  it("no menu entry or route name mentions bill requests for any role", () => {
    for (const role of ["ADMIN", "OFFICE_STAFF", "SALESMAN"] as const) { cleanup(); as(role, PERMS[role]); mount(); expect(document.querySelector("aside")?.innerHTML).not.toMatch(/bill-requests|Bill Requests/i); }
  });
});
