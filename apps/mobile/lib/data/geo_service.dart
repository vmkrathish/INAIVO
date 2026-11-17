import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'api_client.dart';
import 'api_failure.dart';

/// A reverse-geocoded address. Only parts OpenStreetMap returned are filled; nothing is invented.
class GeoAddress {
  final String? address, townOrCity, postcode;
  final bool found, complete;
  const GeoAddress({this.address, this.townOrCity, this.postcode, this.found = false, this.complete = false});
  factory GeoAddress.fromJson(Map<String, dynamic> j) {
    final c = (j['components'] as Map?)?.cast<String, dynamic>();
    return GeoAddress(address: j['address'] as String?, townOrCity: c?['town_or_city'] as String? ?? c?['locality'] as String?, postcode: c?['postcode'] as String?, found: j['found'] == true, complete: j['complete'] == true);
  }
}

class GeoHit {
  final String label; final double latitude, longitude; final String? address;
  const GeoHit(this.label, this.latitude, this.longitude, this.address);
}

/// Address lookups go through the INAIVO server (which follows the OpenStreetMap usage policy, caches and rate-limits); the app never calls Nominatim itself.
abstract class GeoLookup {
  Future<GeoAddress> reverse(double lat, double lng);
  Future<List<GeoHit>> search(String query);
}

class ApiGeoLookup implements GeoLookup {
  final Api api;
  ApiGeoLookup(this.api);
  @override
  Future<GeoAddress> reverse(double lat, double lng) async => GeoAddress.fromJson(await api.map('/geo/reverse', query: {'lat': lat, 'lng': lng}));
  @override
  Future<List<GeoHit>> search(String query) async {
    final r = await api.map('/geo/search', query: {'q': query});
    return [for (final h in (r['results'] as List? ?? const []).cast<Map<String, dynamic>>())
      GeoHit(h['label'] as String? ?? '', (h['latitude'] as num).toDouble(), (h['longitude'] as num).toDouble(), h['address'] as String?)];
  }
}

enum LocationProblem { serviceDisabled, denied, deniedForever, timeout, unavailable }

class LocationFailure implements Exception {
  final LocationProblem problem;
  const LocationFailure(this.problem);
  String get message => switch (problem) {
    LocationProblem.serviceDisabled => 'Location (GPS) is turned off on this device. Turn it on, or tap the map to place the pin.',
    LocationProblem.denied => 'Location permission was not given. You can allow it and try again, or tap the map to place the pin.',
    LocationProblem.deniedForever => 'Location permission is blocked for this app. Allow it in the phone settings, or tap the map to place the pin.',
    LocationProblem.timeout => 'Could not get a GPS fix in time. Move to an open area and try again, or tap the map to place the pin.',
    LocationProblem.unavailable => 'The device location is not available right now. Tap the map to place the pin.',
  };
}

/// The device's position, requested ONLY when [current] is called (the Use Current Location button). Replaceable in tests.
abstract class DeviceLocator {
  Future<LatLng> current();
}

class GeolocatorDeviceLocator implements DeviceLocator {
  const GeolocatorDeviceLocator();
  @override
  Future<LatLng> current() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw const LocationFailure(LocationProblem.serviceDisabled);
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.deniedForever) throw const LocationFailure(LocationProblem.deniedForever);
      if (perm == LocationPermission.denied || perm == LocationPermission.unableToDetermine) throw const LocationFailure(LocationProblem.denied);
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)));
      return LatLng(p.latitude, p.longitude);
    } on LocationFailure {
      rethrow;
    } on Exception catch (e) {
      throw LocationFailure(e.toString().contains('TimeoutException') ? LocationProblem.timeout : LocationProblem.unavailable);
    }
  }
}

/// Keeps the Address field and the map position consistent.
///  - Choosing a location ([begin]) starts a new lookup ticket and clears the "edited" mark: the address from the map replaces the text.
///  - Typing in the address field ([userEdited]) marks it edited, so a lookup still on its way cannot overwrite what the person just typed.
///  - A response is only [accept]ed if it belongs to the newest ticket (an older pin's slow answer is dropped) and nobody edited meanwhile.
class AddressSync {
  int _ticket = 0; bool _edited = false;
  int begin() { _edited = false; return ++_ticket; }
  void userEdited() => _edited = true;
  bool accept(int ticket) => ticket == _ticket && !_edited;
  int get latest => _ticket;
}

String geoErrorMessage(Object e) {
  if (e is LocationFailure) return e.message;
  final f = ApiFailure.from(e);
  return f.kind == FailureKind.network ? 'No connection to the server, so the address could not be looked up. Enter it by hand.' : f.message;
}
