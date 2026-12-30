import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

/// Delivery routes: the shops on each one, the vehicle and the delivery order. Admin manages; office staff view; a salesman sees only his own route.
class RoutesScreen extends ConsumerStatefulWidget {
  const RoutesScreen({super.key});
  @override ConsumerState<RoutesScreen> createState() => _RoutesState();
}
class _RoutesState extends ConsumerState<RoutesScreen> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    final data = await _load();
    if (mounted) setState(() { _f = SynchronousFuture(data); });
  }

  late Future<List<Json>> _f = _load();
  List<Json> _shops = const []; bool _shopsRead = false;
  Future<List<Json>> _load() async {
    final routes = await ref.read(apiProvider).list('/routes');
    // the shop names shown on each route; the counts still come from the server if this cannot be read
    try {
      final out = <Json>[];
      for (var offset = 0; offset < 1000; offset += 100) {
        final r = await ref.read(apiProvider).map('/customers', query: {'limit': '100', 'offset': '$offset'});
        out.addAll(rows(r['items']));
        if (out.length >= n(r['total'])) break;
      }
      _shops = out; _shopsRead = true;
    } catch (_) { _shops = const []; _shopsRead = false; }
    return routes;
  }
  void _reload() { final f = _load(); setState(() { _f = f; }); }

  static const _colors = [InaivoColors.forest, Color(0xFF3C5A78), Color(0xFFB45309), Color(0xFF5B4B9A), Color(0xFF8A6D1D)];

  Widget _card(Json r, Color color, bool manage, bool salesman) {
    final mine = [for (final c in _shops) if ('${c['routeId']}' == '${r['id']}') s(c['shopName'])];
    final count = salesman && _shopsRead ? mine.length : n(r['customerCount']).toInt();
    return StripCard(color: color, onTap: () async {
      await showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => RouteSheet(id: '${r['id']}', manage: manage, salesman: salesman, onEdit: () async { Navigator.pop(context); if (await showRouteForm(context, ref, route: r) == true) _reload(); }));
      _reload();
    }, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(width: 54, height: 54, decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('$count', key: Key('route-shops-${r['id']}'), style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, height: 1.1, color: color)), Text(count == 1 ? 'shop' : 'shops', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color))])),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s(r['name']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text([s(r['code'], '—'), if (r['description'] != null && '${r['description']}'.isNotEmpty) '${r['description']}'].join(' · '), style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
        ])),
        const SizedBox(width: 8),
        StatusChip(r['active'] == true ? 'Active' : 'Inactive', tone: r['active'] == true ? Tone.good : Tone.info),
      ]),
      if (mine.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Wrap(spacing: 6, runSpacing: 6, children: [
        for (final name in mine.take(8)) Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4), decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(8)), child: Text(name, style: const TextStyle(fontSize: 12.5))),
        if (mine.length > 8) Tag('+${mine.length - 8} more', color),
      ]))
      else if (count == 0) const Padding(padding: EdgeInsets.only(top: 8), child: Text('No shops on this route yet.', style: TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted))),
      const SizedBox(height: 10),
      Row(children: [
        const Icon(Icons.local_shipping_outlined, size: 16, color: InaivoColors.inkMuted), const SizedBox(width: 5),
        Expanded(child: Text('Vehicle: ${r['vehicleName'] ?? 'none'}', style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted))),
        if (n(r['stopCount']) > 0) Text('${n(r['stopCount'])} delivery ${n(r['stopCount']) == 1 ? 'stop' : 'stops'}', style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
      ]),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'route:manage'), salesman = ref.watch(authUserProvider)?.role == 'SALESMAN';
    return PageScaffold(
      title: salesman ? 'My Route' : 'Routes', subtitle: salesman ? 'Your route, its shops and the delivery order.' : 'Each route and the shops on it.',
      actions: [if (manage) FilledButton.icon(onPressed: () async { if (await showRouteForm(context, ref) == true) _reload(); }, icon: const Icon(Icons.add), label: const Text('New route'))],
      child: FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
        if (snap.hasError) return ErrorPanel(snap.error!, onRetry: _reload);
        if (!snap.hasData) return const LoadingPanel();
        final data = snap.data!;
        if (data.isEmpty) return EmptyState(title: salesman ? 'No route assigned yet' : 'No routes yet', body: salesman ? 'The agency will assign you a route.' : 'Create a route, then choose it on each shop.', icon: Icons.route_outlined);
        final loose = [for (final c in _shops) if (c['routeId'] == null) s(c['shopName'])];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (!salesman && loose.isNotEmpty) Container(key: const Key('no-route-shops'), margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.brick.withValues(alpha: .07), border: Border.all(color: InaivoColors.brick.withValues(alpha: .4)), borderRadius: BorderRadius.circular(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${loose.length} ${loose.length == 1 ? 'shop has' : 'shops have'} no route', style: const TextStyle(fontWeight: FontWeight.w800, color: InaivoColors.brick)),
              Text('${loose.take(10).join(', ')}${loose.length > 10 ? ' and ${loose.length - 10} more' : ''}', style: const TextStyle(fontSize: 12.5)),
              const Text('Open the shop in Users and choose its route.', style: TextStyle(fontSize: 12, color: InaivoColors.inkMuted)),
            ])),
          for (final (x, r) in data.indexed) Padding(padding: const EdgeInsets.only(bottom: 10), child: _card(r, _colors[x % _colors.length], manage, salesman)),
        ]);
      }));
  }
}

