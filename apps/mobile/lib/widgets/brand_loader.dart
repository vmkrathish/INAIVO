import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../design/brand.dart';
import '../design/tokens.g.dart';

/// The INAIVO logo with a thin ring travelling around it: one widget for splash, page and inline waits (same concept as the web BrandLoader).
/// The ring is a single CustomPaint driven by an AnimationController inside a RepaintBoundary, so it never rebuilds the tree; it stops under reduced motion.
class BrandLoader extends StatefulWidget {
  final double size;
  final String? label;
  final bool dark;
  const BrandLoader({super.key, this.size = 72, this.label, this.dark = false});
  @override State<BrandLoader> createState() => _BrandLoaderState();
}

class _BrandLoaderState extends State<BrandLoader> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.ring);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) { _c.stop(); } else if (!_c.isAnimating) { _c.repeat(); }
  }
  @override void dispose() { _c.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final reduced = Motion.reduced(context);
    return Semantics(
      label: widget.label ?? 'Loading', liveRegion: true,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: reduced ? 1 : 0, end: 1), duration: const Duration(milliseconds: 400), curve: Motion.ease,
          builder: (_, t, child) => Opacity(opacity: t, child: Transform.scale(scale: .92 + .08 * t, child: child)),
          child: RepaintBoundary(
            child: SizedBox(width: s, height: s, child: Stack(alignment: Alignment.center, children: [
              AnimatedBuilder(animation: _c, builder: (_, __) => CustomPaint(size: Size.square(s), painter: _RingPainter(reduced ? .0 : _c.value, widget.dark))),
              ClipRRect(borderRadius: BorderRadius.circular(s * .64 * .22), child: Image.asset(Brand.logoAsset, width: s * .64, height: s * .64, excludeFromSemantics: true)),
            ])),
          ),
        ),
        if (widget.label != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(widget.label!, style: TextStyle(fontSize: 13, color: widget.dark ? const Color(0xFF8FB095) : InaivoColors.inkMuted))),
      ]),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double t; final bool dark;
  _RingPainter(this.t, this.dark);
  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * .026;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width * .46);
    canvas.drawArc(rect, 0, math.pi * 2, false, Paint()..style = PaintingStyle.stroke..strokeWidth = stroke..color = dark ? const Color(0x24FFFFFF) : const Color(0x240B6812));
    canvas.drawArc(rect, t * math.pi * 2 - math.pi / 2, math.pi * 2 * (t == 0 ? .25 : .28), false,
      Paint()..style = PaintingStyle.stroke..strokeWidth = stroke..strokeCap = StrokeCap.round..color = dark ? Brand.lime : InaivoColors.forest);
  }
  @override bool shouldRepaint(_RingPainter o) => o.t != t || o.dark != dark;
}

/// Page-level wait. Appears after a short delay so quick loads do not flash, and says so if it is taking long, so it never spins silently forever.
class PageLoader extends StatefulWidget {
  final String label; final bool compact; final Duration slowAfter;
  const PageLoader({super.key, this.label = 'Loading', this.compact = false, this.slowAfter = const Duration(seconds: 12)});
  @override State<PageLoader> createState() => _PageLoaderState();
}
class _PageLoaderState extends State<PageLoader> {
  bool _visible = false, _slow = false;
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 120), () { if (mounted) setState(() => _visible = true); });
    Future<void>.delayed(widget.slowAfter, () { if (mounted) setState(() => _slow = true); });
  }
  @override
  Widget build(BuildContext context) => Center(child: AnimatedOpacity(
    opacity: _visible ? 1 : 0, duration: Motion.fast,
    child: Padding(padding: EdgeInsets.all(widget.compact ? 24 : 64),
      child: BrandLoader(size: widget.compact ? 52 : 72, label: _slow ? 'Still working. This is taking longer than usual.' : '${widget.label}…')),
  ));
}

/// Full-screen start-up view: dark forest, logo, name and tagline as one lockup.
class SplashView extends StatelessWidget {
  final String message; final Widget? action;
  const SplashView({super.key, this.message = 'Loading your workspace', this.action});
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Brand.forest950,
    body: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
      const BrandLoader(size: 92, dark: true),
      const SizedBox(height: 18),
      const Text('INAIVO', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: 5, color: Colors.white)),
      const SizedBox(height: 8),
      const Text(Brand.tagline, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: Color(0xFFA9C7AE))),
      const SizedBox(height: 34),
      Text(message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, color: Color(0xFFD6E6D8))),
      if (action != null) Padding(padding: const EdgeInsets.only(top: 16), child: action),
    ])))),
  );
}
