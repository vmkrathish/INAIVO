import 'package:flutter/material.dart';
import '../../design/tokens.g.dart';

const _green = [Color(0xFF2F6B25), Color(0xFF174012)];

/// Soft filled inputs with rounded corners, used by the salesman's request screens.
class SoftInputs extends StatelessWidget {
  final Widget child;
  const SoftInputs({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: w));
    return Theme(data: Theme.of(context).copyWith(inputDecorationTheme: InputDecorationThemeData(
      filled: true, fillColor: const Color(0xFFF6F7F2), contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      prefixIconColor: InaivoColors.forest, border: border(Colors.transparent), enabledBorder: border(const Color(0xFFE6E8DE)),
      focusedBorder: border(InaivoColors.forest, 1.6), errorBorder: border(InaivoColors.brick), focusedErrorBorder: border(InaivoColors.brick, 1.6))), child: child);
  }
}

/// Green banner at the top: what the screen is for and how far the person is.
class RequestHero extends StatelessWidget {
  final IconData icon; final String title, detail; final int done, total; final VoidCallback? onClose;
  const RequestHero({super.key, required this.icon, required this.title, required this.detail, required this.done, required this.total, this.onClose});
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _green), borderRadius: BorderRadius.circular(22),
      boxShadow: const [BoxShadow(color: Color(0x33174012), blurRadius: 16, offset: Offset(0, 6))]),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(padding: const EdgeInsets.all(11), decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(14)), child: Icon(icon, color: Colors.white, size: 26)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2), Text(detail, style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12.5)),
        ])),
        if (onClose != null) IconButton(tooltip: 'Close', onPressed: onClose, icon: const Icon(Icons.close, color: Colors.white)),
      ]),
      const SizedBox(height: 14),
      Row(children: [for (var i = 0; i < total; i++) Expanded(child: Container(height: 5, margin: EdgeInsets.only(right: i == total - 1 ? 0 : 5),
        decoration: BoxDecoration(color: i < done ? const Color(0xFFB5E06A) : Colors.white.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(3))))]),
    ]));
}

/// A white card with a round badge (icon, or a tick when [done]) beside its title.
class StepCard extends StatelessWidget {
  final IconData icon; final String title; final String? subtitle; final bool done; final Widget child;
  const StepCard({super.key, required this.icon, required this.title, this.subtitle, this.done = false, required this.child});
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 14, offset: Offset(0, 4))]),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        CircleAvatar(radius: 18, backgroundColor: done ? InaivoColors.forest : InaivoColors.forestTint, child: Icon(done ? Icons.check : icon, size: 20, color: done ? Colors.white : InaivoColors.forest)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          if (subtitle != null) Text(subtitle!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        ])),
      ]),
      const SizedBox(height: 6),
      child,
    ]));
}
