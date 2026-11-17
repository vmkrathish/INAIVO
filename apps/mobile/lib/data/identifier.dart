/// Exactly 10 digits (no spaces, +91, letters or symbols) or an email address. Same rules as the web app and the server.
String? validateIdentifier(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return 'Enter your phone number or email';
  if (v.contains('@')) return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(v) ? null : 'Enter a valid email address';
  if (RegExp(r'^[0-9]{10}$').hasMatch(v)) return null;
  if (RegExp(r'^[0-9]+$').hasMatch(v)) return 'A phone number must be exactly 10 digits';
  return 'Enter a 10-digit phone number (digits only) or a valid email';
}
