import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider, useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { Layout } from "../features/layout/Layout.tsx";
import { SignedImage, forgetPictureLinks } from "../components/ui.tsx";
import { api } from "../lib/api.ts";
import { useAuth } from "../lib/auth-store.ts";

const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const me = { id: "00000000-0000-4000-8000-000000000001", fullName: "Test Person", email: null, phone: "9000000000", role: "ADMIN" as const, permissions: ["product:write"], mustChangePassword: false };
const LOGO = "00000000-0000-4000-8000-0000000000aa";
let calls: string[];

beforeEach(() => {
  cleanup(); forgetPictureLinks(); try { localStorage.clear(); } catch { /* none */ } calls = [];
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: true, media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
  vi.spyOn(globalThis, "fetch").mockImplementation(async raw => {
    const url = String(raw); calls.push(url.replace(/^.*\/api\/v1/, ""));
    if (url.includes("/agency/profile")) return json({ displayName: "SRS Agency", logoFileId: LOGO, ownerName: null });
    if (url.includes("/products")) return json([]);
    const m = url.match(/download-urls\?ids=([0-9a-f,-]+)/);
    if (m) return json({ items: m[1].split(",").map(id => ({ fileId: id, url: `https://f.example/${id}.png`, expiresInSeconds: 3600 })), missing: [] });
    return json({});
  });
  useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: me });
});
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

function Page() { const q = useQuery({ queryKey: ["products", "x"], queryFn: () => api("/products", {}, z.array(z.unknown())) }); return <div>page {q.isFetching ? "loading" : "ready"}</div>; }
const n = (s: string) => calls.filter(c => c.includes(s)).length;

describe("web refresh", () => {
  it("tapping the agency name opens the Agency Profile page; the header has no refresh action", async () => {
    render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter><Routes><Route element={<Layout />}><Route index element={<Page />} /><Route path="agency" element={<div>AGENCY PROFILE PAGE</div>} /></Route></Routes></MemoryRouter></QueryClientProvider>);
    await waitFor(() => expect(screen.getByText("page ready")).toBeTruthy());
    await waitFor(() => expect(document.querySelector(".x-agency-logo img")).not.toBeNull());
    expect(screen.queryByRole("button", { name: /Refresh agency profile/ })).toBeNull();
    const profile = n("/agency/profile"), page = n("/products");
    fireEvent.click(screen.getByRole("link", { name: /Open agency profile/ }));
    await waitFor(() => expect(screen.getByText("AGENCY PROFILE PAGE")).toBeTruthy());
    expect(n("/agency/profile")).toBe(profile);       // navigation only: nothing was refetched by the tap
    expect(n("/products")).toBe(page);
  });

  it("a picture link that has expired is replaced once, and a picture that still fails shows the fallback instead of looping", async () => {
    render(<QueryClientProvider client={new QueryClient()}><SignedImage fileId={LOGO} alt="logo" fallback={<i data-testid="fb" />} /></QueryClientProvider>);
    const img = await waitFor(() => { const e = document.querySelector("img"); expect(e).not.toBeNull(); return e!; });
    fireEvent.error(img);
    await waitFor(() => expect(n("/files/download-urls")).toBe(2));
    // the renewed link is the same address, so the browser would not retry it: the fallback shows at once instead of leaving a broken picture
    await waitFor(() => expect(screen.getByTestId("fb")).toBeTruthy());
    expect(n("/files/download-urls")).toBe(2);
  });
});
