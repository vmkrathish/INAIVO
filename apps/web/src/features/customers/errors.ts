import { ApiError } from "../../lib/api.ts";

/**
 * Turns a failed Customers request into something the person can act on. The API sends a code with every answer it
 * produces itself, so a 404 can be told apart:
 *  - code NOT_FOUND   -> the customer id does not exist, or is not on a route this person may see;
 *  - any other 404    -> the SERVER has no such endpoint (an older API still running without the Customers service).
 * Network, timeout and 5xx failures keep their own existing wording (and the "Unable to connect" icon), so they are passed through.
 */
export function customerError(e: unknown): unknown {
  if (!(e instanceof ApiError)) return e;
  if (e.isNetwork) return e;
  if (e.status === 404 && e.code === "NOT_FOUND") return new Error("This customer was not found, or is not on a route you can see.");
  if (e.status === 404) return new Error("The Customers service was not found on this server. The API is probably still running an older version. Restart the API, then try again.");
  if (e.status === 403) return new Error("You do not have access to Customers with this account.");
  return e;
}