/// Create (route == null) or edit a route. True when saved.
Future<bool?> showRouteForm(BuildContext context, WidgetRef ref, {Json? route}) =>
    showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _RouteForm(route: route));

class _RouteForm extends ConsumerStatefulWidget {
  final Json? route;
  const _RouteForm({this.route});
  @override ConsumerState<_RouteForm> createState() => _RouteFormState();
}
class _RouteFormState extends ConsumerState<_RouteForm> {
  late final _name = TextEditingController(text: s(widget.route?['name'], '')), _code = TextEditingController(text: s(widget.route?['code'], '')), _desc = TextEditingController(text: s(widget.route?['description'], ''));
  String? _vehicle; bool _active = true, _busy = false; late final Future<List<Json>> _vehicles = ref.read(apiProvider).list('/inventory/vehicles');
  @override void initState() { super.initState(); _vehicle = widget.route?['vehicleId'] as String?; _active = widget.route?['active'] != false; }
  @override void dispose() { _name.dispose(); _code.dispose(); _desc.dispose(); super.dispose(); }
  bool get _codeOk => RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{1,29}$').hasMatch(_code.text.trim());
  bool get _ok => _name.text.trim().length >= 2 && _codeOk;
  @override
  Widget build(BuildContext context) => Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 16), child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text(widget.route == null ? 'New route' : 'Edit ${s(widget.route!['name'])}', style: InaivoType.textHeading), const SizedBox(height: 12),
    TextField(controller: _name, maxLength: 150, onChanged: (_) => setState(() {}), decoration: deco('Route name')), const SizedBox(height: 8),
    TextField(controller: _code, maxLength: 30, textCapitalization: TextCapitalization.characters, onChanged: (v) { _code.value = _code.value.copyWith(text: v.toUpperCase(), selection: TextSelection.collapsed(offset: v.length)); setState(() {}); },
      decoration: deco('Route code', help: _code.text.isNotEmpty && !_codeOk ? 'Use 2 to 30 letters, numbers, dash or underscore' : 'For example R004 or NORTH-1.')), const SizedBox(height: 8),
    TextField(controller: _desc, maxLength: 500, maxLines: 2, decoration: deco('Description', optional: true)), const SizedBox(height: 8),
    FutureBuilder<List<Json>>(future: _vehicles, builder: (c, snap) => DropdownButtonFormField<String>(initialValue: (snap.data ?? const <Json>[]).any((v) => '${v['id']}' == _vehicle) ? _vehicle : null, isExpanded: true, decoration: deco('Vehicle', optional: true),
      items: [const DropdownMenuItem<String>(value: null, child: Text('No vehicle')), for (final v in (snap.data ?? const <Json>[]).where((v) => v['active'] == true)) DropdownMenuItem(value: '${v['id']}', child: Text('${s(v['vehicleName'])} · ${s(v['registrationNumber'])}', overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _vehicle = v))),
    const SizedBox(height: 8),
    if (widget.route != null) SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Active'), subtitle: const Text('Inactive routes cannot be newly assigned.'), value: _active, onChanged: (v) => setState(() => _active = v)),
    const SizedBox(height: 8),
    FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 48)), onPressed: !_ok || _busy ? null : () async {
      setState(() => _busy = true);
      final body = {'name': _name.text.trim(), 'code': _code.text.trim(), 'description': _desc.text.trim().isEmpty ? null : _desc.text.trim(), 'vehicleId': _vehicle, 'responsibleUserId': widget.route?['responsibleUserId']};
      final ok = await runAction(context, () => widget.route == null ? ref.read(apiProvider).post('/routes', body) : ref.read(apiProvider).patch('/routes/${widget.route!['id']}', {...body, 'active': _active}), success: widget.route == null ? 'Route created.' : 'Route saved.');
      if (!context.mounted) return;
      if (ok) { Navigator.pop(context, true); } else { setState(() => _busy = false); }
    }, child: Text(_busy ? 'Saving…' : 'Save')),
  ])));
}

