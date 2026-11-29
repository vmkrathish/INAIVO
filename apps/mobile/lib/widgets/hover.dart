import 'package:flutter/material.dart';

import '../design/brand.dart';

/// Pointer-hover feedback for cards and tiles, matching the web app (styles.css `a.x-stat:hover`, `.x-pcard:hover`):
/// a soft shadow that fades in and, where the web lifts the card, a 1px rise, both over Motion.fast (0.15s).
/// Only a mouse (or stylus) hovers, so on a phone nothing changes and the InkWell ripple stays the touch feedback.
/// The effect is paint-only: layout, hit area and the child are untouched. It is skipped when the system asks for reduced motion.
class HoverLift extends StatefulWidget {
  final Widget child;
  final double radius;
  final double lift;
  final List<BoxShadow> shadow;
  final Color? hoverBorder;   // web `.x-tile:hover`: the 1px border turns brand green
  final bool enabled;
  const HoverLift({super.key, required this.child, required this.radius, this.shadow = const [], this.hoverBorder, this.lift = 0, this.enabled = true});

  @override
  State<HoverLift> createState() => _HoverLiftState();
}

class _HoverLiftState extends State<HoverLift> {
  bool _hovered = false;

  void _set(bool v) { if (_hovered != v && mounted) setState(() => _hovered = v); }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final on = _hovered;
    return MouseRegion(
      onEnter: (_) => _set(true),
      onExit: (_) => _set(false),
      child: AnimatedContainer(
        duration: Motion.reduced(context) ? Duration.zero : Motion.fast,
        curve: Curves.ease,
        transform: Matrix4.translationValues(0, on ? -widget.lift : 0, 0),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(widget.radius), boxShadow: on ? widget.shadow : const <BoxShadow>[]),
        foregroundDecoration: widget.hoverBorder == null ? null : BoxDecoration(borderRadius: BorderRadius.circular(widget.radius),
          border: Border.all(color: on ? widget.hoverBorder! : widget.hoverBorder!.withValues(alpha: 0))),
        child: widget.child,
      ),
    );
  }
}

/// The web's `--shadow` (0 6px 22px rgba(20,32,24,.08)) and the product card's hover shadow (0 4px 14px rgba(20,40,25,.08)).
const kHoverShadowStat = [BoxShadow(color: Color(0x14142018), blurRadius: 22, offset: Offset(0, 6))];
const kHoverShadowCard = [BoxShadow(color: Color(0x14142819), blurRadius: 14, offset: Offset(0, 4))];
