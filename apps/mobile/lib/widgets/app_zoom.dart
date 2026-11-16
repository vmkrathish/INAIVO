import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Two-finger pinch zoom for the whole app, for people who need larger content. Pinch out to enlarge, pinch in to go back.
/// Like a browser's zoom it re-lays the screen out at the smaller logical size and scales it up, so text, pictures and buttons all grow together
/// and nothing is cut off. One-finger scrolling and taps work as usual; the zoom is paused while a picture viewer is open (it zooms the picture itself).
const double kMinAppZoom = 1.0, kMaxAppZoom = 2.5;

/// Screens that handle two-finger gestures themselves (the picture viewer) raise this while they are open.
final ValueNotifier<int> appZoomSuspended = ValueNotifier<int>(0);

class AppZoom extends StatefulWidget {
  final Widget child;
  const AppZoom({super.key, required this.child});
  @override State<AppZoom> createState() => AppZoomState();
}

class AppZoomState extends State<AppZoom> {
  double _zoom = 1, _startZoom = 1, _startDistance = 0;
  final Map<int, Offset> _pointers = {};
  bool _pinching = false;

  double get zoom => _zoom;
  void setZoom(double z) => setState(() => _zoom = z.clamp(kMinAppZoom, kMaxAppZoom));

  double _distance() { final p = _pointers.values.take(2).toList(); return (p[0] - p[1]).distance; }

  void _down(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 2 && appZoomSuspended.value == 0) { _startDistance = _distance(); _startZoom = _zoom; setState(() => _pinching = true); }
  }
  void _move(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    if (_pinching && _pointers.length >= 2 && _startDistance > 24) setZoom(_startZoom * _distance() / _startDistance);
  }
  void _up(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.length < 2 && _pinching) setState(() => _pinching = false);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Listener(
      behavior: HitTestBehavior.translucent, onPointerDown: _down, onPointerMove: _move, onPointerUp: _up, onPointerCancel: _up,
      child: LayoutBuilder(builder: (context, box) {
        // The same widget tree at every zoom (identity at 100%), so the screens below keep their state, scroll position and typed text.
        final z = _zoom, w = box.maxWidth / z, h = box.maxHeight / z;
        return Stack(children: [
          Positioned.fill(child: ClipRect(child: OverflowBox(alignment: Alignment.topLeft, minWidth: 0, minHeight: 0, maxWidth: w, maxHeight: h,
            child: Transform.scale(scale: z, alignment: Alignment.topLeft, child: AbsorbPointer(absorbing: _pinching, child: MediaQuery(
              data: mq.copyWith(size: Size(w, h), padding: mq.padding / z, viewPadding: mq.viewPadding / z, viewInsets: mq.viewInsets / z, systemGestureInsets: mq.systemGestureInsets / z),
              child: SizedBox(width: w, height: h, child: widget.child))))))),
          if (z != 1) Positioned(left: 0, right: 0, bottom: math.max(12, mq.padding.bottom + 8), child: Center(child: Material(
            color: const Color(0xE6143D2A), borderRadius: BorderRadius.circular(24), child: InkWell(
              borderRadius: BorderRadius.circular(24), onTap: () => setZoom(1),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.zoom_out_map, size: 18, color: Colors.white), const SizedBox(width: 8),
                Text('${(z * 100).round()}%  Reset zoom', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
              ]))),
          ))),
        ]);
      }),
    );
  }
}
