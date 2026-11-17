import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/geo_service.dart';
import 'package:inaivo/widgets/shop_map.dart';
import 'package:latlong2/latlong.dart';

class _Locator implements DeviceLocator {
  int calls = 0; Object? error; LatLng at = const LatLng(11.7401, 78.9594);
  @override Future<LatLng> current() async { calls++; if (error != null) throw error!; return at; }
}

/// Only place search exists: there is no reverse lookup to call.
class _Geo implements GeoLookup {
  int searches = 0; Object? fail; List<GeoHit> hits = const [];
  @override Future<List<GeoHit>> search(String q) async { searches++; if (fail != null) throw fail!; return hits; }
}

Future<List<List<String>>> _pump(WidgetTester t, {required _Geo geo, required _Locator loc, String lat = '', String lng = ''}) async {
  t.view.physicalSize = const Size(800, 1600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  final seen = <List<String>>[];
  late StateSetter set;
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: StatefulBuilder(builder: (c, s) { set = s;
    return ShopLocationPicker(latitude: lat, longitude: lng, geo: geo, locator: loc,
      onChanged: (a, b) { seen.add([a, b]); set(() { lat = a; lng = b; }); }); })))));
  await t.pump();
  return seen;
}

void main() {
  group('Use current location', () {
    testWidgets('nothing is requested until the button is tapped', (t) async {
      final loc = _Locator(), geo = _Geo();
      final seen = await _pump(t, geo: geo, loc: loc);
      expect(loc.calls, 0); expect(geo.searches, 0); expect(seen, isEmpty);
      expect(find.byKey(const ValueKey('use-current-location')), findsOneWidget);
    });

    testWidgets('a tap places the pin and fills the two coordinates only; nothing is looked up', (t) async {
      final loc = _Locator(), geo = _Geo();
      final seen = await _pump(t, geo: geo, loc: loc);
      await t.tap(find.byKey(const ValueKey('use-current-location'))); await t.pump(); await t.pump(const Duration(milliseconds: 50)); await t.pump();
      expect(loc.calls, 1);
      expect(seen.last, ['11.740100', '78.959400']); expect(seen, hasLength(1));
      expect(geo.searches, 0);
      expect(find.byKey(const ValueKey('address-note')), findsNothing);
      expect(find.byKey(const ValueKey('refresh-address')), findsNothing);
      expect(find.text('Use address from map'), findsNothing);
      expect(find.byKey(const ValueKey('shop-pin')), findsOneWidget);
    });

    for (final (problem, text) in [(LocationProblem.denied, 'permission was not given'), (LocationProblem.deniedForever, 'blocked for this app'), (LocationProblem.serviceDisabled, 'turned off'), (LocationProblem.timeout, 'GPS fix'), (LocationProblem.unavailable, 'not available right now')]) {
      testWidgets('$problem shows a clear message and leaves the form untouched', (t) async {
        final loc = _Locator()..error = LocationFailure(problem), geo = _Geo();
        final seen = await _pump(t, geo: geo, loc: loc);
        await t.tap(find.byKey(const ValueKey('use-current-location'))); await t.pump(); await t.pump();
        expect(find.textContaining(text), findsOneWidget);
        expect(seen, isEmpty); expect(geo.searches, 0);
      });
    }
  });

  group('map pin and typed numbers', () {
    testWidgets('tapping the map moves the pin and reports coordinates only', (t) async {
      final geo = _Geo();
      final seen = await _pump(t, geo: geo, loc: _Locator(), lat: '11.444814', lng: '78.004414');
      await t.tapAt(t.getCenter(find.byKey(const ValueKey('shop-pin'))).translate(60, 60)); await t.pump(const Duration(milliseconds: 500)); await t.pump(const Duration(milliseconds: 100)); await t.pump();
      expect(seen, hasLength(1)); expect(geo.searches, 0);
      expect(find.byKey(const ValueKey('address-note')), findsNothing);
    });

    testWidgets('typing latitude and longitude reports them and starts no lookup', (t) async {
      final geo = _Geo();
      final seen = await _pump(t, geo: geo, loc: _Locator());
      await t.enterText(find.widgetWithText(TextField, 'Latitude'), '13.08'); await t.enterText(find.widgetWithText(TextField, 'Longitude'), '80.27');
      await t.pump(const Duration(seconds: 2));
      expect(seen.last, ['13.08', '80.27']); expect(geo.searches, 0);
      expect(find.byKey(const ValueKey('address-note')), findsNothing);
    });

    test('there is no address type or reverse lookup in the geo service', () {
      expect(_Geo().search('x'), isA<Future<List<GeoHit>>>());
    });
  });

  group('Place search', () {
    testWidgets('a result moves the pin (coordinates only); a failure is explained', (t) async {
      final geo = _Geo()..hits = const [GeoHit('Kallakurichi, Tamil Nadu, India', 11.74, 78.96, 'Kallakurichi')];
      final seen = await _pump(t, geo: geo, loc: _Locator());
      await t.enterText(find.byType(TextField).first, 'Kallakurichi'); await t.tap(find.text('Search')); await t.pump(); await t.pump();
      await t.tap(find.text('Kallakurichi, Tamil Nadu, India')); await t.pump(); await t.pump(const Duration(milliseconds: 50)); await t.pump();
      expect(seen.last, ['11.740000', '78.960000']);

      geo.fail = const LocationFailure(LocationProblem.unavailable);
      await t.enterText(find.byType(TextField).first, 'Somewhere'); await t.tap(find.text('Search')); await t.pump(); await t.pump();
      expect(find.textContaining('still tap the map'), findsOneWidget);
    });
  });
}
