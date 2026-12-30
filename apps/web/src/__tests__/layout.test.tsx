import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Layout } from "../features/layout/Layout.tsx";
import { useAuth } from "../lib/auth-store.ts";

/** The sidebar is permanent from 1024px up (no hamburger) and a drawer below it. matchMedia is scripted so each width is exercised. */
const me = { id: "00000000-0000-4000-8000-000000000001", fullName: "Test Person", email: null, phone: "9000000000", role: "ADMIN" as const, permissions: ["user:read", "user:read:customer", "user:create:staff", "product:write", "inventory:read", "delivery:read"], mustChangePassword: false };
let width = 1280; const listeners = new Set<() => void>();
const setWidth = (w: number) => { width = w; act(() => listeners.forEach(l => l())); };
const matches = (q: string) => { const m = /min-width:\s*(\d+)px/.exec(q); return m ? width >= Number(m[1]) : false; };

beforeEach(() => {
  cleanup(); document.body.style.overflow = ""; width = 1280; listeners.clear();
  vi.stubGlobal("matchMedia", (q: string) => ({ get matches() { return matches(q); }, media: q, addEventListener: (_: string, l: () => void) => listeners.add(l), removeEventListener: (_: string, l: () => void) => listeners.delete(l) }));
  vi.spyOn(globalThis, "fetch").mockImplementation(async () => new Response("{}", { status: 404, headers: { "Content-Type": "application/json" } }));
  useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: me });
});
afterEach(() => vi.unstubAllGlobals());

const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter initialEntries={["/users"]}>
  <Routes><Route element={<Layout />}><Route path="/users" element={<div>users page</div>} /><Route path="/products" element={<div>products page</div>} /></Route></Routes></MemoryRouter></QueryClientProvider>);
const side = () => document.querySelector("aside.x-side") as HTMLElement;
const burger = () => screen.queryByRole("button", { name: /navigation/i });

describe("responsive sidebar", () => {
  it.each([1024, 1280, 1920])("%ipx: permanent sidebar, no hamburger, nothing inert", (w) => {
    width = w; mount();
    expect(burger()).toBeNull(); expect(side().hasAttribute("inert")).toBe(false); expect(side().getAttribute("aria-hidden")).toBeNull();
    expect(screen.getByRole("link", { name: /^Products/ })).toBeTruthy();
  });

  it.each([1023, 820, 768, 390])("%ipx: collapsed behind a hamburger", (w) => {
    width = w; mount();
    expect(burger()).toBeTruthy(); expect(side().classList.contains("open")).toBe(false); expect(side().hasAttribute("inert")).toBe(true);
    expect(screen.queryByTestId("nav-scrim")).toBeNull();
  });

  it("the hamburger opens the drawer; the scrim closes it; the page behind does not scroll meanwhile", () => {
    width = 800; mount();
    fireEvent.click(burger()!);
    expect(side().classList.contains("open")).toBe(true); expect(side().hasAttribute("inert")).toBe(false); expect(document.body.style.overflow).toBe("hidden");
    expect(burger()!.getAttribute("aria-expanded")).toBe("true");
    fireEvent.click(screen.getByTestId("nav-scrim"));
    expect(side().classList.contains("open")).toBe(false); expect(document.body.style.overflow).toBe("");
  });

  it("choosing a nav item closes the drawer and goes to the page", () => {
    width = 800; mount();
    fireEvent.click(burger()!); fireEvent.click(screen.getByRole("link", { name: /^Products/, hidden: true }));
    expect(screen.getByText("products page")).toBeTruthy(); expect(side().classList.contains("open")).toBe(false);
  });

  it("Escape closes the drawer", () => {
    width = 800; mount(); fireEvent.click(burger()!);
    fireEvent.keyDown(document, { key: "Escape" });
    expect(side().classList.contains("open")).toBe(false);
  });

  it("growing the window to desktop width drops the drawer and the hamburger; shrinking brings the hamburger back", () => {
    width = 800; mount(); fireEvent.click(burger()!);
    setWidth(1400);
    expect(burger()).toBeNull(); expect(screen.queryByTestId("nav-scrim")).toBeNull(); expect(document.body.style.overflow).toBe(""); expect(side().hasAttribute("inert")).toBe(false);
    setWidth(700);
    expect(burger()).toBeTruthy(); expect(side().classList.contains("open")).toBe(false);          // does not reopen by itself
  });

  it("keeps every section, icon and the active highlight", () => {
    mount();
    for (const t of ["Home", "Delivery", "Stock", "Products", "People", "Help & Account"]) expect(document.querySelector("aside")!.textContent).toContain(t);
    expect(screen.getByRole("link", { name: /^Users/ }).classList.contains("active")).toBe(true);
    expect(side().querySelectorAll(".x-nav-item svg").length).toBeGreaterThan(10);
  });

  it("shows inventory links by permission: staff get the stock screens, a salesman only My Stock, a customer none", () => {
    mount();
    for (const l of ["Godown Stock", "Stock Inward", "Vehicles & Loading", "Stock Movements", "Damage & Adjustments", "Stock Reports"]) expect(screen.getByRole("link", { name: l })).toBeTruthy();
    expect(screen.queryByRole("link", { name: "My Stock" })).toBeNull();
    cleanup(); useAuth.setState({ user: { ...me, role: "SALESMAN" as never, permissions: ["stock:mine", "catalogue:read"] } });
    mount();
    expect(screen.getByRole("link", { name: "My Stock" })).toBeTruthy();
    expect(screen.queryByRole("link", { name: "Godown Stock" })).toBeNull();
    cleanup(); useAuth.setState({ user: { ...me, role: "CUSTOMER" as never, permissions: ["catalogue:read"] } });
    mount();
    expect(screen.queryByText("Inventory")).toBeNull();
    expect(screen.queryByRole("link", { name: "My Stock" })).toBeNull();
  });

  it("hides Categories, Brands and Manufacturers from a customer's menu but keeps them for staff", () => {
    mount();
    for (const l of ["Categories", "Brands", "Manufacturers"]) expect(screen.getByRole("link", { name: l })).toBeTruthy();
    cleanup(); useAuth.setState({ user: { ...me, role: "CUSTOMER" as never, permissions: ["catalogue:read", "order:place"] } });
    mount();
    for (const l of ["Categories", "Brands", "Manufacturers"]) expect(screen.queryByRole("link", { name: l })).toBeNull();
    expect(screen.getByRole("link", { name: "Products" })).toBeTruthy();
  });
});
