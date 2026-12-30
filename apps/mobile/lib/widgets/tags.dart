import 'package:flutter/material.dart';
import '../design/tag_colors.dart';

const _plain = Tint(Color(0xFFFAF6EC), Color(0xFF3F4A43), Color(0xFF6F9A63));

/// Brand = filled tile with a tag icon; category = outlined pill with a dot. Mirrors the web `BrandTag` / `CategoryTag`
/// (colours from design/tag_colors.dart, so every screen agrees). Wraps long names instead of overflowing.
class BrandTag extends StatelessWidget {
  final String name;
  /// Product pages keep to the app's cream and green instead of a colour per name.
  final bool plain;
  const BrandTag(this.name, {super.key, this.plain = false});
  @override
  Widget build(BuildContext context) {
    final t = plain ? _plain : brandTint(name);
    return Semantics(label: 'Brand $name', excludeSemantics: true, child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(6), border: Border.all(color: t.accent.withValues(alpha: .45))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.sell_outlined, size: 12, color: t.fg), const SizedBox(width: 4),
        Flexible(child: Text(name, style: TextStyle(color: t.fg, fontSize: 12, fontWeight: FontWeight.w600, height: 1.2))),
      ])));
  }
}

class CategoryTag extends StatelessWidget {
  final String name;
  final bool plain;
  const CategoryTag(this.name, {super.key, this.plain = false});
  @override
  Widget build(BuildContext context) {
    final t = plain ? _plain : categoryTint(name);
    return Semantics(label: 'Category $name', excludeSemantics: true, child: Container(
      padding: const EdgeInsets.fromLTRB(7, 2, 9, 2), decoration: BoxDecoration(borderRadius: BorderRadius.circular(99), border: Border.all(color: t.accent, width: 1.5)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle)), const SizedBox(width: 4),
        Flexible(child: Text(name, style: TextStyle(color: t.fg, fontSize: 12, fontWeight: FontWeight.w600, height: 1.2))),
      ])));
  }
}

/// The role badge on the web Users pages (`.x-role--admin` etc.): one tinted pill per role, so Administrator, Office staff, Salesman and Customer are told apart at a glance.
class RoleBadge extends StatelessWidget {
  final String role; final String label;
  const RoleBadge({super.key, required this.role, required this.label});
  static const _c = <String, (Color, Color, Color)>{   // background, text, border
    'ADMIN': (Color(0xFFE8F0FA), Color(0xFF1D4E84), Color(0xFFC3D6EC)),
    'OFFICE_STAFF': (Color(0xFFEFEAFB), Color(0xFF4A2FA0), Color(0xFFD6CBF2)),
    'SALESMAN': (Color(0xFFE5F3E8), Color(0xFF146236), Color(0xFFB9DDC2)),
    'CUSTOMER': (Color(0xFFFCF0D6), Color(0xFF7A4A00), Color(0xFFEBD29A)),
  };
  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = _c[role] ?? (const Color(0xFFECEEF0), const Color(0xFF3D4650), const Color(0xFFD3D7DB));
    return Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2), decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99), border: Border.all(color: border)),
      child: Text(label, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w700)));
  }
}
