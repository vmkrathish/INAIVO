import '../../data/api_client.dart';
import '../common/common.dart';

/// One product of one vehicle on one day, all in pieces.
class DayRow {
  final String id, name; final int per; final double? casePrice;
  int current = 0, after = 0, loaded = 0, returned = 0, delivered = 0, added = 0, removed = 0;
  DayRow(this.id, this.name, this.per, this.casePrice);
  int get left => current - after;                       // on the vehicle at the end of that day, by the records
  int get opening => left - loaded - added + returned + delivered + removed;
  int get taken => opening + loaded + added;
  int get wentOut => taken - returned;                   // did not come back to the godown: the salesman answers for it
  int get notRecorded => left;                           // went out, but no delivery or correction is recorded for it
  double? value(int pieces) => casePrice == null ? null : casePrice! * pieces / (per > 0 ? per : 1);
}

class VehicleDay {
  final List<DayRow> rows; final double? collected; final int pendingUnloads;
  VehicleDay(this.rows, this.collected, this.pendingUnloads);
  double value(int Function(DayRow r) pick) => rows.fold(0, (a, r) => a + (r.value(pick(r)) ?? 0));
  bool get unpriced => rows.any((r) => r.casePrice == null && r.wentOut > 0);
  /// Totals in cases and loose pieces (each product keeps its own case size).
  (int, int) cases(int Function(DayRow r) pick) {
    var c = 0, l = 0;
    for (final r in rows) { final p = pick(r); if (r.per > 0) { c += p ~/ r.per; l += p % r.per; } else { l += p; } }
    return (c, l);
  }
}

String isoDay(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime indiaToday() { final d = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)); return DateTime(d.year, d.month, d.day); }

/// The approved retailer price per case (MRP per case when none is set). Empty for people who may not see prices.
Future<Map<String, (int, double?)>> casePrices(Api api) async {
  try {
    final list = await api.list('/products', query: {'status': 'ALL', 'limit': 500});
    return {for (final p in list) '${p['id']}': (n(p['piecesPerCase']), double.tryParse('${p['retailerCasePrice'] ?? p['caseMrp'] ?? ''}'))};
  } catch (_) {
    return const {};
  }
}

/// Builds the day from the vehicle's stock ledger: what is on it now, minus everything that moved since.
Future<VehicleDay> loadVehicleDay(Api api, Json vehicle, DateTime day, {bool money = true}) async {
  final id = '${vehicle['id']}';
  final start = DateTime.utc(day.year, day.month, day.day).subtract(const Duration(hours: 5, minutes: 30)), end = start.add(const Duration(days: 1));
  final prices = await casePrices(api);
  final out = <String, DayRow>{};
  DayRow row(Object? pid, Object? name, Object? per) {
    final key = '$pid', price = prices[key];
    return out.putIfAbsent(key, () => DayRow(key, s(name), price != null && price.$1 > 0 ? price.$1 : n(per), price?.$2));
  }
  for (final r in rows((await api.map('/inventory/vehicles/$id/stock'))['items'])) {
    row(r['productId'], r['productName'], r['piecesPerCase']).current = n(r['totalPieces']);
  }
  if (vehicle['locationId'] != null) {
    var offset = 0;
    while (true) {
      final page = await api.map('/inventory/movements', query: {'locationId': vehicle['locationId'], 'from': isoDay(day.subtract(const Duration(days: 1))), 'limit': 500, 'offset': offset});
      final items = rows(page['items']);
      for (final m in items) {
        final at = DateTime.tryParse('${m['createdAt']}')?.toUtc();
        if (at == null || at.isBefore(start)) continue;
        final x = row(m['productId'], m['productName'], m['casePieces'] ?? m['piecesPerCase']), q = n(m['quantityDeltaPieces']), type = '${m['movementType']}';
        if (!at.isBefore(end)) { x.after += q; continue; }
        if (type.startsWith('VEHICLE_LOAD')) { x.loaded += q; }
        else if (type.startsWith('VEHICLE_UNLOAD')) { x.returned -= q; }
        else if (type.startsWith('SALE')) { x.delivered -= q; }
        else if (q > 0) { x.added += q; }
        else { x.removed -= q; }
      }
      offset += items.length;
      if (items.isEmpty || offset >= n(page['total'])) break;
    }
  }
  double? collected;
  if (money) {
    try {
      final names = {for (final m in rows(vehicle['salesmen'])) '${m['name'] ?? m['fullName']}', if (vehicle['salesmanName'] != null) ...'${vehicle['salesmanName']}'.split(', ')};
      final daily = await api.map('/payments/daily', query: {'date': isoDay(day)});
      collected = rows(daily['collectors']).where((c) => names.contains('${c['name']}')).fold<double>(0, (a, c) => a + (double.tryParse('${(c['totals'] as Map)['total']}') ?? 0));
    } catch (_) {
      collected = null;
    }
  }
  var waiting = 0;
  try {
    waiting = rows((await api.map('/inventory/loads', query: {'status': 'PENDING', 'vehicleId': id, 'limit': 200}))['items']).where((l) => l['direction'] == 'UNLOAD').length;
  } catch (_) {/* the warning is only extra help */}
  final list = out.values.where((r) => r.taken != 0 || r.returned != 0 || r.delivered != 0 || r.removed != 0).toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return VehicleDay(list, collected, waiting);
}
