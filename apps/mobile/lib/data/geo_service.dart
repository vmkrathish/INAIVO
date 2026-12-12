import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'api_client.dart';
import 'api_failure.dart';

class GeoHit {
  final String label; final double latitude, longitude; final String? address;
  const GeoHit(this.label, this.latitude, this.longitude, this.address);
}

/// Place search goes through the INAIVO server (which follows the OpenStreetMap usage policy, caches and rate-limits); the app never calls Nominatim itself.
abstract class GeoLookup {
  Future<List<GeoHit>> search(String query);
}

class ApiGeoLookup implements GeoLookup {
  final Api api;
  ApiGeoLookup(this.api);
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
  /// Horizontal accuracy (metres) of the most recent GPS fix, or null when unknown. Static so the locator can stay const and other DeviceLocator implementations need not change.
  static double? lastAccuracyMeters;
  @override
  Future<LatLng> current() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw const LocationFailure(LocationProblem.serviceDisabled);
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.deniedForever) throw const LocationFailure(LocationProblem.deniedForever);
      if (perm == LocationPermission.denied || perm == LocationPermission.unableToDetermine) throw const LocationFailure(LocationProblem.denied);
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)));
      GeolocatorDeviceLocator.lastAccuracyMeters = p.accuracy.isFinite ? p.accuracy : null;
      return LatLng(p.latitude, p.longitude);
    } on LocationFailure {
      rethrow;
    } on Exception catch (e) {
      throw LocationFailure(e.toString().contains('TimeoutException') ? LocationProblem.timeout : LocationProblem.unavailable);
    }
  }
}

String geoErrorMessage(Object e) {
  if (e is LocationFailure) return e.message;
  final f = ApiFailure.from(e);
  return f.kind == FailureKind.network ? 'No connection to the server, so the place could not be searched. Tap the map to place the pin.' : f.message;
}
