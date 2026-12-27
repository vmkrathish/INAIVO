import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { PushPrompt } from "../features/layout/PushPrompt.tsx";
import { ToastProvider } from "../components/ui.tsx";

const registerDevice = vi.fn(async () => {});
let supported = true;
vi.mock("../lib/web-push.ts", () => ({ pushSupported: () => supported, registerDevice: () => registerDevice() }));

const show = () => render(<QueryClientProvider client={new QueryClient()}><ToastProvider><MemoryRouter><PushPrompt userId="u1" /></MemoryRouter></ToastProvider></QueryClientProvider>);
const browser = (permission: string, answer = "granted") => {
  vi.stubGlobal("Notification", { permission, requestPermission: vi.fn(async () => answer) });
  Object.defineProperty(navigator, "serviceWorker", { configurable: true, value: { addEventListener: vi.fn(), removeEventListener: vi.fn() } });
};

beforeEach(() => { supported = true; registerDevice.mockClear(); localStorage.clear(); });
afterEach(() => { vi.unstubAllGlobals(); delete (navigator as unknown as Record<string, unknown>).serviceWorker; });

describe("browser notifications", () => {
  it("asks, and registers this browser only after the person allows", async () => {
    browser("default"); show();
    expect(registerDevice).not.toHaveBeenCalled();
    fireEvent.click(screen.getByText("Allow notifications"));
    await waitFor(() => expect(registerDevice).toHaveBeenCalledTimes(1));
    await waitFor(() => expect(screen.queryByText("Allow notifications")).toBeNull());
  });
  it("does not register when the person refuses", async () => {
    browser("default", "denied"); show();
    fireEvent.click(screen.getByText("Allow notifications"));
    await waitFor(() => expect(screen.queryByText("Allow notifications")).toBeNull());
    expect(registerDevice).not.toHaveBeenCalled();
  });
  it("stays away for a while after Not now", () => {
    browser("default"); const first = show();
    fireEvent.click(screen.getByText("Not now")); first.unmount(); show();
    expect(screen.queryByText("Allow notifications")).toBeNull();
  });
  it("keeps an already allowed browser registered without asking", async () => {
    browser("granted"); show();
    expect(screen.queryByText("Allow notifications")).toBeNull();
    await waitFor(() => expect(registerDevice).toHaveBeenCalledTimes(1));
  });
  it("shows nothing where the browser cannot do it", () => {
    supported = false; show();
    expect(screen.queryByText("Allow notifications")).toBeNull();
  });
});

describe("service worker", () => {
  const listeners: Record<string, (e: any) => void> = {};
  const shown = vi.fn(async () => {}), opened = vi.fn(async () => {});
  const scope = { addEventListener: (n: string, f: (e: any) => void) => { listeners[n] = f; }, skipWaiting: vi.fn(), registration: { showNotification: shown }, clients: { matchAll: async () => [], openWindow: opened, claim: vi.fn() } };
  new Function("self", readFileSync(resolve(process.cwd(), "public/firebase-messaging-sw.js"), "utf8"))(scope);
  const run = async (name: string, event: object) => { let done: Promise<unknown> = Promise.resolve(); listeners[name]!({ ...event, waitUntil: (p: Promise<unknown>) => { done = p; } }); await done; };

  it("shows the alert and opens its page when tapped", async () => {
    const id = "0b6c1f0e-1111-4222-8333-944455556666";
    await run("push", { data: { json: () => ({ notification: { title: "New order", body: "Shop A" }, data: { referenceType: "order", referenceId: id } }) } });
    expect(shown).toHaveBeenCalledWith("New order", expect.objectContaining({ body: "Shop A", data: { path: `/orders/${id}` } }));
    await run("notificationclick", { notification: { close: vi.fn(), data: { path: `/orders/${id}` } } });
    expect(opened).toHaveBeenCalledWith(`/orders/${id}`);
  });
  it("opens the dashboard for anything it does not know", async () => {
    shown.mockClear();
    await run("push", { data: { json: () => ({ data: { referenceType: "order", referenceId: "../../evil" } }) } });
    expect(shown).toHaveBeenCalledWith("INAIVO", expect.objectContaining({ data: { path: "/" } }));
  });
});
