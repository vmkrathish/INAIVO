import { beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { NotificationBell, notificationPath } from "../features/layout/NotificationBell.tsx";

const n = { id: "00000000-0000-4000-8000-000000000001", title: "Order placed", body: "Alpha Stores", kind: "ORDER", referenceType: null, referenceId: null, readAt: null as string | null, createdAt: "2026-12-28T10:00:00Z" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter><NotificationBell /></MemoryRouter></QueryClientProvider>);

beforeEach(() => { cleanup(); vi.restoreAllMocks(); });

describe("notification bell", () => {
  it("shows the unread number, lists them, and marks one as read", async () => {
    let read = false; const posts: string[] = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
      if (init?.method === "POST") { posts.push(String(url)); read = true; return new Response(null, { status: 204 }); }
      return json({ unread: read ? 0 : 1, items: [{ ...n, readAt: read ? "2026-12-28T11:00:00Z" : null }] });
    });
    mount();
    fireEvent.click(await screen.findByRole("button", { name: "Notifications, 1 new" }));
    expect(screen.getByText("Order placed")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Mark read" }));
    await waitFor(() => expect(screen.queryByRole("button", { name: "Mark read" })).toBeNull());
    expect(posts[0]).toContain(`/notifications/${n.id}/read`);
    expect(screen.getByRole("button", { name: "Notifications" })).toBeTruthy();
  });

  it("deletes a notification so it does not come back", async () => {
    let gone = false; const calls: string[] = [];
    vi.spyOn(globalThis, "fetch").mockImplementation(async (url, init) => {
      if (init?.method === "DELETE") { calls.push(String(url)); gone = true; return new Response(null, { status: 204 }); }
      return json({ unread: gone ? 0 : 1, items: gone ? [] : [n] });
    });
    mount();
    fireEvent.click(await screen.findByRole("button", { name: "Notifications, 1 new" }));
    fireEvent.click(screen.getByRole("button", { name: "Delete notification: Order placed" }));
    await waitFor(() => expect(screen.queryByText("Order placed")).toBeNull());
    expect(calls[0]).toContain(`/notifications/${n.id}`);
  });

  it("knows where a notification leads", () => {
    expect(notificationPath({ kind: "PRICE_REQUESTED", referenceType: "product", referenceId: n.id })).toBe("/approvals");
    expect(notificationPath({ kind: "ORDER", referenceType: "order", referenceId: n.id })).toBe(`/orders/${n.id}`);
    expect(notificationPath(n)).toBeNull();
  });
});
