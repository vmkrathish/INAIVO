import 'package:flutter/material.dart';

/// The emerald palette of the sign-in and legal screens (Privacy Policy, Terms & Conditions): deep emerald brand, soft mint secondary,
/// warm off-white ground, white cards with soft shadows. The web app uses the same values (apps/web/src/styles.css, ".x-auth, .x-legal").
class Emerald {
  static const Color e950 = Color(0xFF05301F);
  static const Color e900 = Color(0xFF07402B);
  static const Color e800 = Color(0xFF0A5A3C);
  static const Color e700 = Color(0xFF0D6E49);
  static const Color e600 = Color(0xFF138A5C);
  static const Color mint300 = Color(0xFF9FE0BF);
  static const Color mint200 = Color(0xFFC9EFDB);
  static const Color mint100 = Color(0xFFE0F5EA);
  static const Color mint50 = Color(0xFFF0FAF5);
  static const Color paper = Color(0xFFF7F5EF);
  static const Color cardLine = Color(0xFFE6E2D5);
  static const Color fieldLine = Color(0xFFCDC8B7);
  static const Color ink2 = Color(0xFF3A4A40);
  static const List<BoxShadow> cardShadow = [
    BoxShadow(color: Color(0x0F07402B), blurRadius: 2, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x1707402B), blurRadius: 36, offset: Offset(0, 14)),
  ];
}
