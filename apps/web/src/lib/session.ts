import { UserOut } from "@inaivo/contracts";
import { api, ApiError, NETWORK_MESSAGE, timeouts } from "./api.ts";
import { useAuth } from "./auth-store.ts";

/** What the start-up check concluded. "offline" keeps the saved session: the server did not give a verdict. "invalid" means it did, and the session is gone. */
export type SessionResult = { status: "ok" } | { status: "offline"; message: string } | { status: "invalid" };

export const startup = { deadlineMs: 70_000, openingMs: 1600 };   // openingMs: how long a signed-out cold start holds the opening sequence (0 = off; tests set 0)   // the whole check, refresh included, can never take longer than this (tests shorten it)
const UNAVAILABLE = "The INAIVO server is busy right now. Please try again in a moment.";

/** True once this page load has a verified session (set by a successful sign-in or the start-up check), so the splash is shown once, not on every navigation. */
let verified = false;
let inflight: Promise<SessionResult> | null = null;
export const isSessionVerified = () => verified;
export const markSessionVerified = (v = true) => { verified = v; if (!v) inflight = null; };

// Whenever the session is cleared (sign-out, expired refresh token, rejected session) the next start-up check starts from scratch.
useAuth.subscribe((s) => { if (!s.accessToken) markSessionVerified(false); });

async function verify(): Promise<SessionResult> {
  try {
    const me = await api("/auth/me", { timeoutMs: timeouts.session }, UserOut);   // a 401 refreshes the token once (api.ts) and retries
    useAuth.getState().setUser(me); markSessionVerified();
    return { status: "ok" };
  } catch (e) {
    if (e instanceof ApiError) {
      if (e.status === 403) { markSessionVerified(); return { status: "ok" }; }   // must change password: the session itself is fine
      if (e.isNetwork) return { status: "offline", message: e.message };
      if (e.status >= 500 || e.status === 429) return { status: "offline", message: UNAVAILABLE };
      if (e.status !== 401) return { status: "offline", message: UNAVAILABLE };     // only "not signed in" ends a session; anything odd keeps it
      useAuth.getState().clear();                                                  // the server said no: forget it, so nothing can redirect back into a check
      return { status: "invalid" };
    }
    return { status: "offline", message: NETWORK_MESSAGE };                        // anything unexpected still ends the wait
  }
}

/** One check at a time, shared by every caller (React StrictMode's double effect, remounts, a retry while one is running) and always finite. */
export function checkSession(): Promise<SessionResult> {
  if (verified) return Promise.resolve({ status: "ok" });
  if (!useAuth.getState().accessToken) return Promise.resolve({ status: "invalid" });
  if (inflight) return inflight;
  let timer: ReturnType<typeof setTimeout>;
  const deadline = new Promise<SessionResult>(res => { timer = setTimeout(() => res({ status: "offline", message: "The INAIVO server is taking too long to respond. Please try again." }), startup.deadlineMs); });
  const p: Promise<SessionResult> = Promise.race([verify(), deadline]).finally(() => { clearTimeout(timer); if (inflight === p) inflight = null; });
  inflight = p;
  return p;
}
