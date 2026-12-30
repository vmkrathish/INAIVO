import React from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { App } from "../app.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { timeouts } from "../lib/api.ts";
import { isSessionVerified, markSessionVerified, startup } from "../lib/session.ts";

/** Start-up and session restoration, end to end through the real <App/> and the real api client, with a scripted server.
 *  Regression for: the splash "Checking your session…" never ending (a rejected saved session was never cleared, so sign-in bounced back into the check for ever). */
const me = { id: "00000000-0000-4000-8000-000000000001", fullName: "Test Person", email: null, phone: "9000000000", role: "ADMIN" as const, permissions: [], mustChangePassword: false };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
const seed = () => useAuth.setState({ accessToken: "access-1", refreshToken: "refresh-token-0123456789abcdef", user: me });
/** A token with no saved account (nothing to open with): the app must ask the server first. */
const seedTokenOnly = () => useAuth.setState({ accessToken: "access-1", refreshToken: "refresh-token-0123456789abcdef", user: null });
const hang = (init?: RequestInit) => new Promise<Response>((_, reject) => init?.signal?.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError"))));
type Handler = (path: string, init?: RequestInit) => Response | Promise<Response>;
let calls: string[] = [];
const serve = (h: Handler) => vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
  const path = new URL(String(url), "http://x").pathname.replace("/api/v1", ""); calls.push(path);
  return h(path, init as RequestInit | undefined) ?? json({ code: "NOT_FOUND", message: "none" }, 404);
});
const count = (p: string) => calls.filter(c => c === p).length;
const mount = (strict = false) => {
  const tree = <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider><MemoryRouter initialEntries={["/"]}><App /></MemoryRouter></ToastProvider></QueryClientProvider>;
  return render(strict ? <React.StrictMode>{tree}</React.StrictMode> : tree);
};
const signInShown = () => screen.findByLabelText("Password", {}, { timeout: 4000 });
const dashboardShown = () => screen.findAllByText("Test Person", {}, { timeout: 4000 });
const splash = () => screen.queryByText("Checking your session…");
const okMe: Handler = (p) => (p === "/auth/me" ? json(me) : (undefined as unknown as Response));

beforeEach(() => { cleanup(); vi.restoreAllMocks(); localStorage.clear(); calls = []; useAuth.getState().clear(); markSessionVerified(false); });
afterEach(() => { timeouts.request = 30_000; timeouts.session = 15_000; startup.deadlineMs = 30_000; });

