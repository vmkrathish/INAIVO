import 'package:flutter/material.dart';

/// A full-screen picture viewer like a chat app's: centred on black, never stretched, pinch to zoom, double-tap to zoom in and out,
/// drag to move, and closed by the back button, the X or a tap outside the picture.
Future<void> showImageViewer(BuildContext context, {required String url, required String label}) =>
    Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
      opaque: false, barrierColor: Colors.black, barrierDismissible: true, barrierLabel: 'Close picture',
      transitionDuration: const Duration(milliseconds: 140), reverseTransitionDuration: const Duration(milliseconds: 100),
      pageBuilder: (_, __, ___) => ImageViewerPage(url: url, label: label),
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    ));

class ImageViewerPage extends StatefulWidget {
  final String url, label;
  const ImageViewerPage({super.key, required this.url, required this.label});
  @override State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage> with SingleTickerProviderStateMixin {
  final _t = TransformationController();
  late final AnimationController _anim;
  Offset _tapAt = Offset.zero;
  @override void initState() { super.initState(); _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 180)); }
  @override void dispose() { _anim.dispose(); _t.dispose(); super.dispose(); }

  double get _scale => _t.value.getMaxScaleOnAxis();

  void _toggleZoom() {
    final from = _t.value.clone();
    final Matrix4 to;
    if (_scale > 1.05) { to = Matrix4.identity(); }
    else { const z = 2.5; to = Matrix4.identity()..setEntry(0, 0, z)..setEntry(1, 1, z)..setEntry(0, 3, -_tapAt.dx * (z - 1))..setEntry(1, 3, -_tapAt.dy * (z - 1)); }   // zoom in around the tapped point
    final tween = Matrix4Tween(begin: from, end: to).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOut));
    void tick() => _t.value = tween.value;
    _anim..reset()..addListener(tick);
    _anim.forward().whenComplete(() => _anim.removeListener(tick));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: .95),
      body: Stack(fit: StackFit.expand, children: [
        // A tap anywhere that is not the picture closes the viewer.
        Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => Navigator.of(context).maybePop(), child: const SizedBox.expand())),
        SafeArea(child: Center(child: GestureDetector(
          onDoubleTapDown: (d) => _tapAt = d.localPosition,
          onDoubleTap: _toggleZoom,
          child: InteractiveViewer(
            key: const ValueKey('viewer-zoom'), transformationController: _t, minScale: 1, maxScale: 6, clipBehavior: Clip.none,
            child: Image.network(widget.url, fit: BoxFit.contain, semanticLabel: widget.label, gaplessPlayback: true,
              loadingBuilder: (_, child, p) => p == null ? child : const SizedBox(height: 120, child: Center(child: CircularProgressIndicator(color: Colors.white))),
              errorBuilder: (_, __, ___) => const Padding(padding: EdgeInsets.all(24), child: Text('This picture could not be loaded.', style: TextStyle(color: Colors.white)))),
          ),
        ))),
        SafeArea(child: Align(alignment: Alignment.topRight, child: Padding(padding: const EdgeInsets.all(8), child: IconButton.filled(
          key: const ValueKey('viewer-close'), tooltip: 'Close picture', style: IconButton.styleFrom(backgroundColor: Colors.white24, foregroundColor: Colors.white, minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).maybePop()))),
        ),
      ]),
    );
  }
}
