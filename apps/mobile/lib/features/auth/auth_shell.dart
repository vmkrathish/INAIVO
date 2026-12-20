import 'package:flutter/material.dart';
import '../../design/brand.dart';
import '../../design/emerald.dart';
import '../../design/tokens.g.dart';

/// Shared frame for sign-in and recovery: brand panel beside the form on wide screens, a compact brand header above it on phones. Matches the web AuthShell.
class AuthShell extends StatelessWidget {
  final Widget child;
  const AuthShell({super.key, required this.child});

  static const _points = [
    (Icons.inventory_2_outlined, 'Approved catalogue with exact case and piece pricing'),
    (Icons.groups_outlined, 'Office staff, salesmen and shops, each with their own access'),
    (Icons.verified_user_outlined, 'Every action checked by the server and the database'),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Emerald.paper,
    body: LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 880;
      final form = _FormArea(compact: !wide, child: child);
      if (wide) {
        return Row(children: [
          Expanded(flex: 5, child: _BrandPanel(compact: false, tight: box.maxWidth < 1280)),
          Expanded(flex: 6, child: SafeArea(child: Center(child: SingleChildScrollView(child: form)))),
        ]);
      }
      return SingleChildScrollView(child: Column(children: [const _BrandPanel(compact: true), form, const _MobilePoints()]));
    }),
  );
}

class _BrandPanel extends StatelessWidget {
  final bool compact; final bool tight;
  const _BrandPanel({required this.compact, this.tight = false});
  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    const gradient = BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Emerald.e800, Emerald.e900, Emerald.e950], stops: [0, .46, 1]));
    final logo = ClipRRect(borderRadius: BorderRadius.circular(compact ? 11 : 14), child: Image.asset(Brand.logoAsset, width: compact ? 40 : 52, height: compact ? 40 : 52));
    if (compact) {
      return LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        final small = w < 360, phone = w < 480;
        final h = small ? 21.0 : phone ? 23.0 : 26.0;
        final side = small ? 14.0 : phone ? 16.0 : 20.0;
        return Container(
          width: double.infinity, decoration: gradient, padding: EdgeInsets.fromLTRB(side, top + (small ? 14 : 20), side, small ? 18 : 24),
          child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              logo, const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('INAIVO', style: TextStyle(fontSize: small ? 19 : 21, fontWeight: FontWeight.w700, letterSpacing: small ? 3 : 3.8, color: Colors.white, height: 1.1)),
                const SizedBox(height: 3),
                Text(Brand.tagline, style: TextStyle(fontSize: small ? 12 : 13, color: Emerald.mint200)),
              ])),
            ]),
            const SizedBox(height: 18),
            Text('Your distribution business, in one place.', style: TextStyle(fontSize: h, height: 1.15, fontWeight: FontWeight.w600, letterSpacing: -.5, color: Colors.white)),
            const SizedBox(height: 8),
            Text('Manage the catalogue, stock, orders, invoices and deliveries for your agency, with the right access for every person on your team.',
              style: TextStyle(fontSize: small ? 13.5 : 14.5, height: 1.55, color: Emerald.mint200)),
          ]))),
        );
      });
    }
    return Container(
      decoration: gradient, clipBehavior: Clip.hardEdge,
      child: LayoutBuilder(builder: (context, box) => Stack(children: [
        Positioned(right: -150, bottom: -150, child: Container(width: 420, height: 420, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0x129FE0BF), width: 58)))),
        SingleChildScrollView(child: ConstrainedBox(constraints: BoxConstraints(minHeight: box.maxHeight), child: IntrinsicHeight(child: Padding(padding: tight ? const EdgeInsets.fromLTRB(36, 44, 36, 36) : const EdgeInsets.fromLTRB(56, 56, 56, 48), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            logo, const SizedBox(width: 14),
            const Text('INAIVO', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: 4.7, color: Colors.white, height: 1)),
          ]),
          const SizedBox(height: 10),
          Text(Brand.tagline, style: const TextStyle(fontSize: 15, color: Emerald.mint200)),
          SizedBox(height: tight ? 36 : 56),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: Text('Your distribution business, in one place.',
            style: TextStyle(fontSize: tight ? 28 : 34, height: 1.14, fontWeight: FontWeight.w600, letterSpacing: -.7, color: Colors.white))),
          const SizedBox(height: 14),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 430), child: Text(
            'Manage the catalogue, stock, orders, invoices and deliveries for your agency, with the right access for every person on your team.',
            style: TextStyle(fontSize: tight ? 15 : 15.5, height: 1.6, color: Emerald.mint200))),
          const Spacer(),
          Container(
            padding: const EdgeInsets.only(top: 22), decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0x29C9EFDB)))),
            child: Column(children: [for (final p in AuthShell._points) Padding(padding: const EdgeInsets.only(bottom: 12),
              child: Row(children: [
                Container(width: 32, height: 32, decoration: BoxDecoration(color: const Color(0x219FE0BF), borderRadius: BorderRadius.circular(10)), child: Icon(p.$1, size: 18, color: Emerald.mint300)),
                const SizedBox(width: 12),
                Expanded(child: Text(p.$2, style: const TextStyle(fontSize: 14, color: Color(0xFFD6EFE1)))),
              ]))]),
          ),
        ]))))),
      ])),
    );
  }
}

