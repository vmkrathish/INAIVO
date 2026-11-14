/** Phone number (digits, optional +country code) or email. Shared by sign-in and password recovery. */
export function validateIdentifier(raw: string): string | null {
  const v = raw.trim();
  if (!v) return "Enter your phone number or email";
  if (v.includes("@")) return /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(v) ? null : "Enter a valid email address";
  const digits = v.replace(/[\s-]/g, "");
  return /^\+?\d{10,13}$/.test(digits) ? null : "Enter a 10-digit phone number or a valid email";
}
