/// Phone number (10-13 digits, optional +) or email. Same rules as the web app.
String? validateIdentifier(String raw) {
  final v = raw.trim();
  if (v.isEmpty) return 'Enter your phone number or email';
  if (v.contains('@')) return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(v) ? null : 'Enter a valid email address';
  final digits = v.replaceAll(RegExp(r'[\s-]'), '');
  return RegExp(r'^\+?\d{10,13}$').hasMatch(digits) ? null : 'Enter a 10-digit phone number or a valid email';
}
