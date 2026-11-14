import { api, networkError } from "./api.ts";
import { z } from "zod";

/** Password recovery contract. The backend has no recovery endpoint yet (and no SMS/email delivery), so this is NOT activated:
 *  it never claims a reset happened. When the backend ships `POST /auth/forgot-password`, set RECOVERY_ACTIVE to true; nothing else in the UI changes. */
export const RECOVERY_ACTIVE = false;
export type RecoveryResult = { status: "not_activated" } | { status: "sent" };

export async function requestPasswordRecovery(identifier: string): Promise<RecoveryResult> {
  if (!RECOVERY_ACTIVE) return { status: "not_activated" };
  await api("/auth/forgot-password", { method: "POST", body: JSON.stringify({ identifier }) }, z.object({}).passthrough());
  return { status: "sent" };
}
export { networkError };
