/** Exactly 10 digits (no spaces, +91, letters or symbols) or an email address. Shared by sign-in and password recovery; the server enforces the same rule. */
export function validateIdentifier(raw: string): string | null {
  const v = raw.trim();
  if (!v) return "Enter your phone number or email";
  if (v.includes("@")) return /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(v) ? null : "Enter a valid email address";
  if (/^[0-9]{10}$/.test(v)) return null;
  if (/^[0-9]+$/.test(v)) return "A phone number must be exactly 10 digits";
  return "Enter a 10-digit phone number (digits only) or a valid email";
}
