import { afterEach, describe, expect, it, vi } from "vitest";

// Review mode is decided when the module loads (a build-time flag), so each case loads api.ts afresh with the flag it needs.
const load = async (flag: string) => { vi.resetModules(); vi.stubEnv("VITE_REVIEW_MODE", flag); return import("../lib/api.ts"); };
const ok = () => vi.spyOn(globalThis, "fetch").mockImplementation(async () => new Response(JSON.stringify({}), { status: 200 }));

describe("review mode", () => {
  afterEach(() => { vi.unstubAllEnvs(); vi.restoreAllMocks(); });
  it("sends reads but refuses every write before it leaves the browser", async () => {
    const { apiVoid, ApiError, REVIEW_MESSAGE, REVIEW_MODE } = await load("1"); const spy = ok();
    expect(REVIEW_MODE).toBe(true);
    await apiVoid("/products", { method: "GET" }); expect(spy).toHaveBeenCalledTimes(1);
    for (const method of ["POST", "PUT", "PATCH", "DELETE", "post"]) {
      const e = await apiVoid("/invoices/1/payments", { method }).catch(x => x);
      expect(e).toBeInstanceOf(ApiError); expect(e.code).toBe("REVIEW_READ_ONLY"); expect(e.message).toBe(REVIEW_MESSAGE);
    }
    expect(spy).toHaveBeenCalledTimes(1);     // nothing else reached the network
  });
  it("still lets a person sign in, refresh and sign out", async () => {
    const { apiVoid } = await load("1"); const spy = ok();
    for (const p of ["/auth/login", "/auth/refresh", "/auth/logout"]) await apiVoid(p, { method: "POST" });
    expect(spy).toHaveBeenCalledTimes(3);
  });
  it("only claims 'sanitized local copy' when the preview was started against a replica, and never outside review mode", async () => {
    vi.resetModules(); vi.stubEnv("VITE_REVIEW_MODE", "1"); vi.stubEnv("VITE_REVIEW_SOURCE", "replica");
    expect((await import("../lib/api.ts")).REVIEW_REPLICA).toBe(true);
    vi.resetModules(); vi.stubEnv("VITE_REVIEW_MODE", "1"); vi.stubEnv("VITE_REVIEW_SOURCE", "");
    expect((await import("../lib/api.ts")).REVIEW_REPLICA).toBe(false);          // default: the banner keeps saying real production data
    vi.resetModules(); vi.stubEnv("VITE_REVIEW_MODE", ""); vi.stubEnv("VITE_REVIEW_SOURCE", "replica");
    expect((await import("../lib/api.ts")).REVIEW_REPLICA).toBe(false);          // the source flag alone switches nothing on
  });
  it("words the refusal for what is being reviewed: production, the sanitized replica, or nothing at all outside review mode", async () => {
    const load2 = async (mode: string, source: string) => { vi.resetModules(); vi.stubEnv("VITE_REVIEW_MODE", mode); vi.stubEnv("VITE_REVIEW_SOURCE", source); return import("../lib/api.ts"); };
    const prod = await load2("1", ""); ok();
    expect(prod.REVIEW_MESSAGE).toMatch(/real production data/); expect(prod.REVIEW_MESSAGE).not.toMatch(/sanitized|local copy/);
    expect((await prod.apiVoid("/x", { method: "POST" }).catch(x => x)).message).toBe(prod.REVIEW_MESSAGE);
    const rep = await load2("1", "replica");
    expect(rep.REVIEW_MESSAGE).toMatch(/sanitized local copy of production data/); expect(rep.REVIEW_MESSAGE).not.toMatch(/real production data/);
    expect((await rep.apiVoid("/x", { method: "PATCH" }).catch(x => x)).message).toBe(rep.REVIEW_MESSAGE);
    const off = await load2("", "replica");     // the source flag alone changes nothing; no review wording, and writes are not refused
    expect(off.REVIEW_MESSAGE).toBe(""); const spy = ok();
    await off.apiVoid("/x", { method: "POST" }); expect(spy).toHaveBeenCalled();
  });
  it("does nothing when the flag is not set", async () => {
    const { apiVoid, REVIEW_MODE } = await load(""); const spy = ok();
    expect(REVIEW_MODE).toBe(false);
    await apiVoid("/invoices/1/payments", { method: "POST" }); expect(spy).toHaveBeenCalledTimes(1);
  });
});

// ---- no way round the guard: every network call of the app goes through lib/api.ts ------------------------------------------------------------------------------------
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";

function sources(dir: string): string[] {
  return readdirSync(dir).flatMap(n => { const p = join(dir, n); return statSync(p).isDirectory() ? (n === "__tests__" ? [] : sources(p)) : /\.(ts|tsx)$/.test(n) && !/\.test\./.test(n) && n !== "test-setup.ts" ? [p] : []; });
}

describe("review mode cannot be bypassed from inside the app", () => {
  it("only lib/api.ts talks to the network", () => {
    const offenders = sources(join(process.cwd(), "src")).filter(f => !f.endsWith(join("lib", "api.ts")))
      .filter(f => /(^|[^A-Za-z.])fetch\(|globalThis\.fetch|window\.fetch|XMLHttpRequest|sendBeacon|EventSource|new WebSocket|<form[^>]*\b(action|method)=/.test(readFileSync(f, "utf8")));
    expect(offenders).toEqual([]);
  });
  it("every write the app makes uses the shared client, so the guard sees it (the guarded send() is the only caller of fetch inside api.ts except the GET wake-up)", () => {
    const src = readFileSync(join(process.cwd(), "src", "lib", "api.ts"), "utf8");
    const calls = [...src.matchAll(/\b(await|void|return) fetch\(/g)].length;
    expect(calls).toBe(2);               // the GET wake-up and request(), which only send() / refreshSession() / apiUpload's storage PUT call
    expect(src).toMatch(/if \(REVIEW_MODE\)/);
  });
});

describe("the development proxy words its refusal for what is being reviewed", () => {
  const cfg = readFileSync(join(__dirname, "..", "..", "vite.config.ts"), "utf8");
  it("says 'real production data' by default and 'sanitized local copy' only for a replica review", () => {
    expect(cfg).toMatch(/replica \? "the sanitized local copy of production data" : "real production data"/);
    expect(cfg).toMatch(/const replica = review && /);                     // the source flag alone never switches wording (or the guard) on
    expect(cfg).toMatch(/if \(!review\) return;/);                          // outside review mode the proxy adds no guard and no review wording
  });
});
