import { apiVoid, REVIEW_MODE } from "./api.ts";

/** Browser notifications through Firebase Cloud Messaging. These values identify the web app and are public by design; the private service-account key lives only on the server. */
const CONFIG = {
  apiKey: "AIzaSyD9dMqgfCx0LsViZ2rFCGU2I96usQ97xTo",
  authDomain: "inaivo-2006.firebaseapp.com",
  projectId: "inaivo-2006",
  storageBucket: "inaivo-2006.firebasestorage.app",
  messagingSenderId: "722067433559",
  appId: "1:722067433559:web:2119d60ba397c33fafdb12",
};
const VAPID_KEY = "BHJM4gK5CkSuk1GsUG_t1i-oUiMcDyO1VUKvCglfOanGlynOWTYleCZkeZ1XEceL2UFn8vPXmAqX6J8gH22IhAw";
const TOKEN_KEY = "inaivo-push-token";

export const pushSupported = () => !REVIEW_MODE && typeof window !== "undefined" && "Notification" in window && "PushManager" in window && "serviceWorker" in navigator;

const read = () => { try { return localStorage.getItem(TOKEN_KEY); } catch { return null; } };
const write = (v: string | null) => { try { v ? localStorage.setItem(TOKEN_KEY, v) : localStorage.removeItem(TOKEN_KEY); } catch { /* private window */ } };
const body = (token: string) => JSON.stringify({ token, platform: "web" });

/** Registers this browser for the signed-in person. Call only after permission is granted. */
export async function registerDevice(): Promise<void> {
  const [{ initializeApp, getApps }, { getMessaging, getToken }] = await Promise.all([import("firebase/app"), import("firebase/messaging")]);
  await navigator.serviceWorker.register("/firebase-messaging-sw.js");
  const serviceWorkerRegistration = await navigator.serviceWorker.ready;
  const app = getApps()[0] ?? initializeApp(CONFIG);
  const token = await getToken(getMessaging(app), { vapidKey: VAPID_KEY, serviceWorkerRegistration });
  if (!token) throw new Error("no push token");
  await apiVoid("/auth/devices", { method: "POST", body: body(token) });
  write(token);
}

/** On sign-out: this browser stops getting this person's alerts. Sends with the current session, and sign-out never waits for it. */
export function forgetDevice(): void {
  const token = read();
  if (!token) return;
  write(null);
  apiVoid("/auth/devices", { method: "DELETE", body: body(token) }).catch(() => { /* the server also ignores devices of signed-out sessions */ });
}
