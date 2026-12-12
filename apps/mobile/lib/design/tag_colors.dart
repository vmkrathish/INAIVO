import 'package:flutter/material.dart';

/// One place that decides the colour of a brand or a category label: the same table as the web app (apps/web/src/lib/tag-colors.ts), so Products,
/// Godown Stock and the detail pages agree on both. Purely presentational: lookup is by a normalised name ("Coca-Cola", "coca cola" and "COCACOLA"
/// are the same brand), so nothing needs a database field. Unknown names get the neutral slate treatment, never a random colour.
/// [bg] is a light tint, [fg] the text (at least 4.5:1 on [bg], checked in test/tag_colors_test.dart), [accent] the stronger hue for borders and stripes.
class Tint {
  final Color bg, fg, accent;
  const Tint(this.bg, this.fg, this.accent);
}

const neutralTint = Tint(Color(0xFFECEEF0), Color(0xFF3D4650), Color(0xFF9AA3AD));

String _norm(String? s) => (s ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

const brandTints = <String, Tint>{
  'bisleri': Tint(Color(0xFFDFF4F9), Color(0xFF0A5367), Color(0xFF29B6D3)),
  'bovonto': Tint(Color(0xFFF7E4E7), Color(0xFF7A1428), Color(0xFF8B1A2B)),
  'cocacola': Tint(Color(0xFFFDE7E8), Color(0xFFA00F1B), Color(0xFFE41E2B)),
  'dietcoke': Tint(Color(0xFFECEEF1), Color(0xFF3A3F47), Color(0xFF8F97A3)),
  'fanta': Tint(Color(0xFFFFEED8), Color(0xFF8A4600), Color(0xFFF58220)),
  'kinley': Tint(Color(0xFFE2EBFB), Color(0xFF1B459A), Color(0xFF2F6FD6)),
  'limca': Tint(Color(0xFFEEF6D4), Color(0xFF476008), Color(0xFF9BC53D)),
  'maaza': Tint(Color(0xFFFFF3C9), Color(0xFF725000), Color(0xFFF2A900)),
  'minutemaid': Tint(Color(0xFFE4F3E8), Color(0xFF17622F), Color(0xFF3AA655)),
  'sprite': Tint(Color(0xFFE1F5E5), Color(0xFF126327), Color(0xFF1FA24A)),
  'thumsup': Tint(Color(0xFFE1E5F3), Color(0xFF16245A), Color(0xFF1A2A6C)),
  'tilo': Tint(Color(0xFFEFE7F8), Color(0xFF55318A), Color(0xFF8A5CC9)),
  'vibro': Tint(Color(0xFFE2F0EF), Color(0xFF13605B), Color(0xFF2F9C94)),
};

const categoryTints = <String, Tint>{
  'packageddrinkingwater': Tint(Color(0xFFE0F6F7), Color(0xFF0A5A5E), Color(0xFF1FB5BD)),
  'softdrinks': Tint(Color(0xFFEFEAFB), Color(0xFF4A2FA0), Color(0xFF7B5CE0)),
  'juicesandfruitdrinks': Tint(Color(0xFFFCE7F1), Color(0xFF9A1650), Color(0xFFE0457F)),
  'energydrinks': Tint(Color(0xFFF6F2C6), Color(0xFF615200), Color(0xFFC9B400)),
  'sodaandclubsoda': Tint(Color(0xFFE6EDF3), Color(0xFF2D4A66), Color(0xFF5F87AD)),
};

Tint brandTint(String? name) => brandTints[_norm(name)] ?? neutralTint;
Tint categoryTint(String? name) => categoryTints[_norm(name)] ?? neutralTint;

double _lum(Color c) {
  double f(double v) => v <= 0.03928 ? v / 12.92 : _pow((v + 0.055) / 1.055, 2.4);
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}
double _pow(double b, double e) => b <= 0 ? 0 : (e * _ln(b)).exp();
double _ln(double x) { var n = 0.0, y = (x - 1) / (x + 1), t = y; for (var i = 1; i < 60; i += 2) { n += t / i; t *= y * y; } return 2 * n; }
extension on double { double exp() { var s = 1.0, t = 1.0; for (var i = 1; i < 40; i++) { t *= this / i; s += t; } return s; } }

/// WCAG contrast ratio of two colours (used by the unit test).
double contrastRatio(Color a, Color b) { final x = _lum(a), y = _lum(b); final hi = x > y ? x : y, lo = x > y ? y : x; return (hi + 0.05) / (lo + 0.05); }
