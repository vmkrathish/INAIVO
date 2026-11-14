import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'tokens.g.dart';

ThemeData inaivoTheme() {
  final base = ThemeData(useMaterial3: true, brightness: Brightness.light);
  final text = GoogleFonts.anekLatinTextTheme(base.textTheme).apply(bodyColor: InaivoColors.ink, displayColor: InaivoColors.ink);
  return base.copyWith(
    colorScheme: const ColorScheme.light(
      primary: InaivoColors.forest,
      onPrimary: InaivoColors.onForest,
      primaryContainer: InaivoColors.forestTint,
      onPrimaryContainer: InaivoColors.forest,
      secondary: InaivoColors.slate,
      surface: InaivoColors.surface,
      onSurface: InaivoColors.ink,
      error: InaivoColors.brick,
      onError: InaivoColors.onForest,
      outline: InaivoColors.lineStrong,
      outlineVariant: InaivoColors.line,
    ),
    scaffoldBackgroundColor: InaivoColors.paper,
    textTheme: text,
    appBarTheme: AppBarTheme(
      backgroundColor: InaivoColors.paper,
      foregroundColor: InaivoColors.ink,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: InaivoColors.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(InaivoRadius.radiusMd), borderSide: const BorderSide(color: InaivoColors.lineStrong)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(InaivoRadius.radiusMd), borderSide: const BorderSide(color: InaivoColors.lineStrong)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(InaivoRadius.radiusMd), borderSide: const BorderSide(color: InaivoColors.forest, width: 2)),
      labelStyle: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12, fontWeight: FontWeight.w500),
      contentPadding: const EdgeInsets.symmetric(horizontal: InaivoSpacing.space3, vertical: 12),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
      backgroundColor: InaivoColors.forest,
      foregroundColor: InaivoColors.onForest,
      minimumSize: const Size.fromHeight(48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(InaivoRadius.radiusMd)),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
    )),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
      foregroundColor: InaivoColors.forest,
      minimumSize: const Size.fromHeight(48),
      side: const BorderSide(color: InaivoColors.lineStrong),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(InaivoRadius.radiusMd)),
    )),
    cardTheme: CardThemeData(
      color: InaivoColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(side: const BorderSide(color: InaivoColors.line), borderRadius: BorderRadius.circular(InaivoRadius.radiusMd)),
    ),
    dividerColor: InaivoColors.line,
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      backgroundColor: InaivoColors.surface,
      selectedItemColor: InaivoColors.forest,
      unselectedItemColor: InaivoColors.inkMuted,
      type: BottomNavigationBarType.fixed,
    ),
  );
}
