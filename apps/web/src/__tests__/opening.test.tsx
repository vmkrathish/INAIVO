import React from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { App, resetOpening } from "../app.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";
import { markSessionVerified, startup } from "../lib/session.ts";

/** Opening animation: signed-out cold start holds the sequence once and can be skipped; a saved session never waits for it. */
const me = { id: "00000000-0000-4000-8000-000000000001", fullName: "Test Person", email: null, phone: "9000000000", role: "ADMIN" as const, permissions: [], mustChangePassword: false };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
const mount = (path = "/") => render(
  <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
    <ToastProvider><MemoryRouter initialEntries={[path]}><App /></MemoryRouter></ToastProvider>
  </QueryClientProvider>);
const tagline = () => screen.queryByText("Powering Every Move.");
const passwordField = () => screen.queryByLabelText("Password");

beforeEach(() => {
  cleanup(); vi.restoreAllMocks(); vi.useFakeTimers(); localStorage.clear(); useAuth.getState().clear(); markSessionVerified(false); resetOpening();
  startup.openingMs = 1600;
  vi.spyOn(globalThis, "fetch").mockImplementation(async (url) => (String(url).includes("/auth/me") ? json(me) : json({}, 404)));
});
afterEach(() => { vi.useRealTimers(); startup.openingMs = 0; });

describe("opening animation", () => {
  it("signed-out cold start shows the opening for the full sequence, then sign-in", () => {
    mount();
    expect(tagline()).not.toBeNull(); expect(passwordField()).toBeNull();
    act(() => { vi.advanceTimersByTime(1500); });
    expect(tagline()).not.toBeNull();
    act(() => { vi.advanceTimersByTime(150); });
    expect(tagline()).toBeNull(); expect(passwordField()).not.toBeNull();
  });

  it("the sign-in page keeps its own tagline", () => {
    mount(); act(() => { vi.advanceTimersByTime(1700); });
    expect(screen.getByText("Trade Smarter. Grow Together.")).toBeTruthy();
    expect(tagline()).toBeNull();
  });

  it.each(["pointerdown", "keydown"])("%s skips the opening at once", (ev) => {
    mount(); expect(tagline()).not.toBeNull();
    act(() => { fireEvent(window, new Event(ev)); });
    expect(tagline()).toBeNull(); expect(passwordField()).not.toBeNull();
  });

  it("plays once per page load: signing out later does not replay it", () => {
    mount(); act(() => { vi.advanceTimersByTime(1700); });
    cleanup(); mount();
    expect(tagline()).toBeNull();
  });

  it("a saved session never waits for the 1.6 s sequence: it proceeds when the check ends (existing 450 ms minimum)", async () => {
    useAuth.setState({ accessToken: "access-1", refreshToken: "refresh-token-0123456789abcdef", user: me });
    mount();
    expect(screen.getByText("Checking your session…")).toBeTruthy();   // same screen while the check is pending
    await act(async () => { await vi.advanceTimersByTimeAsync(600); });
    expect(screen.queryByText("Checking your session…")).toBeNull();
    expect(screen.getAllByText("Test Person").length).toBeGreaterThan(0);
  });

  it("opening off (0 ms) goes straight to sign-in", () => {
    startup.openingMs = 0; mount();
    expect(tagline()).toBeNull(); expect(passwordField()).not.toBeNull();
  });

  it("password-reset links skip the opening", () => {
    mount("/reset-password?token=x");
    expect(tagline()).toBeNull();
  });

  it("a saved session the server rejects gets the same opening hold as a first launch (skippable), then sign-in", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ code: "UNAUTHORIZED", message: "no" }, 401));
    useAuth.setState({ accessToken: "stale", refreshToken: "refresh-token-0123456789abcdef", user: me });
    mount();
    await act(async () => { await vi.advanceTimersByTimeAsync(1000); });
    expect(screen.queryByText("Checking your session…")).not.toBeNull(); expect(passwordField()).toBeNull();   // still holding although the answer is in
    await act(async () => { await vi.advanceTimersByTimeAsync(800); });
    expect(passwordField()).not.toBeNull();
  });

  it("…and a tap skips that hold", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json({ code: "UNAUTHORIZED", message: "no" }, 401));
    useAuth.setState({ accessToken: "stale", refreshToken: "refresh-token-0123456789abcdef", user: me });
    mount();
    await act(async () => { await vi.advanceTimersByTimeAsync(600); });
    expect(passwordField()).toBeNull();
    await act(async () => { fireEvent(window, new Event("pointerdown")); await vi.advanceTimersByTimeAsync(10); });
    expect(passwordField()).not.toBeNull();
  });
});
