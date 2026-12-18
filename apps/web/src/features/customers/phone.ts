/**
 * The `tel:` link for a stored phone number, or null when the value cannot be dialled safely.
 * Only digits with an optional leading "+" survive; spaces, dashes, dots and brackets are layout and are dropped.
 * Letters, extensions and anything that is not a plausible number (7 to 15 digits) give null, so a malformed link is never built.
 */
export function dialHref(raw: string | null | undefined): string | null {
  const t = (raw ?? "").trim();
  if (!t || !/^\+?[\d\s().-]+$/.test(t)) return null;
  const digits = t.replace(/\D/g, "");
  if (digits.length < 7 || digits.length > 15) return null;
  return `tel:${t.startsWith("+") ? "+" : ""}${digits}`;
}
