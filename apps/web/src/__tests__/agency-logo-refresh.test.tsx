import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { AgencyPage } from "../features/agency/AgencyPage.tsx";
import { ToastProvider } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

/** The logo changes on screen the moment it is saved, a manual Refresh reads the server again, and a failed replacement keeps the old logo. */
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });
const A = "11111111-1111-4111-8111-111111111111", B = "22222222-2222-4222-8222-222222222222";
const PROFILE = { legalName: "", displayName: "SRS Agency", gstin: "33BBUPK9981Q1ZC", addressLine1: "Vayakkadhu", addressLine2: null, locality: null, city: "Sankari", district: "Salem", state: "Tamil Nadu", postalCode: "637301",
  countryCode: "IN", phone: "9865882977", email: "a@b.in", invoicePrefix: "INV", invoiceFooter: null, timezone: "Asia/Kolkata", currencyCode: "INR", taxEnabled: true, ownerName: "M Kumar", logoFileId: A, updatedAt: "2026-11-16T00:00:00Z" };
let server: { logo: string | null }; let calls: string[]; let storageFails: boolean;
const urlFor = (id: string) => `https://files.example/${id}.png`;
const asAdmin = () => useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: "00000000-0000-4000-8000-000000000001", fullName: "M Kumar", email: null, phone: "9865882977", role: "ADMIN", permissions: ["agency:read", "agency:write", "file:upload:agency"], mustChangePassword: false } } as never);
const mount = () => render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><ToastProvider><MemoryRouter><AgencyPage /></MemoryRouter></ToastProvider></QueryClientProvider>);
const logoSrc = () => (document.querySelector('img[alt="SRS Agency logo"]') as HTMLImageElement | null)?.src ?? null;

beforeEach(() => {
  URL.createObjectURL = () => "blob:preview"; URL.revokeObjectURL = () => undefined;
  cleanup(); try { localStorage.clear(); } catch { /* none */ } asAdmin(); server = { logo: A }; calls = []; storageFails = false;
  vi.spyOn(globalThis, "fetch").mockImplementation(async (rawInput, init) => {
    const url = String(rawInput), method = init?.method ?? "GET"; calls.push(`${method} ${url.replace(/^.*\/api\/v1/, "")}`);
    if (url.includes("/capabilities")) return json({ agencyAddressDetail: true });
    if (url.includes("/agency/profile")) return json({ ...PROFILE, logoFileId: server.logo });
    if (url.endsWith("/agency/logo")) return json({ ...PROFILE, logoFileId: server.logo = B });
    if (url.includes("/files/upload-url")) return storageFails ? json({ code: "STORAGE_NOT_CONFIGURED", message: "File storage is not set up on the INAIVO server yet." }, 503) : json({ fileId: B, bucket: "agency-assets", path: "logo/b.png", uploadUrl: "https://storage.example/put?token=t", token: "t", method: "PUT", headers: { "Content-Type": "image/png" } }, 201);
    if (url.startsWith("https://storage.example")) return new Response("{}", { status: 200 });
    if (url.endsWith("/confirm")) return json({ id: B, bucketName: "agency-assets", originalFilename: "l.png", mimeType: "image/png", fileSizeBytes: 3, uploadStatus: "UPLOADED" });
    const m = url.match(/\/files\/download-urls\?ids=([0-9a-f,-]+)/);
    if (m) return json({ items: m[1].split(",").map(id => ({ fileId: id, url: urlFor(id), expiresInSeconds: 3600 })), missing: [] });
    return json({}, 404);
  });
});
afterEach(() => vi.restoreAllMocks());

const choose = async () => {
  await waitFor(() => expect(logoSrc()).toBe(urlFor(A)));
  const input = document.querySelector('input[type="file"]') as HTMLInputElement;
  fireEvent.change(input, { target: { files: [new File([new Uint8Array([0x89, 0x50])], "new.png", { type: "image/png" })] } });
  fireEvent.click(await screen.findByRole("button", { name: /Upload and use this logo/ }));
};

describe("agency logo refresh (React)", () => {
  it("shows the new logo at once after an upload, without a reload, and never the old one again", async () => {
    mount(); await choose();
    await waitFor(() => expect(logoSrc()).toBe(urlFor(B)));
    expect(await screen.findByText(/Agency logo updated/)).toBeTruthy();
    await new Promise(r => setTimeout(r, 50));
    expect(logoSrc()).toBe(urlFor(B));
  });

  it("keeps the saved logo and says so when the upload fails", async () => {
    mount(); storageFails = true; await choose();
    expect(await screen.findByText(/The logo was not changed\. File storage is not set up/)).toBeTruthy();
    expect(logoSrc()).toBe(urlFor(A)); expect(server.logo).toBe(A);
  });

  it("Refresh reads the profile and the picture link from the server again", async () => {
    mount(); await waitFor(() => expect(logoSrc()).toBe(urlFor(A)));
    server.logo = B;                                   // changed elsewhere (another device)
    calls.length = 0;
    fireEvent.click(screen.getByRole("button", { name: /Refresh/ }));
    await waitFor(() => expect(logoSrc()).toBe(urlFor(B)));
    expect(calls.some(c => c.startsWith("GET /agency/profile"))).toBe(true);
    expect(await screen.findByText(/Agency profile refreshed/)).toBeTruthy();
  });
});
