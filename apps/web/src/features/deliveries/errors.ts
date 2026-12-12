import { ApiError } from "../../lib/api.ts";

/**
 * Turns a failed Deliveries request into something the person can act on (same rules as Customers):
 *  - 404 with code NOT_FOUND -> the delivery id does not exist, or is not one this person may see;
 *  - any other 404           -> the SERVER has no Deliveries endpoint (an older API is still running);
 *  - 403                     -> this account may not use Deliveries.
 * Network, timeout and 5xx failures keep their own wording (and the "Unable to connect" icon), so they are passed through.
 */
export function deliveryError(e: unknown): unknown {
  if (!(e instanceof ApiError)) return e;
  if (e.isNetwork) return e;
  if (e.status === 404 && e.code === "NOT_FOUND") return new Error("This delivery was not found, or is not one you can see.");
  if (e.status === 404) return new Error("The Deliveries service was not found on this server. The API is probably still running an older version. Restart the API, then try again.");
  if (e.status === 403) return new Error("You do not have access to Deliveries with this account.");
  return e;
}
