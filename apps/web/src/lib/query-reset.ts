import type { QueryClient } from "@tanstack/react-query";
import { useAuth } from "./auth-store.ts";

/** Forget every cached page whenever the signed-in person changes (sign-out, or someone else signing in on the same tab).
 *  Without this, an office user who signs in after an administrator would briefly be shown the administrator's cached pages, for example an editable Settings form. */
export function resetCacheOnUserChange(qc: QueryClient): () => void {
  return useAuth.subscribe((state, prev) => {
    if ((state.user?.id ?? null) !== (prev.user?.id ?? null)) qc.clear();
  });
}
