import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'brand.dart';
import 'tokens.g.dart';

ThemeData inaivoTheme() {
  final base = ThemeData(useMaterial3: true, brightness: Brightness.light);
  final text = GoogleFonts.anekLatinTextTheme(base.textTheme).apply(bodyColor: InaivoColors.ink, displayColor: InaivoColors.ink);
  return base.copyWith(
    hoverColor: const Color(0x0A1C211E),   // 4% ink: web table rows and list links hover to #fbfaf6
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
      textStyle: TextStyle(fontFamily: text.labelLarge?.fontFamily, fontSize: 15, fontWeight: FontWeight.w500),
    ).copyWith(
      // Web .x-btn:hover is forest-600 (#0a5a10), not a lighter tint. A null result lets the default disabled colours apply.
      backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? null : (s.contains(WidgetState.hovered) || s.contains(WidgetState.pressed)) ? const Color(0xFF0A5A10) : InaivoColors.forest),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      animationDuration: Motion.fast,
    )),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
      foregroundColor: InaivoColors.forest,
      minimumSize: const Size.fromHeight(48),
      side: const BorderSide(color: InaivoColors.lineStrong),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(InaivoRadius.radiusMd)),
    ).copyWith(
      backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.hovered) && !s.contains(WidgetState.disabled) ? const Color(0xFFFAF9F5) : null),
      animationDuration: Motion.fast,
    )),
    cardTheme: CardThemeData(
      color: InaivoColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(side: const BorderSide(color: InaivoColors.line), borderRadius: BorderRadius.circular(14)),   // web .x-card: --radius-lg 14px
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
