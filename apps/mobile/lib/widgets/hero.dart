import 'package:flutter/material.dart';

import '../design/tokens.g.dart';

/// A colour story for one screen: the deep and bright ends of its header gradient, and the soft tint used around it.
class HeroTone {
  final Color deep, bright, tint;
  const HeroTone(this.deep, this.bright, this.tint);
  static const green = HeroTone(Color(0xFF07480C), Color(0xFF2E8B21), Color(0xFFE3EDDC));
  static const amber = HeroTone(Color(0xFF6B4100), Color(0xFFB7791F), Color(0xFFFBF0D5));
  static const blue = HeroTone(Color(0xFF1C3F57), Color(0xFF3D7BA3), Color(0xFFE1EDF5));
  static const teal = HeroTone(Color(0xFF0C4A45), Color(0xFF1F857A), Color(0xFFDDF0ED));
}

/// The coloured title band: icon, title, one line of guidance, and the screen's actions.
class HeroBand extends StatelessWidget {
  final String title, subtitle; final IconData icon; final HeroTone tone; final List<Widget> actions;
  const HeroBand({super.key, required this.title, required this.subtitle, required this.icon, this.tone = HeroTone.green, this.actions = const []});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity, clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [tone.deep, tone.bright]),
      boxShadow: [BoxShadow(color: tone.deep.withValues(alpha: .25), blurRadius: 16, offset: const Offset(0, 6))]),
    child: Stack(children: [
      Positioned(right: -18, top: -14, child: Icon(icon, size: 112, color: Colors.white.withValues(alpha: .09))),
      Padding(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 44, height: 44, decoration: BoxDecoration(color: Colors.white.withValues(alpha: .18), borderRadius: BorderRadius.circular(13)), child: Icon(icon, color: Colors.white, size: 24)),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800, height: 1.15, letterSpacing: -.2))),
        ]),
        const SizedBox(height: 10),
        Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: .9), fontSize: 13.5, height: 1.4)),
        if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
      ])),
    ]),
  );
}

/// The button that sits on a [HeroBand].
ButtonStyle heroButton(BuildContext context, HeroTone tone) => FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: tone.deep, disabledBackgroundColor: Colors.white70,
  minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 16), textStyle: TextStyle(fontFamily: Theme.of(context).textTheme.labelLarge?.fontFamily, fontWeight: FontWeight.w700, fontSize: 13.5));

/// Equal-width filter pills across the whole row; the chosen one is filled with the screen's colour.
class FilterPills<T> extends StatelessWidget {
  final List<(T, String)> options; final T value; final ValueChanged<T> onChanged; final HeroTone tone;
  const FilterPills({super.key, required this.options, required this.value, required this.onChanged, this.tone = HeroTone.green});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: InaivoColors.line)),
    child: Row(children: [for (final (v, label) in options) Expanded(child: Semantics(selected: v == value, button: true, label: label, excludeSemantics: true, child: InkWell(
      borderRadius: BorderRadius.circular(12), onTap: () => onChanged(v),
      child: AnimatedContainer(duration: const Duration(milliseconds: 180), height: 42, alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(color: v == value ? tone.deep : Colors.transparent, borderRadius: BorderRadius.circular(12)),
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: TextStyle(fontSize: 13.5, fontWeight: v == value ? FontWeight.w700 : FontWeight.w600, color: v == value ? Colors.white : InaivoColors.inkMuted))))))),
    ]),
  );
}

/// An empty list said kindly: a ringed icon, what it means, and what will appear here.
class CalmEmpty extends StatelessWidget {
  final String title, body; final IconData icon; final HeroTone tone;
  const CalmEmpty({super.key, required this.title, required this.body, required this.icon, this.tone = HeroTone.green});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity, padding: const EdgeInsets.fromLTRB(24, 36, 24, 36),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: InaivoColors.line),
      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [tone.tint.withValues(alpha: .55), Colors.white])),
    child: Column(children: [
      Container(width: 84, height: 84, decoration: BoxDecoration(shape: BoxShape.circle, color: tone.tint),
        child: Center(child: Container(width: 58, height: 58, decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white), child: Icon(icon, size: 30, color: tone.deep)))),
      const SizedBox(height: 16),
      Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: InaivoColors.ink)),
      const SizedBox(height: 6),
      Text(body, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, height: 1.4, color: InaivoColors.inkMuted)),
    ]),
  );
}

/// A white card with a coloured edge: one request or one item waiting.
class AccentCard extends StatelessWidget {
  final Widget child; final Color accent;
  const AccentCard({super.key, required this.child, required this.accent});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity, padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), boxShadow: const [BoxShadow(color: Color(0x12142819), blurRadius: 10, offset: Offset(0, 3))]),
    foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border(left: BorderSide(color: accent, width: 4))),
    child: child,
  );
}
