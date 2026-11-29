import 'package:flutter/material.dart';

/// Brand values shared with the web design spec (docs/DESIGN_SPEC.md). Same names, same numbers.
class Brand {
  static const Color forest950 = Color(0xFF0A2A15); // splash and sign-in brand panel
  static const Color lime = Color(0xFF8CC63F);
  static const String tagline = 'Trade Smarter. Grow Together.';
  static const String openingTagline = 'Powering Every Move.';   // opening screen only; sign-in keeps [tagline]
  static const String logoAsset = 'assets/brand/inaivo-logo.png';
}

class Motion {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration base = Duration(milliseconds: 240);
  static const Duration ring = Duration(milliseconds: 1400);
  static const Duration minSplash = Duration(milliseconds: 450);
  static const Duration opening = Duration(milliseconds: 1600);   // full opening sequence, signed-out cold start only
  static const Curve ease = Cubic(.2, .7, .2, 1);
  static bool reduced(BuildContext c) => MediaQuery.maybeOf(c)?.disableAnimations ?? false;
}
