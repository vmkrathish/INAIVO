import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inaivo/data/geo_service.dart';
import 'package:inaivo/widgets/shop_map.dart';
import 'package:latlong2/latlong.dart';

class _Locator implements DeviceLocator {
  int calls = 0; Object? error; LatLng at = const LatLng(11.7401, 78.9594);
  @override Future<LatLng> current() async { calls++; if (error != null) throw error!; return at; }
}

class _Geo implements GeoLookup {
  final reverseCalls = <(double, double)>[]; final gates = <Completer<GeoAddress>>[]; bool manual = false; Object? fail; List<GeoHit> hits = const [];
  GeoAddress answer = const GeoAddress(address: '12 Salem Main Road, Kallakurichi, Tamil Nadu, 606202, India', townOrCity: 'Kallakurichi', postcode: '606202', found: true, complete: true);
  @override Future<GeoAddress> reverse(double lat, double lng) { reverseCalls.add((lat, lng)); if (fail != null) return Future.error(fail!); if (manual) { final c = Completer<GeoAddress>(); gates.add(c); return c.future; } return Future.value(answer); }
  @override Future<List<GeoHit>> search(String q) async { if (fail != null) throw fail!; return hits; }
}

Future<({List<List<String>> seen, List<GeoAddress> addresses, AddressSync sync})> _pump(WidgetTester t, {required _Geo geo, required _Locator loc, String lat = '', String lng = ''}) async {
  t.view.physicalSize = const Size(800, 1600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
  final seen = <List<String>>[], addresses = <GeoAddress>[], sync = AddressSync();
  late StateSetter set;
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: StatefulBuilder(builder: (c, s) { set = s;
    return ShopLocationPicker(latitude: lat, longitude: lng, geo: geo, locator: loc, sync: sync, lookupDelay: const Duration(milliseconds: 10), onAddress: addresses.add,
      onChanged: (a, b) { seen.add([a, b]); set(() { lat = a; lng = b; }); }); })))));
  await t.pump();
  return (seen: seen, addresses: addresses, sync: sync);
}

