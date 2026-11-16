import { afterEach, describe, expect, it, vi } from "vitest";
import { ApiError, apiUpload } from "../lib/api.ts";

const slot = { fileId: "11111111-1111-4111-8111-111111111111", bucket: "agency-assets", path: "logo/x.png", uploadUrl: "https://storage.example/upload?token=t", token: "t", method: "PUT", headers: { "Content-Type": "image/png" } };
const fileOut = { id: slot.fileId, bucketName: "agency-assets", originalFilename: "logo.png", mimeType: "image/png", fileSizeBytes: 3, uploadStatus: "UPLOADED" };
const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const png = () => new File([new Uint8Array([0x89, 0x50, 0x4e])], "logo.png", { type: "image/png" });

afterEach(() => vi.unstubAllGlobals());

describe("agency logo upload", () => {
  it("asks for a slot, sends the bytes to storage, then confirms", async () => {
    const calls: string[] = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init?: RequestInit) => {
      calls.push(`${init?.method} ${url.replace(/^.*\/api\/v1/, "")}`);
      if (url.endsWith("/files/upload-url")) return json(201, slot);
      if (url.startsWith("https://storage.example")) return new Response("{}", { status: 200 });
      return json(200, fileOut);
    }));
    await expect(apiUpload(png(), "agency_logo")).resolves.toBe(slot.fileId);
    expect(calls[0]).toContain("POST /files/upload-url");
    expect(calls[1]).toContain("PUT https://storage.example");
    expect(calls[2]).toContain(`POST /files/${slot.fileId}/confirm`);
  });

  it("shows the server's own words when storage is not set up (503), not a generic error", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => json(503, { code: "STORAGE_NOT_CONFIGURED", message: "File storage is not set up on the INAIVO server yet. Ask the administrator to add the Supabase storage settings." })));
    const err = await apiUpload(png(), "agency_logo").catch(e => e) as ApiError;
    expect(err).toBeInstanceOf(ApiError);
    expect(err.status).toBe(503); expect(err.code).toBe("STORAGE_NOT_CONFIGURED"); expect(err.message).toContain("File storage is not set up");
  });

  it("reports a refused storage upload clearly", async () => {
    vi.stubGlobal("fetch", vi.fn(async (url: string) => url.endsWith("/files/upload-url") ? json(201, slot) : new Response("no", { status: 403 })));
    const err = await apiUpload(png(), "agency_logo").catch(e => e) as ApiError;
    expect(err.code).toBe("STORAGE_PUT_FAILED"); expect(err.message).toContain("File storage did not accept");
  });

  it("reports a dropped connection as a network error", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => { throw new TypeError("Failed to fetch"); }));
    const err = await apiUpload(png(), "agency_logo").catch(e => e) as ApiError;
    expect(err.isNetwork).toBe(true);
  });
});