describe("start-up: every path ends on the sign-in page, the dashboard, or a Retry screen", () => {
  it("1. first launch with no saved session goes straight to sign-in and asks the server nothing", async () => {
    serve(okMe); mount();
    await signInShown();
    expect(splash()).toBeNull(); expect(count("/auth/me")).toBe(0);
  });

  it("2. a valid saved session is restored, with a single /auth/me even under StrictMode's double effect", async () => {
    seed(); serve(okMe); mount(true);
    expect(splash()).toBeNull();                                       // the saved account opens the app; the server is asked behind it
    await dashboardShown();
    await waitFor(() => expect(isSessionVerified()).toBe(true));
    expect(count("/auth/me")).toBe(1);
  });

  it("3. an expired access token is refreshed once and the session carries on", async () => {
    seed(); let first = true;
    serve((p) => p === "/auth/me" ? (first ? ((first = false), json({ code: "UNAUTHORIZED", message: "x" }, 401)) : json(me))
      : p === "/auth/refresh" ? json({ accessToken: "access-2", refreshToken: "refresh-token-ABCDEFGHIJKLMNOP", user: me }) : (undefined as unknown as Response));
    mount(true);
    await dashboardShown();
    expect(count("/auth/refresh")).toBe(1);
    expect(useAuth.getState()).toMatchObject({ accessToken: "access-2", refreshToken: "refresh-token-ABCDEFGHIJKLMNOP" });
  });

  it("4a. a revoked or expired refresh token clears the session and lands on sign-in, with no redirect loop", async () => {
    seed();
    serve((p) => p === "/auth/me" ? json({ code: "UNAUTHORIZED", message: "x" }, 401) : p === "/auth/refresh" ? json({ code: "INVALID_REFRESH_TOKEN", message: "x" }, 401) : (undefined as unknown as Response));
    mount(true);
    await signInShown();
    expect(useAuth.getState().accessToken).toBeNull(); expect(useAuth.getState().user).toBeNull();
    await new Promise(r => setTimeout(r, 900));                       // a loop would keep asking
    expect(splash()).toBeNull(); expect(count("/auth/me")).toBe(1); expect(count("/auth/refresh")).toBe(1);
  });

  it("4b. a token the server still rejects after a successful refresh is dropped, not retried for ever", async () => {
    seed();
    serve((p) => p === "/auth/me" ? json({ code: "UNAUTHORIZED", message: "x" }, 401) : p === "/auth/refresh" ? json({ accessToken: "access-2", refreshToken: "refresh-token-ABCDEFGHIJKLMNOP", user: me }) : (undefined as unknown as Response));
    mount();
    await signInShown();
    expect(useAuth.getState().accessToken).toBeNull();
    await new Promise(r => setTimeout(r, 900));
    expect(count("/auth/me")).toBe(2); expect(count("/auth/refresh")).toBe(1);   // original + one retry after the refresh, then stop
  });

  it("5. backend unavailable: a clear connection error with Retry, the saved session is kept, and Retry recovers", async () => {
    seedTokenOnly(); let up = false;
    serve((p) => { if (!up) throw new TypeError("Failed to fetch"); return p === "/auth/me" ? json(me) : (undefined as unknown as Response); });
    mount();
    expect(await screen.findByText(/Unable to connect to the INAIVO server/, {}, { timeout: 4000 })).toBeTruthy();
    expect(splash()).toBeNull(); expect(useAuth.getState().accessToken).toBe("access-1");
    up = true; fireEvent.click(screen.getByRole("button", { name: /Retry/ }));
    await dashboardShown();
  });

  it("5b. a 503 from the server also shows Retry and keeps the session", async () => {
    seedTokenOnly(); serve(() => json({ code: "UNAVAILABLE", message: "x" }, 503));
    mount();
    expect(await screen.findByText(/busy right now/, {}, { timeout: 4000 })).toBeTruthy();
    expect(useAuth.getState().accessToken).toBe("access-1");
  });

  it("6a. a backend that never answers ends the wait with a timeout message and Retry (session kept)", async () => {
    timeouts.session = 80; startup.deadlineMs = 400; seedTokenOnly();
    serve((_p, init) => hang(init));
    mount();
    expect(await screen.findByText(/taking too long to respond/, {}, { timeout: 4000 })).toBeTruthy();
    expect(screen.getByRole("button", { name: /Retry/ })).toBeTruthy();
    expect(splash()).toBeNull(); expect(useAuth.getState().refreshToken).toBeTruthy();
  });

  it("6b. a slow backend is never waited for when the account is saved", async () => {
    seed(); serve((_p, init) => hang(init));
    mount();
    expect(splash()).toBeNull();
    await dashboardShown();
  });

  it.each([["no network", () => { throw new TypeError("Failed to fetch"); }], ["a server error", () => json({ code: "X", message: "x" }, 503)], ["an odd refusal", () => json({ code: "X", message: "x" }, 404)]])(
    "6d. %s never signs out a saved account", async (_n, answer) => {
      seed(); serve(answer as Handler); mount();
      await dashboardShown();
      await new Promise(r => setTimeout(r, 300));
      expect(useAuth.getState().refreshToken).toBeTruthy(); expect(screen.queryByLabelText("Password")).toBeNull();
    });

  it("6e. a refresh that fails without a verdict keeps the saved account", async () => {
    seed(); serve((p) => p === "/auth/refresh" ? json({ code: "X", message: "x" }, 403) : json({ code: "UNAUTHORIZED", message: "x" }, 401));
    mount();
    await dashboardShown();
    await new Promise(r => setTimeout(r, 300));
    expect(useAuth.getState().refreshToken).toBeTruthy();
  });

  it("6c. the whole check has a hard deadline even when each step is within its own limit", async () => {
    timeouts.session = 5_000; startup.deadlineMs = 300; seedTokenOnly();
    serve((_p, init) => hang(init));
    mount();
    expect(await screen.findByText(/taking too long to respond/, {}, { timeout: 3000 })).toBeTruthy();
  });

  it("7. the network drops between the 401 and the refresh: the session is kept and Retry completes it", async () => {
    seedTokenOnly(); let online = false, meCalls = 0;
    serve((p) => {
      if (p === "/auth/me") return ++meCalls === 1 || !online ? json({ code: "UNAUTHORIZED", message: "x" }, 401) : json(me);
      if (p === "/auth/refresh") { if (!online) throw new TypeError("Failed to fetch"); return json({ accessToken: "access-2", refreshToken: "refresh-token-ABCDEFGHIJKLMNOP", user: me }); }
      return undefined as unknown as Response;
    });
    mount();
    expect(await screen.findByText(/Unable to connect to the INAIVO server/, {}, { timeout: 4000 })).toBeTruthy();
    expect(useAuth.getState().refreshToken).toBe("refresh-token-0123456789abcdef");   // the refresh token was NOT thrown away
    online = true; fireEvent.click(screen.getByRole("button", { name: /Retry/ }));
    await dashboardShown();
    expect(useAuth.getState().refreshToken).toBe("refresh-token-0123456789abcdef");   // still the original: nothing was lost
  });

  it("8. refreshing the browser while signed in restores the session again", async () => {
    seed(); serve(okMe);
    const first = mount(); await dashboardShown(); first.unmount();
    markSessionVerified(false);                                         // a new page load: module state is gone, the saved session is not
    mount(); await dashboardShown();
    expect(count("/auth/me")).toBe(2);
  });

  it("9. sign-out, then a fresh launch, goes to sign-in without contacting the server", async () => {
    seed(); serve(okMe);
    const first = mount(); await dashboardShown(); first.unmount();
    useAuth.getState().clear();                                         // what Sign out does
    expect(isSessionVerified()).toBe(false);
    calls = []; mount(true);
    await signInShown();
    expect(count("/auth/me")).toBe(0); expect(splash()).toBeNull();
  });

  it("the offline screen offers a way out: Sign in again clears the saved session", async () => {
    seedTokenOnly(); serve(() => { throw new TypeError("Failed to fetch"); });
    mount();
    fireEvent.click(await screen.findByRole("button", { name: "Sign in again" }, { timeout: 4000 }));
    await signInShown();
    expect(useAuth.getState().accessToken).toBeNull();
  });
});
