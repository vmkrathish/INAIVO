import type { ZodSchema } from "zod";
import { FileOut, LoginResponse, UploadUrlResponse } from "@inaivo/contracts";
import { useAuth } from "./auth-store.ts";

// The production API on Render is the default for a production build. VITE_API_BASE_URL aims a build at another https API. In `vite dev` an empty value means "same origin":
// the dev server proxies /api to Render (see vite.config.ts), so there is no local backend anywhere.
const PRODUCTION_API = "https://inaivo.onrender.com";
const BASE = `${String(import.meta.env.VITE_API_BASE_URL ?? (import.meta.env.PROD ? PRODUCTION_API : "")).replace(/\/+$/, "")}/api/v1`;

export const NETWORK_MESSAGE = "Unable to connect to the INAIVO server. Please check your connection and try again.";

export const TIMEOUT_MESSAGE = "The INAIVO server is taking too long to respond. Please try again.";

/** Every request is bounded: a server that never answers must never leave a screen waiting for ever. (Tests shorten these.) Render's free plan can take ~12 s to wake. */
export const timeouts = { request: 60_000, session: 90_000, upload: 180_000 };   // a sleeping free-plan server measured ~33-40 s to wake (39.7 s on 2026-12-03): shorter limits aborted the first request and restarted the wait

/** Wakes a sleeping server in the background as soon as the app opens, so the first real request does not pay the whole cold start. Never throws, never blocks. */
export function wakeServer(): void {
  try { void fetch(`${BASE}/capabilities`, { method: "GET", cache: "no-store" }).catch(() => undefined); } catch { /* best effort */ }
}

export class ApiError extends Error {
  constructor(public status: number, message: string, public code?: string, public details?: unknown) { super(message); }
  /** The request never got an answer in time: offline, DNS, CORS, server down or too slow. A saved session must survive this. */
  get isNetwork() { return this.code === "NETWORK" || this.code === "TIMEOUT"; }
}
export const networkError = () => new ApiError(0, NETWORK_MESSAGE, "NETWORK");
export const timeoutError = () => new ApiError(0, TIMEOUT_MESSAGE, "TIMEOUT");
type Opts = RequestInit & { timeoutMs?: number };

/** fetch() with a deadline. An unreachable server is a NETWORK ApiError and a silent one a TIMEOUT ApiError, never a bare TypeError or a promise that never settles. */
async function request(url: string, init?: RequestInit, timeoutMs = timeouts.request): Promise<Response> {
  const ctl = new AbortController(); let timedOut = false;
  const timer = setTimeout(() => { timedOut = true; ctl.abort(); }, timeoutMs);
  const outer = init?.signal;
  if (outer) { if (outer.aborted) ctl.abort(); else outer.addEventListener("abort", () => ctl.abort(), { once: true }); }
  try { return await fetch(url, { ...init, signal: ctl.signal }); }
  catch (e) { if (timedOut) throw timeoutError(); if (e instanceof DOMException && e.name === "AbortError") throw e; throw networkError(); }
  finally { clearTimeout(timer); }
}

let refreshing: Promise<boolean> | null = null;

/** One refresh at a time, across every tab: the server treats a re-used refresh token as theft and ends the session. */
async function refreshSession(): Promise<boolean> {
  const held = useAuth.getState().refreshToken;
  refreshing ??= oneTabAtATime(async () => {
    await useAuth.persist.rehydrate();   // another tab may have renewed (or signed out) since this one last looked
    const { refreshToken, setSession, clear } = useAuth.getState();
    if (!refreshToken) return false;
    if (held && refreshToken !== held) return true;
    const res = await request(`${BASE}/auth/refresh`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ refreshToken }) }, timeouts.session);
    if (res.status === 400 || res.status === 401) { clear(); return false; }   // the only answers that end a session
    const parsed = res.ok ? LoginResponse.safeParse(await res.json().catch(() => null)) : null;
    if (!parsed?.success) throw new ApiError(res.ok ? 503 : res.status, "The INAIVO server is busy. Please try again.", "UNAVAILABLE");  // not a verdict on the session
    setSession(parsed.data);
    return true;
  }).finally(() => { refreshing = null; });
  return refreshing;
}

function oneTabAtATime<T>(work: () => Promise<T>): Promise<T> {
  const locks = typeof navigator === "undefined" ? undefined : navigator.locks;
  return locks ? (locks.request("inaivo-refresh", work) as Promise<T>) : work();
}

