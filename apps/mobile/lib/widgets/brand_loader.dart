import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

/// Full-screen opening view: forest background, logo, wordmark, a three-node route line with a lime dot travelling along it, and the opening tagline.
/// The sequence plays over [Motion.opening]; while the session check is still pending the dot keeps travelling and "Checking your session" is shown.
/// Tap or any key calls [onSkip]. Under reduced motion every element is shown at once and nothing moves.
class SplashView extends StatefulWidget {
  final String message; final Widget? action; final VoidCallback? onSkip;
  const SplashView({super.key, this.message = 'Loading your workspace', this.action, this.onSkip});
  @override State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView> with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(vsync: this, duration: Motion.opening);
  late final AnimationController _dot = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _intro.value = 1; _dot.stop();
    } else {
      if (_intro.value == 0 && !_intro.isAnimating) _intro.forward();
      if (!_dot.isAnimating && widget.action == null) _dot.repeat();
    }
  }
  @override void didUpdateWidget(SplashView old) {
    super.didUpdateWidget(old);
    if (widget.action != null) _dot.stop();   // the retry state is still: nothing is travelling while we wait for the person
  }
  @override void dispose() { _intro.dispose(); _dot.dispose(); super.dispose(); }

  Animation<double> _step(double a, double b, [Curve c = Motion.ease]) => CurvedAnimation(parent: _intro, curve: Interval(a, b, curve: c));

  @override
  Widget build(BuildContext context) {
    final logo = _step(0, .30), word = _step(.20, .45), line = _step(.30, .70, Curves.easeInOut), tag = _step(.55, .85), msg = _step(.60, .80);
    final offline = widget.action != null;
    return Scaffold(
      backgroundColor: Brand.forest950,
      body: Focus(
        autofocus: true,
        onKeyEvent: (_, e) { if (e is KeyDownEvent && widget.onSkip != null) { widget.onSkip!(); return KeyEventResult.handled; } return KeyEventResult.ignored; },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque, onTap: widget.onSkip,
          child: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
            FadeTransition(opacity: logo, child: ScaleTransition(scale: Tween<double>(begin: .92, end: 1).animate(logo),
              child: ClipRRect(borderRadius: BorderRadius.circular(18), child: Image.asset(Brand.logoAsset, width: 84, height: 84, semanticLabel: 'INAIVO')))),
            const SizedBox(height: 18),
            FadeTransition(opacity: word, child: const Text('INAIVO', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: 5, color: Colors.white))),
            const SizedBox(height: 16),
            ExcludeSemantics(child: RepaintBoundary(child: AnimatedBuilder(
              animation: Listenable.merge([_intro, _dot]),
              builder: (_, __) => CustomPaint(size: const Size(168, 14), painter: _RoutePainter(line.value, offline ? -1 : _dot.value)),
            ))),
            const SizedBox(height: 14),
            FadeTransition(opacity: tag, child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, .25), end: Offset.zero).animate(tag),
              child: const Text(Brand.openingTagline, textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: Color(0xFFA9C7AE), letterSpacing: .3)),
            )),
            const SizedBox(height: 30),
            FadeTransition(opacity: offline ? const AlwaysStoppedAnimation<double>(1) : msg, child: Semantics(liveRegion: true,
              child: Text(widget.message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, color: Color(0xFFD6E6D8))))),
            if (widget.action != null) Padding(padding: const EdgeInsets.only(top: 16), child: widget.action),
          ])))),
        ),
      ),
    );
  }
}

/// Three nodes joined by a line that draws in once, then a lime dot that travels node to node. [dot] < 0 means no dot (still state).
class _RoutePainter extends CustomPainter {
  final double draw, dot;
  _RoutePainter(this.draw, this.dot);
  @override
  void paint(Canvas canvas, Size size) {
    const r = 3.5; final y = size.height / 2; final x0 = r, x1 = size.width - r, xm = size.width / 2;
    canvas.drawLine(Offset(x0, y), Offset(x0 + (x1 - x0) * draw, y), Paint()..color = const Color(0x4DFFFFFF)..strokeWidth = 1.5..strokeCap = StrokeCap.round);
    final node = Paint()..color = Brand.lime;
    for (final x in [x0, xm, x1]) {
      final shown = ((draw - (x - x0) / (x1 - x0) + .08) * 8).clamp(0.0, 1.0);
      if (shown > 0) canvas.drawCircle(Offset(x, y), r * shown, node);
    }
    if (dot >= 0 && draw >= 1) {
      final e = Curves.easeInOut.transform(dot);
      final fade = (math.min(dot, 1 - dot) * 6).clamp(0.0, 1.0);
      final p = Offset(x0 + (x1 - x0) * e, y);
      canvas.drawCircle(p, 8, Paint()..color = Brand.lime.withValues(alpha: .22 * fade));
      canvas.drawCircle(p, 4.5, Paint()..color = Brand.lime.withValues(alpha: fade));
    }
  }
  @override bool shouldRepaint(_RoutePainter o) => o.draw != draw || o.dot != dot;
}
