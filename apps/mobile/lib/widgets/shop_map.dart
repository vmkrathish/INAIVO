import 'dart:math' show Point;

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart' show EagerGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../design/tokens.g.dart';
import 'app_zoom.dart';

/// Sankagiri, Salem District, Tamil Nadu. Where the map first opens; it is never saved as a location and the map can move anywhere.
const shopMapDefaultCenter = LatLng(11.444814, 78.004414);
const shopMapDefaultZoom = 13.0;
const _tiles = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const _userAgent = 'in.inaivo.app';

String? locationError(String lat, String lng) {
  final a = lat.trim(), b = lng.trim();
  if (a.isEmpty && b.isEmpty) return null;
  if (a.isEmpty || b.isEmpty) return 'Enter both latitude and longitude, or leave both empty.';
  final x = double.tryParse(a), y = double.tryParse(b);
  if (x == null || x < -90 || x > 90) return 'Latitude must be a number between -90 and 90.';
  if (y == null || y < -180 || y > 180) return 'Longitude must be a number between -180 and 180.';
  return null;
}

Widget _pin() => const Icon(Icons.location_on, color: InaivoColors.forest, size: 44, shadows: [Shadow(blurRadius: 6, color: Colors.black38)]);

class _Attribution extends StatelessWidget {
  const _Attribution();
  @override Widget build(BuildContext context) => const Align(alignment: Alignment.bottomRight, child: Padding(padding: EdgeInsets.all(2),
    child: ColoredBox(color: Color(0xCCFFFFFF), child: Padding(padding: EdgeInsets.symmetric(horizontal: 4, vertical: 1), child: Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 10))))));
}

/// While a finger is on the map the app-wide pinch-to-zoom is paused, so a two-finger pinch zooms the map and never the page around it.
/// Pinch and scrolling everywhere else in the app are untouched.
class MapPinchGuard extends StatefulWidget {
  final Widget child;
  const MapPinchGuard({super.key, required this.child});
  @override State<MapPinchGuard> createState() => _MapPinchGuardState();
}

class _MapPinchGuardState extends State<MapPinchGuard> {
  int _down = 0; bool _held = false;
  void _hold() { if (!_held) { _held = true; appZoomSuspended.value++; } }
  void _release() { if (_held) { _held = false; appZoomSuspended.value--; } }
  @override void dispose() { _release(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Listener(behavior: HitTestBehavior.translucent,
    onPointerDown: (_) { _down++; _hold(); },
    onPointerUp: (_) { _down = (_down - 1).clamp(0, 99); if (_down == 0) _release(); },
    onPointerCancel: (_) { _down = (_down - 1).clamp(0, 99); if (_down == 0) _release(); },
    child: widget.child);
}

/// The shop pin. It can be dragged: [onMove] reports each pixel delta and [onEnd] fires when the finger lifts.
class _DraggablePin extends StatelessWidget {
  final void Function(Offset delta) onMove; final VoidCallback onEnd;
  const _DraggablePin({required this.onMove, required this.onEnd});
  @override
  Widget build(BuildContext context) => RawGestureDetector(   // claims the touch at once, so the map underneath neither pans nor zooms while the pin is being moved
    key: const ValueKey('shop-pin'), behavior: HitTestBehavior.opaque,
    gestures: {EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(() => EagerGestureRecognizer(), (_) {})},
    child: Listener(onPointerMove: (e) => onMove(e.delta), onPointerUp: (_) => onEnd(), onPointerCancel: (_) => onEnd(), child: _pin()));
}

/// Read-only map of a saved shop location.
class ShopLocationMap extends StatelessWidget {
  final double latitude, longitude; final double height;
  const ShopLocationMap({super.key, required this.latitude, required this.longitude, this.height = 260});
  @override
  Widget build(BuildContext context) {
    final p = LatLng(latitude, longitude);
    return ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(height: height, child: Stack(children: [
      MapPinchGuard(child: FlutterMap(options: MapOptions(initialCenter: p, initialZoom: 16, interactionOptions: const InteractionOptions(flags: InteractiveFlag.drag | InteractiveFlag.pinchZoom | InteractiveFlag.doubleTapZoom)),
        children: [TileLayer(urlTemplate: _tiles, userAgentPackageName: _userAgent), MarkerLayer(markers: [Marker(point: p, width: 44, height: 44, alignment: Alignment.topCenter, child: _pin())])])),
      const _Attribution(),
    ])));
  }
}

/// Optional shop location: tap the map, search an address, or type the numbers. Nothing is chosen until the admin does one of these, and the device's own location is never requested.
class ShopLocationPicker extends StatefulWidget {
  final String latitude, longitude; final String addressHint; final void Function(String lat, String lng) onChanged;
  const ShopLocationPicker({super.key, required this.latitude, required this.longitude, required this.onChanged, this.addressHint = ''});
  @override State<ShopLocationPicker> createState() => _ShopLocationPickerState();
}

class _ShopLocationPickerState extends State<ShopLocationPicker> {
  final _map = MapController();
  late final _lat = TextEditingController(text: widget.latitude), _lng = TextEditingController(text: widget.longitude), _query = TextEditingController();
  List<Map<String, dynamic>>? _hits; String? _message; bool _busy = false;
  LatLng? _dragging;   // where the pin is while a finger is moving it; saved when the finger lifts