/// The white card the form sits in. Inputs, the primary button and links inside it take the emerald styling from the theme set here,
/// so sign-in and the password-recovery screens look alike without each repeating the styling.
class _FormArea extends StatelessWidget {
  final Widget child; final bool compact;
  const _FormArea({required this.child, required this.compact});

  static ThemeData _theme(ThemeData t) {
    OutlineInputBorder border(Color c, [double w = 1.5]) => OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c, width: w));
    return t.copyWith(
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: Colors.white, contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
        border: border(Emerald.fieldLine), enabledBorder: border(Emerald.fieldLine), disabledBorder: border(Emerald.cardLine),
        focusedBorder: border(Emerald.e700, 2), errorBorder: border(InaivoColors.brick), focusedErrorBorder: border(InaivoColors.brick, 2),
        labelStyle: const TextStyle(color: InaivoColors.inkMuted), floatingLabelStyle: const TextStyle(color: Emerald.e800, fontWeight: FontWeight.w600),
        errorStyle: const TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w500, fontSize: 12.5),
      ),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        backgroundColor: Emerald.e700, foregroundColor: Colors.white, disabledBackgroundColor: const Color(0xFFB4D2C5), disabledForegroundColor: Colors.white,
        minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700), elevation: 0, shadowColor: Emerald.e800,
      ).copyWith(overlayColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: .10)))),
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: Emerald.e700)),
      colorScheme: t.colorScheme.copyWith(primary: Emerald.e700),
      textSelectionTheme: const TextSelectionThemeData(cursorColor: Emerald.e700),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final side = !compact ? 16.0 : w < 360 ? 10.0 : w < 480 ? 12.0 : 16.0;
    final inner = !compact ? 36.0 : w < 360 ? 14.0 : w < 480 ? 18.0 : 24.0;
    return Padding(
    padding: EdgeInsets.fromLTRB(side, compact ? 20 : 28, side, compact ? 18 : 32),
    child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 432), child: Column(children: [
      Container(
        width: double.infinity, padding: EdgeInsets.fromLTRB(inner, compact ? 26 : 38, inner, compact ? 18 : 24),
        decoration: BoxDecoration(color: InaivoColors.surface, borderRadius: BorderRadius.circular(compact ? 16 : 18), border: Border.all(color: Emerald.cardLine), boxShadow: Emerald.cardShadow),
        child: Theme(data: _theme(Theme.of(context)), child: child),
      ),
      const SizedBox(height: 16),
      const Text("Accounts are created by your agency's administrator.", textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
    ]))));
  }
}

/// The three supporting points, shown under the form when the brand panel is stacked above it (narrow screens).
class _MobilePoints extends StatelessWidget {
  const _MobilePoints();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
    child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 432), child: Container(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 0), decoration: const BoxDecoration(border: Border(top: BorderSide(color: Emerald.cardLine))),
      child: Column(children: [for (final p in AuthShell._points) Padding(padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          Container(width: 32, height: 32, decoration: BoxDecoration(color: Emerald.mint100, borderRadius: BorderRadius.circular(10)), child: Icon(p.$1, size: 18, color: Emerald.e700)),
          const SizedBox(width: 12),
          Expanded(child: Text(p.$2, style: const TextStyle(fontSize: 13.5, color: Emerald.ink2))),
        ]))]),
    ))),
  );
}
