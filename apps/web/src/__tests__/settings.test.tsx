import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { ToastProvider } from "../components/ui.tsx";
import { SettingsPage } from "../features/settings/SettingsPage.tsx";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const base = { id: "00000000-0000-4000-8000-000000000001", fullName: "Test Person", email: null, phone: "9000000000", mustChangePassword: false };
const as = (role: string) => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { ...base, role, permissions: ["settings:read"] } as never });
const it_ = (key: string, group: string, label: string, kind: string, value: unknown, extra: Record<string, unknown> = {}) => ({ key, group, label, help: "help for " + label, kind, default: value, min: null, max: null, applied: true, value, isDefault: true, ...extra });
const data = (canEdit: boolean) => ({ canEdit, groups: ["Deliveries", "Reminders", "Payments (paused)"], items: [
  it_("delivery.max_attempts", "Deliveries", "Delivery attempts allowed", "int", 3, { min: 1, max: 10 }),
  it_("delivery.stock_posting", "Deliveries", "Post stock for manual invoices on delivery", "bool", false),
  it_("reminders.working_days", "Reminders", "Working days", "days", [1, 2, 3, 4, 5, 6]),
  it_("reminders.quiet_start", "Reminders", "Quiet hours start", "time", "21:00", { proposed: true }),
  it_("payments.settlement_shortage_threshold", "Payments (paused)", "Settlement shortage allowed (₹)", "num", 0, { applied: false, min: 0, max: 100000 })] });
let calls: { url: string; method: string; body?: string }[] = [];
const serve = (canEdit: boolean, put?: () => Response) => vi.spyOn(globalThis, "fetch").mockImplementation(async (u, init) => {
  const method = init?.method ?? "GET"; calls.push({ url: String(u), method, body: typeof init?.body === "string" ? init.body : undefined });
  if (method === "PUT") return put ? put() : json(data(true));
  return json(data(canEdit));
});
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } })}><ToastProvider><MemoryRouter><SettingsPage /></MemoryRouter></ToastProvider></QueryClientProvider>);

beforeEach(() => { calls = []; });
afterEach(() => { cleanup(); vi.restoreAllMocks(); useAuth.setState({ accessToken: null, refreshToken: null, user: null }); });

describe("Settings", () => {
  it("shows the settings read-only to office staff, with no save button", async () => {
    as("OFFICE_STAFF"); serve(false); mount();
    expect(await screen.findByText("Delivery attempts allowed")).toBeTruthy();
    expect(screen.getByText(/only the administrator can change them/i)).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Save changes/ })).toBeNull();
    expect((screen.getByLabelText("Delivery attempts allowed") as HTMLInputElement).disabled).toBe(true);
    expect((screen.getByLabelText("Post stock for manual invoices on delivery") as HTMLInputElement).checked).toBe(false);
  });

  it("flags the payment settings as not applied while Payments is paused", async () => {
    as("ADMIN"); serve(true); mount();
    expect(await screen.findByText("Not applied yet")).toBeTruthy();
    expect(screen.getByText(/Payments is paused/)).toBeTruthy();
  });

  it("lets the admin change only what they touched and sends just those values with a reason", async () => {
    as("ADMIN"); serve(true); mount();
    const n = await screen.findByLabelText("Delivery attempts allowed");
    expect((screen.getByRole("button", { name: /Save changes/ }) as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(n, { target: { value: "4" } });
    fireEvent.click(screen.getByLabelText("Fri"));   // untick a working day
    fireEvent.change(await screen.findByLabelText(/Reason for the change/), { target: { value: "busy season" } });
    fireEvent.click(screen.getByRole("button", { name: /Save changes \(2\)/ }));
    await waitFor(() => expect(calls.some(c => c.method === "PUT")).toBe(true));
    const put = calls.find(c => c.method === "PUT")!;
    expect(put.url).toContain("/settings");
    expect(JSON.parse(put.body!)).toEqual({ values: { "delivery.max_attempts": 4, "reminders.working_days": [1, 2, 3, 4, 6] }, reason: "busy season" });
  });

  it("turning a change back to the saved value means nothing is saved", async () => {
    as("ADMIN"); serve(true); mount();
    const n = await screen.findByLabelText("Delivery attempts allowed");
    fireEvent.change(n, { target: { value: "5" } });
    fireEvent.change(n, { target: { value: "3" } });
    expect((screen.getByRole("button", { name: /Save changes/ }) as HTMLButtonElement).disabled).toBe(true);
  });

  it("shows the server's message when a value is refused and keeps the edit", async () => {
    as("ADMIN"); serve(true, () => json({ code: "INVALID_SETTING", message: "Delivery attempts allowed: must be between 1 and 10" }, 400)); mount();
    const n = await screen.findByLabelText("Delivery attempts allowed");
    fireEvent.change(n, { target: { value: "30" } });
    fireEvent.click(screen.getByRole("button", { name: /Save changes/ }));
    expect(await screen.findByText(/must be between 1 and 10/)).toBeTruthy();
    expect((screen.getByLabelText("Delivery attempts allowed") as HTMLInputElement).value).toBe("30");
  });

  it("marks values the business has not confirmed as proposed, and only those", async () => {
    as("ADMIN"); serve(true); mount();
    await screen.findByText("Quiet hours start");
    expect(screen.getAllByText("Proposed - not confirmed")).toHaveLength(1);
  });

  it("says which values were never saved (they are the built-in default), and shows nothing for a saved value", async () => {
    as("ADMIN");
    const d = data(true); d.items[0] = { ...d.items[0], isDefault: false, value: 5 } as never;   // delivery.max_attempts was saved by the owner
    vi.spyOn(globalThis, "fetch").mockImplementation(async () => json(d));
    mount();
    await screen.findByText("Delivery attempts allowed");
    expect(screen.queryByTestId("default-delivery.max_attempts")).toBeNull();
    expect(screen.getByTestId("default-delivery.stock_posting").textContent).toBe("Default - never saved");
  });

  it("shows unsaved changes, warns before the tab closes, and discards them on request", async () => {
    as("ADMIN"); serve(true); mount();
    const n = await screen.findByLabelText("Delivery attempts allowed");
    expect(screen.queryByText(/unsaved change/)).toBeNull();
    fireEvent.change(n, { target: { value: "5" } });
    expect(await screen.findByText(/You have 1 unsaved change/)).toBeTruthy();
    const ev = new Event("beforeunload", { cancelable: true }); window.dispatchEvent(ev);
    expect(ev.defaultPrevented).toBe(true);
    fireEvent.click(screen.getByRole("button", { name: "Discard changes" }));
    await waitFor(() => expect(screen.queryByText(/unsaved change/)).toBeNull());
    expect((screen.getByLabelText("Delivery attempts allowed") as HTMLInputElement).value).toBe("3");
    const ev2 = new Event("beforeunload", { cancelable: true }); window.dispatchEvent(ev2);
    expect(ev2.defaultPrevented).toBe(false);
  });
});