class _Stop { final String? id; final TextEditingController name, area; String? customerId;
  _Stop({this.id, String n = '', String a = '', this.customerId}) : name = TextEditingController(text: n), area = TextEditingController(text: a);
  void dispose() { name.dispose(); area.dispose(); } }

class RouteSheet extends ConsumerStatefulWidget {
  final String id; final bool manage, salesman; final VoidCallback onEdit;
  const RouteSheet({super.key, required this.id, required this.manage, required this.salesman, required this.onEdit});
  @override ConsumerState<RouteSheet> createState() => _RouteSheetState();
}
class _RouteSheetState extends ConsumerState<RouteSheet> {
  late Future<Json> _f = _load(); final _stops = <_Stop>[]; bool _dirty = false, _busy = false; List<Json> _customers = const [];
  Future<Json> _load() async {
    final api = ref.read(apiProvider), d = await api.map('/routes/${widget.id}');
    if (!widget.salesman) { try { _customers = await api.list('/routes/${widget.id}/customers'); } catch (_) {} }
    if (!_dirty) { for (final x in _stops) { x.dispose(); } _stops..clear()..addAll([for (final st in rows(d['stops'])) _Stop(id: '${st['id']}', n: s(st['name'], ''), a: s(st['area'], ''), customerId: st['customerId'] as String?)]); }
    return d;
  }
  @override void dispose() { for (final x in _stops) { x.dispose(); } super.dispose(); }
  void _refresh() { final f = _load(); setState(() { _f = f; }); }
  Future<void> _saveStops() async {
    setState(() => _busy = true);
    final ok = await runAction(context, () => ref.read(apiProvider).put('/routes/${widget.id}/stops', {'stops': [for (final x in _stops) {if (x.id != null) 'id': x.id, 'name': x.name.text.trim(), 'area': x.area.text.trim().isEmpty ? null : x.area.text.trim(), 'customerId': x.customerId}]}), success: 'Stops saved.');
    if (!mounted) return;
    if (ok) _dirty = false;
    final f = ok ? _load() : null;
    setState(() { _busy = false; if (f != null) _f = f; });
  }
  @override
  Widget build(BuildContext context) => Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 16), child: SizedBox(height: MediaQuery.sizeOf(context).height * .85, child: FutureBuilder<Json>(future: _f, builder: (c, snap) {
    if (snap.hasError) return ErrorPanel(snap.error!, onRetry: _refresh);
    if (!snap.hasData) return const LoadingPanel();
    final d = snap.data!, active = d['active'] == true;
    return ListView(children: [
      Row(children: [Expanded(child: Text('${s(d['name'])}${d['code'] != null ? ' · ${d['code']}' : ''}', style: InaivoType.textHeading)), if (widget.manage) TextButton.icon(onPressed: widget.onEdit, icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Edit'))]),
      Text('${d['description'] ?? 'No description'} · Vehicle: ${d['vehicleName'] ?? 'none'} · ${active ? 'Active' : 'Inactive'}', style: const TextStyle(color: InaivoColors.inkMuted)),
      if (!widget.salesman) ...[
        const SizedBox(height: 14),
        Text('Shops on this route (${_customers.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        if (_customers.isEmpty) const Text('No shops yet. Choose this route when creating or editing a shop.', style: TextStyle(color: InaivoColors.inkMuted)),
        for (final (x, c) in _customers.indexed) Container(margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.all(10), decoration: BoxDecoration(border: Border.all(color: InaivoColors.line), borderRadius: BorderRadius.circular(10)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 13, backgroundColor: const Color(0xFFE9F2E2), child: Text('${x + 1}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: InaivoColors.forest))), const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s(c['shopName']), style: const TextStyle(fontWeight: FontWeight.w700)),
              Text([s(c['address'], ''), s(c['city'], ''), s(c['postalCode'], '')].where((v) => v.isNotEmpty).toSet().join(', '), style: const TextStyle(fontSize: 12.5, color: InaivoColors.inkMuted)),
            ])),
          ])),
      ],
      const SizedBox(height: 16), const Text('Delivery order (stops)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
      const Text('A stop is one place the vehicle visits. Add them in the order the driver should go. This is optional.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      if (_stops.isEmpty) const Text('No stops yet.', style: TextStyle(color: InaivoColors.inkMuted)),
      for (var i = 0; i < _stops.length; i++) widget.manage
        ? Card(margin: const EdgeInsets.only(top: 8), child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _stops[i].name, maxLength: 150, onChanged: (_) => setState(() => _dirty = true), decoration: deco('Stop ${i + 1} name')),
            TextField(controller: _stops[i].area, maxLength: 150, onChanged: (_) => setState(() => _dirty = true), decoration: deco('Area', optional: true)), const SizedBox(height: 8),
            DropdownButtonFormField<String>(initialValue: _customers.any((x) => '${x['id']}' == _stops[i].customerId) ? _stops[i].customerId : null, isExpanded: true, decoration: deco('Customer', optional: true),
              items: [const DropdownMenuItem<String>(value: null, child: Text('Not a specific shop')), for (final x in _customers) DropdownMenuItem(value: '${x['id']}', child: Text('${s(x['shopName'])} · ${s(x['city'], '')}', overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() { _dirty = true; _stops[i].customerId = v; final cu = _customers.where((x) => '${x['id']}' == v); if (cu.isNotEmpty && _stops[i].name.text.trim().isEmpty) _stops[i].name.text = s(cu.first['shopName']); })),
            Row(children: [
              TextButton(onPressed: i == 0 ? null : () => setState(() { _dirty = true; final t = _stops.removeAt(i); _stops.insert(i - 1, t); }), child: const Text('Move up')),
              TextButton(onPressed: i == _stops.length - 1 ? null : () => setState(() { _dirty = true; final t = _stops.removeAt(i); _stops.insert(i + 1, t); }), child: const Text('Move down')),
              TextButton(onPressed: () => setState(() { _dirty = true; _stops.removeAt(i).dispose(); }), child: const Text('Remove')),
            ]),
          ])))
        : Card(margin: const EdgeInsets.only(top: 8), child: ListTile(title: Text('${i + 1}. ${_stops[i].name.text}'), subtitle: Text([if (_stops[i].area.text.isNotEmpty) _stops[i].area.text, if (rows(d['stops']).length > i && rows(d['stops'])[i]['address'] != null) s(rows(d['stops'])[i]['address'])].join(' · ')))),
      if (widget.manage) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(130, 44)), onPressed: () => setState(() { _dirty = true; _stops.add(_Stop(customerId: null)); }), icon: const Icon(Icons.add), label: const Text('Add stop')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(130, 44)), onPressed: !_dirty || _busy || _stops.any((x) => x.name.text.trim().isEmpty) ? null : _saveStops, child: Text(_busy ? 'Saving…' : 'Save stops')),
      ])),
      if (!widget.manage && !widget.salesman) const Padding(padding: EdgeInsets.only(top: 12), child: Text('Only an administrator can change routes. You can view them here.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
    ]);
  })));
}
