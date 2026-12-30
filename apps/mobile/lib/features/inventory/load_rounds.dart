import '../../data/api_client.dart';
import '../common/common.dart';

/// One vehicle trip can be loaded more than once ("extra" loads). Each stays its own request on the server, with its own approval;
/// here they are put back together for display: same vehicle, same full date (with the year), with no unloading in between.
String _trip(Json r) => '${r['registrationNumber']}|${r['vehicleName']}|${r['loadDate']}';
String _no(Json r) => '${r['loadNumber']}';

/// Groups of loading requests (oldest first inside a group). Unloadings are never grouped.
List<List<Json>> loadTrips(List<Json> requests) {
  final sorted = [...requests]..sort((a, b) => _no(a).compareTo(_no(b)));
  final open = <String, List<Json>>{};
  final trips = <List<Json>>[];
  for (final r in sorted) {
    if (r['direction'] == 'UNLOAD') {
      if (r['status'] != 'REJECTED') open.remove(_trip(r)); // the next loading starts a new trip
      trips.add([r]);
      continue;
    }
    final trip = open[_trip(r)];
    if (trip == null) { trips.add(open[_trip(r)] = [r]); } else { trip.add(r); }
  }
  return trips;
}

/// The list rows: a trip with several loadings becomes one row carrying its `rounds`; newest first, as the server sends them.
List<Json> combineLoadRows(List<Json> requests) {
  final trips = loadTrips(requests)..sort((a, b) {
    final d = '${b.last['loadDate']}'.compareTo('${a.last['loadDate']}');
    return d != 0 ? d : _no(b.last).compareTo(_no(a.last));
  });
  return [for (final t in trips) t.length == 1 ? t.first : <String, dynamic>{...t.first, 'rounds': t}];
}

String roundName(int index) => index == 0 ? 'First load' : 'Extra load $index';

/// The full details of the approved loadings of the trip that [load] belongs to, oldest first. Just [load] when there is only one.
/// Throws when the other loadings cannot be read, so that a sheet is never printed with part of the stock missing.
Future<List<Json>> fetchTrip(Api api, Json load) async {
  if (load['direction'] == 'UNLOAD' || load['status'] != 'APPROVED') return [load];
  final raw = await api.map('/inventory/loads', query: {if (load['vehicleId'] != null) 'vehicleId': load['vehicleId'], 'limit': 200});
  final trip = loadTrips(rows(raw['items'])).where((t) => t.any((r) => '${r['id']}' == '${load['id']}')).firstOrNull;
  if (trip == null) return [load];
  final approved = [for (final r in trip) if (r['status'] == 'APPROVED') r];
  if (approved.length < 2) return [load];
  return Future.wait([for (final r in approved) '${r['id']}' == '${load['id']}' ? Future.value(load) : api.map('/inventory/loads/${r['id']}')]);
}

/// One product across all rounds.
class TripProduct {
  final String id, name; final int per; final List<int> pieces;
  TripProduct(this.id, this.name, this.per, int rounds) : pieces = List.filled(rounds, 0);
  int get total => pieces.fold(0, (a, b) => a + b);
}

List<TripProduct> tripProducts(List<Json> rounds) {
  final out = <String, TripProduct>{};
  for (var k = 0; k < rounds.length; k++) {
    for (final i in rows(rounds[k]['items'])) {
      final id = '${i['productId'] ?? i['productName']}';
      out.putIfAbsent(id, () => TripProduct(id, s(i['productName']), n(i['piecesPerCase']), rounds.length)).pieces[k] += n(i['totalPieces']);
    }
  }
  return out.values.toList()..sort((a, b) => a.name.compareTo(b.name));
}

({int cases, int loose}) tripTotal(Iterable<(int, int)> piecesAndPer) {
  var cases = 0, loose = 0;
  for (final (t, per) in piecesAndPer) { if (per > 0) { cases += t ~/ per; loose += t % per; } else { loose += t; } }
  return (cases: cases, loose: loose);
}
