import 'package:url_launcher/url_launcher.dart';

/// Opens a URI with the platform's handler. A variable so tests can replace it; the app never changes it.
typedef DialLauncher = Future<bool> Function(Uri uri);
DialLauncher dialLauncher = (uri) => launchUrl(uri);

/// The `tel:` URI for a stored phone number, or null when it cannot be dialled safely.
/// Only digits with an optional leading "+" survive; spaces, dashes, dots and brackets are layout and are dropped.
/// Letters, extensions and anything that is not a plausible number (7 to 15 digits) give null, so a malformed link is never built.
/// The URI opens the dialler with the number filled in. It never places the call.
Uri? dialUri(String? raw) {
  final t = (raw ?? '').trim();
  if (t.isEmpty || !RegExp(r'^\+?[\d\s().-]+$').hasMatch(t)) return null;
  final digits = t.replaceAll(RegExp(r'\D'), '');
  if (digits.length < 7 || digits.length > 15) return null;
  return Uri(scheme: 'tel', path: '${t.startsWith('+') ? '+' : ''}$digits');
}
