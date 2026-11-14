import { beforeEach, describe, expect, it, vi } from "vitest";
import { z } from "zod";
import { api, ApiError } from "../api.ts";
import { useAuth } from "../auth-store.ts";

const ok = (body: unknown, status = 200) => Promise.resolve(new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } }));

beforeEach(() => { useAuth.getState().clear(); vi.restoreAllMocks(); });

describe("api client", () => {
  it("sends the bearer token and validates the response against the contract", async () => {
    useAuth.setState({ accessToken: "abc" });
    const spy = vi.spyOn(globalThis, "fetch").mockImplementation(() => ok({ id: 1 }));
    expect(await api("/x", {}, z.object({ id: z.number() }))).toEqual({ id: 1 });
    expect(new Headers((spy.mock.calls[0][1] as RequestInit).headers).get("Authorization")).toBe("Bearer abc");
  });
  it("rejects a response that does not match the contract", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(() => ok({ id: "nope" }));
    await expect(api("/x", {}, z.object({ id: z.number() }))).rejects.toMatchObject({ status: 500, code: "CONTRACT_MISMATCH" });
  });
  it("turns server errors into ApiError with the stable code", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(() => ok({ code: "INSUFFICIENT_STOCK", message: "Only 4 pieces available" }, 409));
    const err = await api("/x", {}, z.object({})).catch((e) => e);
    expect(err).toBeInstanceOf(ApiError);
    expect(err).toMatchObject({ status: 409, code: "INSUFFICIENT_STOCK", message: "Only 4 pieces available" });
  });
  it("refreshes once on 401 and retries the request", async () => {
    useAuth.setState({ accessToken: "old", refreshToken: "r1" });
    const user = { id: crypto.randomUUID(), email: "a@example.com", fullName: "A", phone: "9000000000", role: "ADMIN", permissions: [], mustChangePassword: false };
    let calls = 0;
    vi.spyOn(globalThis, "fetch").mockImplementation((url) => {
      if (String(url).endsWith("/auth/refresh")) return ok({ accessToken: "new", refreshToken: "r2", user });
      return ++calls === 1 ? ok({ code: "UNAUTHORIZED", message: "x" }, 401) : ok({ id: 7 });
    });
    expect(await api("/x", {}, z.object({ id: z.number() }))).toEqual({ id: 7 });
    expect(useAuth.getState()).toMatchObject({ accessToken: "new", refreshToken: "r2" });
  });
});
