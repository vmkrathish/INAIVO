import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Layout } from "../features/layout/Layout.tsx";
import { forgetPictureLinks } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

/** Clicking the header logo opens a preview of the stored logo, for every role, without navigating. */
const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const LOGO = "00000000-0000-4000-8000-0000000000aa";
type Role = "ADMIN" | "OFFICE_STAFF" | "SALESMAN" | "CUSTOMER";
const user = (role: Role) => ({ id: "00000000-0000-4000-8000-000000000001", fullName: "Test Person", email: null, phone: "9000000000", role, permissions: ["product:write"], mustChangePassword: false });
let logo: string | null, downloads: number;

beforeEach(() => {
  cleanup(); forgetPictureLinks(); try { localStorage.clear(); } catch { /* none */ } logo = LOGO; downloads = 0;
  vi.stubGlobal("matchMedia", (q: string) => ({ matches: true, media: q, addEventListener: () => undefined, removeEventListener: () => undefined }));
  vi.spyOn(globalThis, "fetch").mockImplementation(async raw => {
    const url = String(raw);
    if (url.includes("/agency/profile")) return json({ displayName: "SRS Agency", logoFileId: logo, ownerName: null });
    const m = url.match(/download-urls\?ids=([0-9a-f,-]+)/);
    if (m) { downloads++; return json({ items: m[1].split(",").map(id => ({ fileId: id, url: `https://f.example/${id}.png`, expiresInSeconds: 3600 })), missing: [] }); }
    return json([]);
  });
});
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

const mount = (role: Role) => {
  useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: user(role) });
  render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><MemoryRouter><Routes><Route element={<Layout />}><Route index element={<div>home</div>} /><Route path="agency" element={<div>AGENCY PAGE</div>} /></Route></Routes></MemoryRouter></QueryClientProvider>);
};

describe("agency logo preview", () => {
  for (const role of ["ADMIN", "OFFICE_STAFF", "SALESMAN", "CUSTOMER"] as const) {
    it(`${role}: opens the stored logo, stays on the page, and closes with the button, outside tap and Escape`, async () => {
      mount(role);
      const btn = await screen.findByTestId("agency-logo-btn");
      await waitFor(() => expect(btn.querySelector("img")).not.toBeNull());
      const before = downloads;
      fireEvent.click(btn);
      const dlg = await screen.findByRole("dialog", { name: /SRS Agency logo/ });
      await waitFor(() => expect((dlg.querySelector("img.x-viewer-img") as HTMLImageElement | null)?.src).toBe(`https://f.example/${LOGO}.png`));
      expect(screen.queryByText("AGENCY PAGE")).toBeNull();   // no navigation, even for staff whose chip links to the profile
      expect(downloads).toBe(before);                           // the header's link was reused, not fetched again
      fireEvent.click(screen.getByRole("button", { name: "Close picture" })); await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
      fireEvent.click(btn); fireEvent.keyDown(window, { key: "Escape" }); await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
      fireEvent.click(btn); fireEvent.click(await screen.findByRole("dialog")); await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    });
  }

  it("staff can still open the Agency Profile from the name, and the logo is not inside the link", async () => {
    mount("ADMIN");
    const btn = await screen.findByTestId("agency-logo-btn");
    expect(btn.closest("a")).toBeNull();
    fireEvent.click(screen.getByRole("link", { name: /Open agency profile/ }));
    expect(await screen.findByText("AGENCY PAGE")).toBeTruthy();
  });

  it("with no logo it shows a clear card with the agency name, never a broken image", async () => {
    logo = null; mount("CUSTOMER");
    const btn = await screen.findByTestId("agency-logo-btn");
    await screen.findByText("SRS Agency");
    fireEvent.click(btn);
    const empty = await screen.findByTestId("agency-logo-empty");
    expect(empty.textContent).toMatch(/SRS Agency/); expect(empty.textContent).toMatch(/No logo/);
    expect(document.querySelector(".x-modal img")).toBeNull();
    fireEvent.keyDown(document, { key: "Escape" }); await waitFor(() => expect(screen.queryByTestId("agency-logo-empty")).toBeNull());
  });

  it("a logo that cannot be loaded is reported plainly", async () => {
    mount("SALESMAN");
    const btn = await screen.findByTestId("agency-logo-btn");
    await waitFor(() => expect(btn.querySelector("img")).not.toBeNull());
    fireEvent.click(btn);
    const dlg = await screen.findByRole("dialog", { name: /SRS Agency logo/ });
    const img = await waitFor(() => { const i = dlg.querySelector("img.x-viewer-img"); expect(i).not.toBeNull(); return i!; });
    fireEvent.error(img); fireEvent.error(dlg.querySelector("img.x-viewer-img") ?? img);
    expect(await screen.findByText(/could not be shown/)).toBeTruthy();
  });
});
