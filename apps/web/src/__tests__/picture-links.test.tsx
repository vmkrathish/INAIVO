import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, render, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { SignedImage, forgetPictureLinks } from "../components/ui.tsx";
import { useAuth } from "../lib/auth-store.ts";

/** A screen of pictures costs one request, and a picture seen once is not fetched again. */
const json = (b: unknown) => new Response(JSON.stringify(b), { status: 200, headers: { "Content-Type": "application/json" } });
const ids = Array.from({ length: 12 }, (_, i) => `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`);
let calls: string[];
beforeEach(() => {
  cleanup(); forgetPictureLinks(); calls = [];
  useAuth.setState({ accessToken: "a", refreshToken: "r".repeat(20), user: { id: ids[0], role: "ADMIN", permissions: [] } } as never);
  vi.spyOn(globalThis, "fetch").mockImplementation(async raw => {
    const url = String(raw); calls.push(url);
    const m = url.match(/download-urls\?ids=([0-9a-f,-]+)/);
    return m ? json({ items: m[1].split(",").map(id => ({ fileId: id, url: `https://f.example/${id}.png`, expiresInSeconds: 3600 })), missing: [] }) : json({}, );
  });
});
afterEach(() => vi.restoreAllMocks());
const grid = () => <QueryClientProvider client={new QueryClient()}>{ids.map(id => <SignedImage key={id} fileId={id} alt={id} fallback={<i />} />)}</QueryClientProvider>;

describe("picture links (React)", () => {
  it("twelve pictures on one screen are fetched with one request", async () => {
    render(grid());
    await waitFor(() => expect(document.querySelectorAll("img").length).toBe(12));
    expect(calls.filter(c => c.includes("/files/")).length).toBe(1);
  });
  it("coming back to the same screen asks for nothing and shows the pictures at once", async () => {
    const first = render(grid()); await waitFor(() => expect(document.querySelectorAll("img").length).toBe(12));
    first.unmount(); calls.length = 0;
    render(grid());
    expect(document.querySelectorAll("img").length).toBe(12);          // synchronously, from the remembered links
    await new Promise(r => setTimeout(r, 60));
    expect(calls.filter(c => c.includes("/files/")).length).toBe(0);
  });
});
