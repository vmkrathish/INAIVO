import 'package:flutter/material.dart';
import 'app_zoom.dart';

/// A centred picture preview over a dimmed screen: the picture keeps its own proportions (never cropped or stretched), pinch or double-tap
/// zooms, drag moves a zoomed picture, and the X, a tap outside the card, or Back closes it. If the picture cannot load, a message says so.
Future<void> showImageViewer(BuildContext context, {required String url, required String label}) =>
    Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
      opaque: false, barrierColor: Colors.black54, barrierDismissible: true, barrierLabel: 'Close picture',
      transitionDuration: const Duration(milliseconds: 160), reverseTransitionDuration: const Duration(milliseconds: 110),
      pageBuilder: (_, __, ___) => ImageViewerPage(url: url, label: label),
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOut)), child: child)),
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
  @override void initState() { super.initState(); appZoomSuspended.value++; _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 180)); }   // the viewer zooms the picture itself
  @override void dispose() { appZoomSuspended.value--; _anim.dispose(); _t.dispose(); super.dispose(); }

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

  void _close() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final w = (size.width * .94).clamp(240.0, 760.0), h = (size.height * .78).clamp(260.0, 900.0);
    return Material(
      type: MaterialType.transparency,
      child: Stack(fit: StackFit.expand, children: [
        // A tap anywhere outside the card closes it.
        Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _close, child: const SizedBox.expand())),
        SafeArea(child: Center(child: SizedBox(width: w, height: h, child: Container(
          key: const ValueKey('viewer-card'), clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 24, offset: Offset(0, 8))]),
          child: Column(children: [
            Container(
              height: 52, padding: const EdgeInsets.only(left: 16, right: 4), alignment: Alignment.centerLeft,
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFE6E4DA)))),
              child: Row(children: [
                Expanded(child: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15))),
                IconButton(key: const ValueKey('viewer-close'), tooltip: 'Close picture', icon: const Icon(Icons.close), onPressed: _close),
              ]),
            ),
            Expanded(child: ClipRect(child: LayoutBuilder(builder: (context, box) => GestureDetector(
              onDoubleTapDown: (d) => _tapAt = d.localPosition,
              onDoubleTap: _toggleZoom,
              child: InteractiveViewer(
                key: const ValueKey('viewer-zoom'), transformationController: _t, minScale: 1, maxScale: 6, clipBehavior: Clip.hardEdge,
                // The picture is given exactly the room the card has; `contain` fits it inside without cropping or stretching.
                child: SizedBox(width: box.maxWidth, height: box.maxHeight, child: Padding(padding: const EdgeInsets.all(8), child: Image.network(
                  widget.url, fit: BoxFit.contain, semanticLabel: widget.label, gaplessPlayback: true,
                  loadingBuilder: (_, child, p) => p == null ? child : const Center(child: CircularProgressIndicator()),
                  errorBuilder: (_, __, ___) => const _ViewerError(),
                ))),
              ),
            )))),
          ]),
        )))),
      ]),
    );
  }
}

class _ViewerError extends StatelessWidget {
  const _ViewerError();
  @override
  Widget build(BuildContext context) => const Center(child: Padding(padding: EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
    Icon(Icons.broken_image_outlined, size: 48, color: Color(0xFF8A958D)), SizedBox(height: 10),
    Text('This picture could not be loaded.', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w600)),
    SizedBox(height: 4), Text('Close this and try again in a moment.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF6A776E), fontSize: 13)),
  ])));
}
