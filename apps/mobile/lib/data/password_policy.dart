/// The one password policy for the INAIVO apps. Same rule as backend/app/security/passwords.py and packages/contracts/src/auth.ts:
/// at least 6 characters, at most 128, and nothing else (no upper/lower/digit/symbol requirements). The Flutter app has no change-password or reset screen yet;
/// when it gets one, validate with [validateNewPassword] so it cannot drift from the web app.
const int minPasswordLength = 6;
/// The standard first password for every new account. They must change it at their first sign-in.
const String defaultTemporaryPassword = 'srs2026';
const int maxPasswordLength = 128;
const String passwordMinMessage = 'Password must contain at least $minPasswordLength characters.';

String? validateNewPassword(String password) {
  if (password.length < minPasswordLength) return passwordMinMessage;
  if (password.length > maxPasswordLength) return 'Password must not be longer than $maxPasswordLength characters.';
  return null;
}