void main() {
  group('Use current location', () {
    testWidgets('nothing is requested until the button is tapped', (t) async {
      final loc = _Locator(), geo = _Geo();
      final r = await _pump(t, geo: geo, loc: loc);
      expect(loc.calls, 0); expect(geo.reverseCalls, isEmpty); expect(r.seen, isEmpty);
      expect(find.byKey(const ValueKey('use-current-location')), findsOneWidget);
    });

    testWidgets('a tap places the pin, fills both coordinate fields and the address', (t) async {
      final loc = _Locator(), geo = _Geo();
      final r = await _pump(t, geo: geo, loc: loc);
      await t.tap(find.byKey(const ValueKey('use-current-location'))); await t.pump(); await t.pump(const Duration(milliseconds: 50)); await t.pump();
      expect(loc.calls, 1);
      expect(r.seen.last, ['11.740100', '78.959400']);
      expect(geo.reverseCalls.single, (11.7401, 78.9594));
      expect(r.addresses.single.address, contains('Kallakurichi'));
      expect(find.text('Address filled from the map. You can edit it.'), findsOneWidget);
      expect(find.byKey(const ValueKey('shop-pin')), findsOneWidget);
    });

    for (final (problem, text) in [(LocationProblem.denied, 'permission was not given'), (LocationProblem.deniedForever, 'blocked for this app'), (LocationProblem.serviceDisabled, 'turned off'), (LocationProblem.timeout, 'GPS fix')]) {
      testWidgets('$problem shows a clear message and leaves the form untouched', (t) async {
        final loc = _Locator()..error = LocationFailure(problem), geo = _Geo();
        final r = await _pump(t, geo: geo, loc: loc);
        await t.tap(find.byKey(const ValueKey('use-current-location'))); await t.pump(); await t.pump();
        expect(find.textContaining(text), findsOneWidget);
        expect(r.seen, isEmpty); expect(geo.reverseCalls, isEmpty); expect(r.addresses, isEmpty);
      });
    }
  });

  group('Address from the map', () {
    testWidgets('tapping the map looks the address up; a failed lookup says so and keeps manual entry available', (t) async {
      final geo = _Geo()..fail = const LocationFailure(LocationProblem.unavailable);
      final r = await _pump(t, geo: geo, loc: _Locator(), lat: '11.444814', lng: '78.004414');
      await t.tapAt(t.getCenter(find.byKey(const ValueKey('shop-pin'))).translate(60, 60)); await t.pump(const Duration(milliseconds: 500)); await t.pump(const Duration(milliseconds: 100)); await t.pump();
      expect(geo.reverseCalls, hasLength(1));
      expect(r.addresses, isEmpty);
      expect(find.byKey(const ValueKey('address-note')), findsOneWidget);
      expect(find.byKey(const ValueKey('refresh-address')), findsOneWidget);
    });

    testWidgets('an outdated answer never overwrites a newer pin, and a typed address is not overwritten', (t) async {
      final geo = _Geo()..manual = true;
      final r = await _pump(t, geo: geo, loc: _Locator()..at = const LatLng(11.0, 78.0));
      await t.tap(find.byKey(const ValueKey('use-current-location'))); await t.pump(); await t.pump(const Duration(milliseconds: 50));   // request 1 in flight
      await t.tap(find.byKey(const ValueKey('use-current-location'))); await t.pump(); await t.pump(const Duration(milliseconds: 50));   // request 2 in flight
      expect(geo.gates, hasLength(2));
      geo.gates[1].complete(const GeoAddress(address: 'NEW', found: true)); await t.pump();
      geo.gates[0].complete(const GeoAddress(address: 'OLD', found: true)); await t.pump();
      expect(r.addresses.map((a) => a.address), ['NEW']);   // the slow, older answer was dropped

      await t.tap(find.byKey(const ValueKey('use-current-location'))); await t.pump(); await t.pump(const Duration(milliseconds: 50));
      r.sync.userEdited();                                  // the person types into the Address field while the lookup is still running
      geo.gates[2].complete(const GeoAddress(address: 'LATE', found: true)); await t.pump();
      expect(r.addresses.map((a) => a.address), ['NEW']);
      expect(find.text('Your typed address was kept.'), findsOneWidget);
    });

    testWidgets('"Use address from map" replaces an edited address on request', (t) async {
      final geo = _Geo();
      final r = await _pump(t, geo: geo, loc: _Locator(), lat: '11.444814', lng: '78.004414');
      r.sync.userEdited();
      await t.tap(find.byKey(const ValueKey('refresh-address'))); await t.pump(); await t.pump(const Duration(milliseconds: 50)); await t.pump();
      expect(r.addresses, hasLength(1));
    });

    test('AddressSync only accepts the newest, unedited ticket', () {
      final s = AddressSync(); final a = s.begin(), b = s.begin();
      expect(s.accept(a), isFalse); expect(s.accept(b), isTrue);
      s.userEdited(); expect(s.accept(b), isFalse);
      final c = s.begin(); expect(s.accept(c), isTrue);   // choosing a new location replaces the typed address
    });

    test('GeoAddress reads only what the server returned', () {
      final g = GeoAddress.fromJson({'found': true, 'complete': false, 'address': 'NH 79, Tamil Nadu, India', 'components': {'postcode': null, 'town_or_city': null, 'locality': null}});
      expect(g.postcode, isNull); expect(g.townOrCity, isNull); expect(g.complete, isFalse);
    });
  });

  group('Address search', () {
    testWidgets('a result moves the pin and looks the address up; a failure is explained', (t) async {
      final geo = _Geo()..hits = const [GeoHit('Kallakurichi, Tamil Nadu, India', 11.74, 78.96, 'Kallakurichi')];
      final r = await _pump(t, geo: geo, loc: _Locator());
      await t.enterText(find.byType(TextField).first, 'Kallakurichi'); await t.tap(find.text('Search')); await t.pump(); await t.pump();
      await t.tap(find.text('Kallakurichi, Tamil Nadu, India')); await t.pump(); await t.pump(const Duration(milliseconds: 50)); await t.pump();
      expect(r.seen.last, ['11.740000', '78.960000']); expect(geo.reverseCalls, hasLength(1));

      geo.fail = const LocationFailure(LocationProblem.unavailable);
      await t.enterText(find.byType(TextField).first, 'Somewhere'); await t.tap(find.text('Search')); await t.pump(); await t.pump();
      expect(find.textContaining('still tap the map'), findsOneWidget);
    });
  });
}
