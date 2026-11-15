/** Google sign-in through Firebase Authentication, used ONLY to obtain a verified Google identity.
 *  The Firebase ID token goes to the INAIVO backend (POST /auth/google), which verifies it and issues INAIVO's own session.
 *  The Firebase session is signed out immediately, so nothing about the person stays in Firebase's storage and INAIVO keeps control of sessions.
 *  The values below are public web-app identifiers (not secrets); they come from the environment, never from source. */
const cfg = {
  apiKey: import.meta.env.VITE_FIREBASE_API_KEY as string | undefined,
  authDomain: import.meta.env.VITE_FIREBASE_AUTH_DOMAIN as string | undefined,
  projectId: import.meta.env.VITE_FIREBASE_PROJECT_ID as string | undefined,
  appId: import.meta.env.VITE_FIREBASE_APP_ID as string | undefined,
};

export const googleConfigured = () => !!(cfg.apiKey && cfg.authDomain && cfg.projectId && cfg.appId);

export class GoogleSignInError extends Error {
  constructor(public kind: "not_configured" | "cancelled" | "popup_blocked" | "network" | "failed", message: string) { super(message); }
}

const MESSAGES = {
  not_configured: "Google sign-in is not set up for this app yet.",
  cancelled: "Google sign-in was cancelled.",
  popup_blocked: "Your browser blocked the Google window. Allow pop-ups for this site, then try again.",
  network: "Could not reach Google. Check your connection and try again.",
  failed: "Google sign-in did not complete. Please try again.",
} as const;

export function mapFirebaseCode(code: string | undefined): GoogleSignInError {
  switch (code) {
    case "auth/popup-closed-by-user": case "auth/cancelled-popup-request": case "auth/user-cancelled": return new GoogleSignInError("cancelled", MESSAGES.cancelled);
    case "auth/popup-blocked": return new GoogleSignInError("popup_blocked", MESSAGES.popup_blocked);
    case "auth/network-request-failed": return new GoogleSignInError("network", MESSAGES.network);
    default: return new GoogleSignInError("failed", MESSAGES.failed);
  }
}

/** Opens Google's account chooser and returns a fresh Firebase ID token. */
export async function getGoogleIdToken(): Promise<string> {
  if (!googleConfigured()) throw new GoogleSignInError("not_configured", MESSAGES.not_configured);
  try {
    const [{ initializeApp, getApps, getApp }, { getAuth, GoogleAuthProvider, signInWithPopup, signOut }] = await Promise.all([import("firebase/app"), import("firebase/auth")]);
    const app = getApps().length ? getApp() : initializeApp({ apiKey: cfg.apiKey, authDomain: cfg.authDomain, projectId: cfg.projectId, appId: cfg.appId });
    const auth = getAuth(app);
    const provider = new GoogleAuthProvider();
    provider.setCustomParameters({ prompt: "select_account" });
    const result = await signInWithPopup(auth, provider);
    const token = await result.user.getIdToken(true);
    await signOut(auth).catch(() => undefined);   // INAIVO issues its own session; do not keep a Firebase one
    return token;
  } catch (e) {
    if (e instanceof GoogleSignInError) throw e;
    throw mapFirebaseCode((e as { code?: string })?.code);
  }
}