/** A 401 on these means "wrong credentials / no session", not "access token expired": refreshing would only loop. /auth/me and /auth/change-password do use a token and may refresh. */
const refreshable = (path: string) => !path.startsWith("/auth/") || path === "/auth/me" || path === "/auth/change-password";

/** Review mode (VITE_REVIEW_MODE=1, set only on a command line for an owner's inspection of real data): every request that is not a read is refused HERE, before it leaves the browser, so
 *  looking around a live system cannot change it. Signing in, refreshing and signing out are the only exceptions. The server's own checks are untouched and still decide everything else. */
export const REVIEW_MODE = String(import.meta.env.VITE_REVIEW_MODE ?? "") === "1";
/** VITE_REVIEW_SOURCE=replica: the preview reads a sanitized LOCAL copy of production data, and the banner says so instead of claiming real production data. */
export const REVIEW_REPLICA = REVIEW_MODE && String(import.meta.env.VITE_REVIEW_SOURCE ?? "") === "replica";
const REVIEW_ALLOWED = new Set(["/auth/login", "/auth/refresh", "/auth/logout"]);
/** What the refusal says depends on what is being reviewed; outside review mode nothing is ever refused, so there is no review wording at all. */
export const REVIEW_MESSAGE = !REVIEW_MODE ? ""
  : REVIEW_REPLICA ? "Disabled for review: this action would change the sanitized local copy of production data, so it was not sent."
  : "Disabled for review: this action would change real production data, so it was not sent.";

async function send(path: string, opts: Opts, retry: boolean): Promise<Response> {
  const { timeoutMs, ...init } = opts;
  if (REVIEW_MODE) { const m = (init.method ?? "GET").toUpperCase(); if (m !== "GET" && m !== "HEAD" && !REVIEW_ALLOWED.has(path)) throw new ApiError(0, REVIEW_MESSAGE, "REVIEW_READ_ONLY"); }
  const headers = new Headers(init.headers);
  if (!(init.body instanceof FormData)) headers.set("Content-Type", "application/json");
  const token = useAuth.getState().accessToken;
  if (token) headers.set("Authorization", `Bearer ${token}`);
  const res = await request(`${BASE}${path}`, { ...init, headers }, timeoutMs);
  if (res.status === 401 && retry && refreshable(path) && (await refreshSession())) return send(path, opts, false);
  return res;
}

function noteForcedPasswordChange(status: number, code?: string) {
  if (status === 403 && code === "PASSWORD_CHANGE_REQUIRED") useAuth.getState().flagPasswordChange();  // the router then sends the person to the change-password page
}

export async function api<T>(path: string, init: Opts, schema: ZodSchema<T>): Promise<T> {
  const res = await send(path, init, true);
  const body = res.status === 204 ? null : await res.json().catch(() => null);
  if (!res.ok) { noteForcedPasswordChange(res.status, body?.code); throw new ApiError(res.status, body?.message ?? res.statusText, body?.code, body?.fields); }
  const parsed = schema.safeParse(body);
  if (!parsed.success) throw new ApiError(500, "The server response did not match the expected format", "CONTRACT_MISMATCH", parsed.error.flatten());
  return parsed.data;
}

export async function apiVoid(path: string, init: Opts): Promise<void> {
  const res = await send(path, init, true);
  if (!res.ok) { const b = await res.json().catch(() => null); noteForcedPasswordChange(res.status, b?.code); throw new ApiError(res.status, b?.message ?? res.statusText, b?.code, b?.fields); }
}

/** Upload flow: ask FastAPI for a signed upload URL, send the file straight to Storage, then confirm. Returns the file id to attach to a record. */
export async function apiUpload(file: File, purpose: "agency_logo" | "product_image" | "user_avatar"): Promise<string> {
  const slot = await api("/files/upload-url", { method: "POST", body: JSON.stringify({ purpose, filename: file.name, mimeType: file.type, sizeBytes: file.size }) }, UploadUrlResponse);
  const put = await request(slot.uploadUrl, { method: "PUT", headers: slot.headers, body: file }, timeouts.upload);
  if (!put.ok) throw new ApiError(put.status, "File storage did not accept the picture. Please try again, or choose a different image.", "STORAGE_PUT_FAILED");
  await api(`/files/${slot.fileId}/confirm`, { method: "POST" }, FileOut);
  return slot.fileId;
}

export async function apiBlob(path: string): Promise<Blob | null> {
  const res = await send(path, {}, true);
  return res.ok ? res.blob() : null;
}
