import { QueryClient } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { useAuth } from "../lib/auth-store.ts";
import { resetCacheOnUserChange } from "../lib/query-reset.ts";

const user = (id: string) => ({ id, role: "ADMIN", permissions: [] }) as never;
const session = (id: string) => ({ accessToken: "a", refreshToken: "r", user: user(id) });

describe("the query cache never outlives the signed-in person", () => {
  let qc: QueryClient, stop: () => void;
  beforeEach(() => { useAuth.getState().clear(); qc = new QueryClient(); stop = resetCacheOnUserChange(qc); });
  afterEach(() => { stop(); useAuth.getState().clear(); });

  it("is emptied on sign-out and when a different person signs in, but kept for the same person", () => {
    useAuth.getState().setSession(session("admin"));
    qc.setQueryData(["settings"], { editable: true });
    useAuth.getState().setUser(user("admin"));                    // the same person (a profile refresh): the cache stays
    expect(qc.getQueryData(["settings"])).toEqual({ editable: true });
    useAuth.getState().clear();                                    // sign-out
    expect(qc.getQueryData(["settings"])).toBeUndefined();
    qc.setQueryData(["settings"], { editable: true });
    useAuth.getState().setSession(session("office"));              // someone else signs in without a sign-out in between
    useAuth.getState().setSession(session("admin"));
    expect(qc.getQueryData(["settings"])).toBeUndefined();
  });
});
