import type { ZodSchema } from "zod";
import { FileOut, LoginResponse, UploadUrlResponse } from "@inaivo/contracts";
import { useAuth } from "./auth-store.ts";

// Empty = same origin (Vite dev proxy to a local backend). Set VITE_API_BASE_URL to use a hosted backend.
const BASE = `${String(import.meta.env.VITE_API_BASE_URL ?? "").replace(/\/+$/, "")}/api/v1`;

export const NETWORK_MESSAGE = "Unable to connect to the INAIVO server. Please check your connection and try again.";

export class ApiError extends Error {
  constructor(public status: number, message: string, public code?: string, public details?: unknown) { super(message); }
  /** The request never got an answer: offline, DNS, CORS or server down. A saved session must survive this. */
  get isNetwork() { return this.code === "NETWORK"; }
}
export const networkError = () => new ApiError(0, NETWORK_MESSAGE, "NETWORK");

/** fetch() that reports an unreachable server as a NETWORK ApiError instead of a bare TypeError. */
async function request(url: string, init?: RequestInit): Promise<Response> {
  try { return await fetch(url, init); } catch (e) { if (e instanceof DOMException && e.name === "AbortError") throw e; throw networkError(); }
}

let refreshing: Promise<boolean> | null = null;

/** One refresh at a time: the server treats a re-used refresh token as theft and ends the session. */
async function refreshSession(): Promise<boolean> {
  refreshing ??= (async () => {
    const { refreshToken, setSession, clear } = useAuth.getState();
    if (!refreshToken) return false;
    const res = await request(`${BASE}/auth/refresh`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ refreshToken }) });
    if (res.status >= 500 || res.status === 429) throw new ApiError(res.status, "The INAIVO server is busy. Please try again.", "UNAVAILABLE");  // not a verdict on the session
    if (!res.ok) { clear(); return false; }
    const parsed = LoginResponse.safeParse(await res.json());
    if (!parsed.success) { clear(); return false; }
    setSession(parsed.data);
    return true;
  })().finally(() => { refreshing = null; });
  return refreshing;
}

async function send(path: string, init: RequestInit, retry: boolean): Promise<Response> {
  const headers = new Headers(init.headers);
  if (!(init.body instanceof FormData)) headers.set("Content-Type", "application/json");
  const token = useAuth.getState().accessToken;
  if (token) headers.set("Authorization", `Bearer ${token}`);
  const res = await request(`${BASE}${path}`, { ...init, headers });
  if (res.status === 401 && retry && !path.startsWith("/auth/") && (await refreshSession())) return send(path, init, false);
  return res;
}

function noteForcedPasswordChange(status: number, code?: string) {
  if (status === 403 && code === "PASSWORD_CHANGE_REQUIRED") useAuth.getState().flagPasswordChange();  // the router then sends the person to the change-password page
}

export async function api<T>(path: string, init: RequestInit, schema: ZodSchema<T>): Promise<T> {
  const res = await send(path, init, true);
  const body = res.status === 204 ? null : await res.json().catch(() => null);
  if (!res.ok) { noteForcedPasswordChange(res.status, body?.code); throw new ApiError(res.status, body?.message ?? res.statusText, body?.code, body?.fields); }
  const parsed = schema.safeParse(body);
  if (!parsed.success) throw new ApiError(500, "The server response did not match the expected format", "CONTRACT_MISMATCH", parsed.error.flatten());
  return parsed.data;
}

export async function apiVoid(path: string, init: RequestInit): Promise<void> {
  const res = await send(path, init, true);
  if (!res.ok) { const b = await res.json().catch(() => null); noteForcedPasswordChange(res.status, b?.code); throw new ApiError(res.status, b?.message ?? res.statusText, b?.code); }
}

/** Upload flow: ask FastAPI for a signed upload URL, send the file straight to Storage, then confirm. Returns the file id to attach to a record. */
export async function apiUpload(file: File, purpose: "agency_logo" | "product_image" | "user_avatar"): Promise<string> {
  const slot = await api("/files/upload-url", { method: "POST", body: JSON.stringify({ purpose, filename: file.name, mimeType: file.type, sizeBytes: file.size }) }, UploadUrlResponse);
  const put = await request(slot.uploadUrl, { method: "PUT", headers: slot.headers, body: file });
  if (!put.ok) throw new ApiError(put.status, "The file could not be uploaded to storage");
  await api(`/files/${slot.fileId}/confirm`, { method: "POST" }, FileOut);
  return slot.fileId;
}

export async function apiBlob(path: string): Promise<Blob | null> {
  const res = await send(path, {}, true);
  return res.ok ? res.blob() : null;
}