  @override
  void didUpdateWidget(ShopLocationPicker old) {
    super.didUpdateWidget(old);
    if (widget.latitude != _lat.text) _lat.text = widget.latitude;     // the form was loaded, cleared or changed from outside
    if (widget.longitude != _lng.text) _lng.text = widget.longitude;
  }
  @override void dispose() { _lat.dispose(); _lng.dispose(); _query.dispose(); super.dispose(); }

  LatLng? get _point {
    if (locationError(widget.latitude, widget.longitude) != null || widget.latitude.isEmpty) return null;
    return LatLng(double.parse(widget.latitude), double.parse(widget.longitude));
  }

  void _dragBy(Offset d) {
    final p = _dragging ?? _point; if (p == null) return;
    final cam = _map.camera, at = cam.latLngToScreenPoint(p);
    setState(() => _dragging = cam.pointToLatLng(Point<double>(at.x + d.dx, at.y + d.dy)));
  }
  void _dragEnd() { final d = _dragging; if (d == null) return; setState(() => _dragging = null); _set(d.latitude, d.longitude); }

  void _set(double lat, double lng, {bool move = false}) {
    widget.onChanged(lat.toStringAsFixed(6), lng.toStringAsFixed(6));
    if (move) _map.move(LatLng(lat, lng), 16);
  }

  Future<void> _search() async {
    final q = (_query.text.isNotEmpty ? _query.text : widget.addressHint).trim();
    if (q.length < 3) { setState(() => _message = 'Type an address, area or landmark to search.'); return; }
    setState(() { _busy = true; _message = null; _hits = null; });
    try {   // one request per tap, never as-you-type: the public OpenStreetMap service allows about one request a second
      final res = await Dio().get<List<dynamic>>('https://nominatim.openstreetmap.org/search', queryParameters: {'format': 'jsonv2', 'limit': 5, 'countrycodes': 'in', 'q': q});
      final list = (res.data ?? const []).cast<Map<String, dynamic>>();
      setState(() { _hits = list; if (list.isEmpty) _message = 'No match found. Try a nearby landmark, or tap the map to place the pin.'; });
    } catch (_) {
      setState(() => _message = 'Address search is not available right now. You can still tap the map to place the pin.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final p = _point, err = locationError(widget.latitude, widget.longitude);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: TextField(controller: _query, textInputAction: TextInputAction.search, onSubmitted: (_) => _search(),
          decoration: InputDecoration(labelText: 'Find on map', hintText: widget.addressHint.isEmpty ? 'Street, area or landmark' : 'Search the address above, or type another', helperText: 'Optional. Tap the map to place the pin, then drag it to adjust.'))),
        const SizedBox(width: 10),
        Padding(padding: const EdgeInsets.only(top: 4), child: OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(96, 48)), onPressed: _busy ? null : _search,
          child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Search'))),
      ]),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_message!, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
      if (_hits != null && _hits!.isNotEmpty) Container(margin: const EdgeInsets.only(top: 8), constraints: const BoxConstraints(maxHeight: 200), decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(8), color: Colors.white),
        child: ListView(shrinkWrap: true, children: [for (final h in _hits!) ListTile(dense: true, title: Text('${h['display_name']}', maxLines: 2, overflow: TextOverflow.ellipsis),
          onTap: () { final la = double.tryParse('${h['lat']}'), lo = double.tryParse('${h['lon']}'); if (la != null && lo != null) { _set(la, lo, move: true); setState(() => _hits = null); } })])),
      const SizedBox(height: 12),
      ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(height: 300, child: Stack(children: [
        MapPinchGuard(child: FlutterMap(mapController: _map, options: MapOptions(initialCenter: p ?? shopMapDefaultCenter, initialZoom: p == null ? shopMapDefaultZoom : 16, onTap: (_, ll) => _set(ll.latitude, ll.longitude)),
          children: [TileLayer(urlTemplate: _tiles, userAgentPackageName: _userAgent), if (p != null) MarkerLayer(markers: [Marker(point: _dragging ?? p, width: 44, height: 44, alignment: Alignment.topCenter, child: _DraggablePin(onMove: _dragBy, onEnd: _dragEnd))])])),
        const _Attribution(),
      ]))),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (context, c) {
        final lat = TextField(controller: _lat, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: InputDecoration(labelText: 'Latitude', hintText: 'e.g. 13.082680', errorText: err != null && !err.startsWith('Longitude') ? err : null), onChanged: (v) => widget.onChanged(v.trim(), _lng.text.trim()));
        final lng = TextField(controller: _lng, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: InputDecoration(labelText: 'Longitude', hintText: 'e.g. 80.270700', errorText: err != null && err.startsWith('Longitude') ? err : null), onChanged: (v) => widget.onChanged(_lat.text.trim(), v.trim()));
        return c.maxWidth < 420 ? Column(children: [lat, const SizedBox(height: 12), lng]) : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: lat), const SizedBox(width: 12), Expanded(child: lng)]);
      }),
      Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: widget.latitude.isEmpty && widget.longitude.isEmpty ? null : () { setState(() { _hits = null; _message = null; }); widget.onChanged('', ''); }, icon: const Icon(Icons.location_off_outlined), label: const Text('Clear location'))),
    ]);
  }
}
