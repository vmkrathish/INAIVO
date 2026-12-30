import 'package:intl/intl.dart';
import '../../data/api_client.dart';

/// Sales = what was billed. One row per day and product; money in whole paise.
class SaleRow {
  final DateTime day; final String productId, name, brand; final int perCase; int pieces, free, value;
  SaleRow(this.day, this.productId, this.name, this.brand, this.perCase, {this.pieces = 0, this.free = 0, this.value = 0});
}

class SalesData {
  final List<SaleRow> rows; final Map<DateTime, int> bills;
  const SalesData(this.rows, this.bills);
}

typedef _Map = Map<String, dynamic>;
List<_Map> _list(Object? v) => [for (final x in (v as List?) ?? const []) Map<String, dynamic>.from(x as Map)];
int _int(Object? v) => num.tryParse('${v ?? ''}')?.toInt() ?? 0;
int _paise(Object? v) => ((num.tryParse('${v ?? ''}') ?? 0) * 100).round();
String isoDate(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
DateTime _dayOf(Object? v) { final d = DateTime.parse('$v'); return DateTime(d.year, d.month, d.day); }

SalesData salesFromReport(_Map r) => SalesData(
    [for (final x in _list(r['rows'])) SaleRow(_dayOf(x['day']), '${x['productId']}', '${x['productName']}', '${x['brand'] ?? 'No brand'}', _int(x['casePieces']),
        pieces: _int(x['pieces']), free: _int(x['freePieces']), value: _paise(x['value']))],
    {for (final b in _list(r['bills'])) _dayOf(b['day']): _int(b['count'])});

const _billed = ['ISSUED', 'REVISION_PENDING', 'ACKNOWLEDGED'];
const maxBillsWithoutServerReport = 300;

/// The server's sales report; a server that does not have it yet is read bill by bill instead (same figures, slower).
Future<SalesData> loadSales(Api api, DateTime from, DateTime to, Map<String, _Map> billCache) async {
  try {
    final r = await api.map('/inventory/reports/sales', query: {'from': isoDate(from), 'to': isoDate(to)});
    if (r['rows'] is List) return salesFromReport(r);
  } catch (_) {/* read the bills */}
  return _fromBills(api, from, to, billCache);
}

Future<SalesData> _fromBills(Api api, DateTime from, DateTime to, Map<String, _Map> cache) async {
  final ids = <String>[];
  for (var offset = 0; ; offset += 200) {
    final page = await api.map('/invoices', query: {'dateFrom': isoDate(from), 'dateTo': isoDate(to), 'limit': 200, if (offset > 0) 'offset': offset});
    final items = _list(page['items']);
    ids.addAll([for (final i in items) if (_billed.contains(i['status'])) '${i['id']}']);
    if (ids.length > maxBillsWithoutServerReport) throw StateError('TOO_MANY_BILLS');
    if (items.length < 200) break;
  }
  final missing = [for (final id in ids) if (!cache.containsKey(id)) id];
  for (var at = 0; at < missing.length; at += 6) {
    await Future.wait([for (final id in missing.skip(at).take(6)) api.map('/invoices/$id').then((i) => cache[id] = i)]);
  }
  final brands = <String, String>{};
  try {
    for (var offset = 0; ; offset += 500) {
      final page = await api.list('/products', query: {'status': 'APPROVED', 'limit': 500, if (offset > 0) 'offset': offset});
      for (final p in page) { brands['${p['id']}'] = '${p['brand'] ?? 'No brand'}'; }
      if (page.length < 500) break;
    }
  } catch (_) {/* the report still works without brands */}
  return salesFromBills([for (final id in ids) cache[id]!], brands);
}

SalesData salesFromBills(List<_Map> invoices, Map<String, String> brands) {
  final rows = <String, SaleRow>{};
  final bills = <DateTime, int>{};
  for (final inv in invoices) {
    final made = DateTime.parse('${inv['issuedAt'] ?? inv['invoiceDate'] ?? inv['createdAt']}').toUtc().add(const Duration(hours: 5, minutes: 30));
    final day = DateTime(made.year, made.month, made.day);
    bills[day] = (bills[day] ?? 0) + 1;
    final lines = _list(inv['lines']);
    final net = [for (final l in lines) l['lineType'] == 'COMPLEMENTARY' ? 0 : _paise(l['lineTotal']) - _paise(l['discountShare'])];
    // paise lost to bill rounding go to the largest line, so the products always add up to the bills
    var largest = -1;
    for (var i = 0; i < lines.length; i++) { if (lines[i]['lineType'] != 'COMPLEMENTARY' && (largest < 0 || net[i] > net[largest])) largest = i; }
    if (largest >= 0) net[largest] += _paise(inv['grandTotal']) - net.fold<int>(0, (a, b) => a + b);
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i], id = '${l['productId']}';
      final row = rows.putIfAbsent('${isoDate(day)}|$id', () => SaleRow(day, id, '${l['productName']}', brands[id] ?? 'No brand', _int(l['piecesPerCase'])));
      if (l['lineType'] == 'COMPLEMENTARY') { row.free += _int(l['quantityPieces']); } else { row.pieces += _int(l['quantityPieces']); row.value += net[i]; }
    }
  }
  return SalesData(rows.values.toList()..sort((a, b) => a.day.compareTo(b.day)), bills);
}

enum Period { day, week, month }

class Bucket {
  final DateTime start, end; final String label;
  const Bucket(this.start, this.end, this.label);
  bool has(DateTime d) => !d.isBefore(start) && !d.isAfter(end);
}

/// The columns of the graph, oldest first, ending with the one that holds [anchor]: 14 days, 8 weeks (Monday to Sunday) or 6 months.
List<Bucket> buckets(Period p, DateTime anchor) {
  final a = DateTime(anchor.year, anchor.month, anchor.day);
  switch (p) {
    case Period.day:
      return [for (var i = 13; i >= 0; i--) DateTime(a.year, a.month, a.day - i)].map((d) => Bucket(d, d, DateFormat('d MMM').format(d))).toList();
    case Period.week:
      final monday = DateTime(a.year, a.month, a.day - (a.weekday - 1));
      return [for (var i = 7; i >= 0; i--) DateTime(monday.year, monday.month, monday.day - 7 * i)].map((d) => Bucket(d, DateTime(d.year, d.month, d.day + 6), DateFormat('d MMM').format(d))).toList();
    case Period.month:
      return [for (var i = 5; i >= 0; i--) DateTime(a.year, a.month - i)].map((d) => Bucket(d, DateTime(d.year, d.month + 1, 0), DateFormat('MMM yy').format(d))).toList();
  }
}

class ProductSales {
  final String id, name, brand; final int perCase; int pieces = 0, free = 0, value = 0;
  ProductSales(this.id, this.name, this.brand, this.perCase);
  double get cases => perCase > 0 ? pieces / perCase : pieces.toDouble();
}

/// Totals per product, best seller (by value) first.
List<ProductSales> byProduct(Iterable<SaleRow> rows) {
  final m = <String, ProductSales>{};
  for (final r in rows) {
    final p = m.putIfAbsent(r.productId, () => ProductSales(r.productId, r.name, r.brand, r.perCase));
    p.pieces += r.pieces; p.free += r.free; p.value += r.value;
  }
  return m.values.toList()..sort((a, b) => a.value != b.value ? b.value.compareTo(a.value) : a.name.compareTo(b.name));
}
