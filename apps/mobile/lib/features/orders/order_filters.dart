import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

/// The Orders list filters. Each key is a filter the server already has (`orderNumber`, `shop`, `dateFrom`, `dateTo`, `deliveryStatus`, `invoiceStatus`, `orderType`, `origin`, `preparationStatus`,
/// `discountStatus`); the server decides what each role may use. Dates are whole business days: the server reads them as Asia/Kolkata days, so the app sends the plain yyyy-MM-dd the person picked and
/// never converts it (only "today" in the picker is worked out in India time, so a phone set to another zone still opens on the agency's day).
typedef OrderFilterMap = Map<String, String>;

const _delivery = [('NOT_DISPATCHED', 'Not dispatched'), ('PARTIALLY_DELIVERED', 'Partly delivered'), ('DELIVERED', 'Delivered'), ('CANCELLED', 'Cancelled')];
const _invoice = [('NONE', 'No invoice'), ('DRAFT', 'Draft'), ('ISSUED', 'Issued')];
const _type = [('CUSTOMER_ORDER', 'Customer order'), ('FIELD_SALE', 'Field sale')];
const _origin = [('CUSTOMER', 'Customer'), ('OFFICE', 'Office staff'), ('SALESMAN', 'Salesman')];
const _prep = [('NOT_STARTED', 'Not started'), ('IN_PREPARATION', 'In preparation'), ('PREPARED', 'Prepared')];
const _discount = [('NONE', 'No discount'), ('PENDING_ADMIN_APPROVAL', 'Waiting for administrator'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected')];

/// Today's date in India (UTC+05:30) as a plain calendar day.
DateTime istToday() { final t = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)); return DateTime(t.year, t.month, t.day); }
String isoDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Opens the filter sheet; returns the new filter set (empty = cleared) or null when dismissed.
Future<OrderFilterMap?> showOrderFilters(BuildContext context, {required OrderFilterMap current, required bool manage, required bool rep, required bool flow}) =>
  showModalBottomSheet<OrderFilterMap>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => OrderFilterSheet(current: current, manage: manage, rep: rep, flow: flow,
      routes: manage ? ProviderScope.containerOf(context, listen: false).read(apiProvider).list('/routes') : null));

class OrderFilterSheet extends StatefulWidget {
  final OrderFilterMap current; final bool manage, rep, flow;
  final Future<List<Json>>? routes;   // staff only
  const OrderFilterSheet({super.key, required this.current, required this.manage, required this.rep, required this.flow, this.routes});
  @override State<OrderFilterSheet> createState() => _OrderFilterSheetState();
}
class _OrderFilterSheetState extends State<OrderFilterSheet> {
  late final OrderFilterMap _v = {...widget.current};
  late final _num = TextEditingController(text: _v['orderNumber']), _shop = TextEditingController(text: _v['shop']);
  @override void dispose() { _num.dispose(); _shop.dispose(); super.dispose(); }
  bool get _backwards => (_v['dateFrom'] ?? '').isNotEmpty && (_v['dateTo'] ?? '').isNotEmpty && _v['dateFrom']!.compareTo(_v['dateTo']!) > 0;
  void _put(String k, String? x) => setState(() { if (x == null || x.trim().isEmpty) { _v.remove(k); } else { _v[k] = x.trim(); } });

  Future<void> _date(String k) async {
    final today = istToday(), init = DateTime.tryParse(_v[k] ?? '') ?? today;
    final d = await showDatePicker(context: context, initialDate: init, firstDate: DateTime(today.year - 5), lastDate: DateTime(today.year + 1));
    if (d != null) _put(k, isoDay(d));
  }
  Widget _select(String k, String label, List<(String, String)> opts, {String any = 'Any'}) => Padding(padding: const EdgeInsets.only(bottom: 12), child: DropdownButtonFormField<String>(
    key: Key('f-$k'), initialValue: _v[k], isExpanded: true, decoration: deco(label), onChanged: (x) => _put(k, x),
    items: [DropdownMenuItem<String>(value: null, child: Text(any)), for (final o in opts) DropdownMenuItem<String>(value: o.$1, child: Text(o.$2))]));
  Widget _dateBtn(String k, String label) => Expanded(child: OutlinedButton(key: Key('f-$k'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), alignment: Alignment.centerLeft), onPressed: () => _date(k),
    child: Text(_v[k] == null ? '$label: any' : '$label: ${_v[k]}', overflow: TextOverflow.ellipsis)));

  @override
  Widget build(BuildContext context) {
    final staff = widget.manage;
    return Padding(padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + MediaQuery.of(context).viewInsets.bottom), child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Filter orders', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)), const SizedBox(height: 14),
      Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(key: const Key('f-orderNumber'), controller: _num, maxLength: 40, onChanged: (x) => _put('orderNumber', x), decoration: deco('Order number'))),
      if (staff || widget.rep) Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(key: const Key('f-shop'), controller: _shop, maxLength: 100, onChanged: (x) => _put('shop', x), decoration: deco('Shop'))),
      if (staff) FutureBuilder<List<Json>>(future: widget.routes, builder: (c, snap) {
        final list = (snap.data ?? const <Json>[]).where((r) => r['active'] == true).toList();
        return list.isEmpty ? const SizedBox.shrink() : _select('routeId', 'Route', [for (final r in list) ('${r['id']}', '${r['name']}')], any: 'All routes');
      }),
      Row(children: [_dateBtn('dateFrom', 'From'), const SizedBox(width: 10), _dateBtn('dateTo', 'To')]),
      if (_backwards) const Padding(padding: EdgeInsets.only(top: 6), child: Text('The start date is after the end date', key: Key('f-range-error'), style: TextStyle(color: InaivoColors.brick))),
      const SizedBox(height: 12),
      _select('deliveryStatus', 'Delivery', _delivery),
      if (staff) _select('invoiceStatus', 'Invoice', _invoice),
      if (staff) _select('orderType', 'Order type', _type),
      if (staff && widget.flow) _select('origin', 'Created by', _origin, any: 'Anyone'),
      if (staff && widget.flow) _select('preparationStatus', 'Preparation', _prep),
      if (staff && widget.flow) _select('discountStatus', 'Discount', _discount),
      Row(children: [
        Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context, <String, String>{}), child: const Text('Reset'))), const SizedBox(width: 10),
        Expanded(child: FilledButton(onPressed: _backwards ? null : () => Navigator.pop(context, {..._v}), child: const Text('Apply filters')))]),
    ])));
  }
}
