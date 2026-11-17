import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/auth_repository.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

/// Delivery routes: who runs them, with which vehicle, and the ordered stops. Admin manages; office staff view; a salesman sees only his own route.
class RoutesScreen extends ConsumerStatefulWidget {
  const RoutesScreen({super.key});
  @override ConsumerState<RoutesScreen> createState() => _RoutesState();
}
class _RoutesState extends ConsumerState<RoutesScreen> {
  late Future<List<Json>> _f = _load();
  Future<List<Json>> _load() => ref.read(apiProvider).list('/routes');
  void _reload() { final f = _load(); setState(() { _f = f; }); }

  @override
  Widget build(BuildContext context) {
    final manage = canDo(ref, 'route:manage'), salesman = ref.watch(authUserProvider)?.role == 'SALESMAN';
    return PageScaffold(
      title: salesman ? 'My Route' : 'Routes', subtitle: salesman ? 'The route you are assigned to and its stops, in order.' : 'Delivery routes with their vehicle, salesman and ordered stops.',
      actions: [if (manage) FilledButton.icon(onPressed: () async { if (await showRouteForm(context, ref) == true) _reload(); }, icon: const Icon(Icons.add), label: const Text('New route'))],
      child: FutureBuilder<List<Json>>(future: _f, builder: (c, snap) {
        if (snap.hasError) return ErrorPanel(snap.error!, onRetry: _reload);
        if (!snap.hasData) return const LoadingPanel();
        final data = snap.data!;
        if (data.isEmpty) return EmptyState(title: salesman ? 'No route assigned yet' : 'No routes yet', body: salesman ? 'The agency will assign you a route.' : 'Create a route, then add its stops and assign a vehicle and a salesman.', icon: Icons.route_outlined);
        return Column(children: [for (final r in data) Padding(padding: const EdgeInsets.only(bottom: 10), child: RecordCard(
          title: '${s(r['code'], '—')} · ${s(r['name'])}', subtitle: r['description'] == null ? null : s(r['description']), trailing: StatusChip(r['active'] == true ? 'Active' : 'Inactive', tone: r['active'] == true ? Tone.good : Tone.info),
          lines: ['Vehicle: ${r['vehicleName'] ?? 'none'}', if (!salesman) 'Salesman: ${(r['salesmanNames'] as List?)?.isNotEmpty == true ? (r['salesmanNames'] as List).join(', ') : 'none'}',
            '${n(r['stopCount'])} ${n(r['stopCount']) == 1 ? 'stop' : 'stops'}${salesman ? '' : ' · ${n(r['customerCount'])} ${n(r['customerCount']) == 1 ? 'customer' : 'customers'}'}'],
          onTap: () async { await showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => RouteSheet(id: '${r['id']}', manage: manage, salesman: salesman, onEdit: () async { Navigator.pop(context); if (await showRouteForm(context, ref, route: r) == true) _reload(); })); _reload(); }))]);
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
  String? _vehicle, _resp; bool _active = true, _busy = false; late final Future<List<Json>> _vehicles = ref.read(apiProvider).list('/inventory/vehicles'); late final Future<List<Json>> _staff = _loadStaff();
  Future<List<Json>> _loadStaff() async {
    final api = ref.read(apiProvider), out = <Json>[];
    for (final role in ['OFFICE_STAFF', 'SALESMAN']) { out.addAll(rows((await api.map('/users', query: {'role': role, 'status': 'ACTIVE', 'limit': '200'}))['items'])); }
    return out;
  }
  @override void initState() { super.initState(); _vehicle = widget.route?['vehicleId'] as String?; _resp = widget.route?['responsibleUserId'] as String?; _active = widget.route?['active'] != false; }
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
    FutureBuilder<List<Json>>(future: _staff, builder: (c, snap) => DropdownButtonFormField<String>(initialValue: (snap.data ?? const <Json>[]).any((u) => '${u['id']}' == _resp) ? _resp : null, isExpanded: true, decoration: deco('Responsible staff member', optional: true),
      items: [const DropdownMenuItem<String>(value: null, child: Text('Nobody')), for (final u in snap.data ?? const <Json>[]) DropdownMenuItem(value: '${u['id']}', child: Text(s(u['fullName']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _resp = v))),
    if (widget.route != null) SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Active'), subtitle: const Text('Inactive routes cannot be newly assigned.'), value: _active, onChanged: (v) => setState(() => _active = v)),
    const SizedBox(height: 8),
    FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(120, 48)), onPressed: !_ok || _busy ? null : () async {
      setState(() => _busy = true);
      final body = {'name': _name.text.trim(), 'code': _code.text.trim(), 'description': _desc.text.trim().isEmpty ? null : _desc.text.trim(), 'vehicleId': _vehicle, 'responsibleUserId': _resp};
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
  late Future<Json> _f = _load(); final _stops = <_Stop>[]; bool _dirty = false, _busy = false; List<Json> _customers = const []; String? _pick; List<Json> _men = const [];
  Future<Json> _load() async {
    final api = ref.read(apiProvider), d = await api.map('/routes/${widget.id}');
    if (!widget.salesman) { try { _customers = await api.list('/routes/${widget.id}/customers'); } catch (_) {} }
    if (widget.manage) { try { _men = rows((await api.map('/users', query: {'role': 'SALESMAN', 'status': 'ACTIVE', 'limit': '200'}))['items']); } catch (_) {} }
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
    final d = snap.data!, men = rows(d['salesmen']), active = d['active'] == true;
    return ListView(children: [
      Row(children: [Expanded(child: Text('${s(d['name'])}${d['code'] != null ? ' · ${d['code']}' : ''}', style: InaivoType.textHeading)), if (widget.manage) TextButton(onPressed: widget.onEdit, child: const Text('Edit'))]),
      Text('${d['description'] ?? 'No description'} · Vehicle: ${d['vehicleName'] ?? 'none'}${widget.salesman ? '' : ' · Responsible: ${d['responsibleName'] ?? 'nobody'}'} · ${active ? 'Active' : 'Inactive'}', style: const TextStyle(color: InaivoColors.inkMuted)),
      if (!widget.salesman) ...[
        const SizedBox(height: 16), const Text('Salesman', style: TextStyle(fontWeight: FontWeight.w700)),
        if (men.isEmpty) const Text('No salesman assigned.', style: TextStyle(color: InaivoColors.inkMuted)),
        for (final m in men) ListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text(s(m['fullName'])), subtitle: m['phone'] == null ? null : Text(s(m['phone'])),
          trailing: widget.manage ? TextButton(onPressed: () async { await runAction(context, () => ref.read(apiProvider).delete('/routes/${widget.id}/salesman/${m['id']}'), success: 'Salesman removed from this route.'); _refresh(); }, child: const Text('Remove')) : null),
        if (widget.manage && active) Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: DropdownButtonFormField<String>(initialValue: _pick, isExpanded: true, decoration: deco('Assign a salesman'), items: [for (final u in _men.where((u) => !men.any((m) => '${m['id']}' == '${u['id']}'))) DropdownMenuItem(value: '${u['id']}', child: Text(s(u['fullName']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _pick = v))),
          const SizedBox(width: 8), FilledButton(onPressed: _pick == null ? null : () async { await runAction(context, () => ref.read(apiProvider).put('/routes/${widget.id}/salesman', {'salesmanId': _pick}), success: 'Salesman assigned.'); _pick = null; _refresh(); }, child: const Text('Assign')),
        ]),
        if (widget.manage) const Padding(padding: EdgeInsets.only(top: 4), child: Text('A salesman works one route at a time: assigning him here replaces his previous route (the history is kept).', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
      ],
      const SizedBox(height: 16), const Text('Stops (in delivery order)', style: TextStyle(fontWeight: FontWeight.w700)),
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
      if (widget.manage) Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
        OutlinedButton.icon(onPressed: () => setState(() { _dirty = true; _stops.add(_Stop(customerId: null)); }), icon: const Icon(Icons.add), label: const Text('Add stop')), const SizedBox(width: 8),
        FilledButton(onPressed: !_dirty || _busy || _stops.any((x) => x.name.text.trim().isEmpty) ? null : _saveStops, child: Text(_busy ? 'Saving…' : 'Save stops')),
      ])),
      if (!widget.salesman) ...[
        const SizedBox(height: 16), const Text('Customers on this route', style: TextStyle(fontWeight: FontWeight.w700)),
        if (_customers.isEmpty) const Text('No customers are assigned to this route. Set a customer’s route when creating or editing the customer.', style: TextStyle(color: InaivoColors.inkMuted)),
        for (final x in _customers) ListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text(s(x['shopName'])), subtitle: Text('${s(x['address'], '')}, ${s(x['city'], '')} ${s(x['postalCode'], '')}')),
        if (!widget.manage) const Text('Only an administrator can change routes. You can view them here.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      ],
    ]);
  })));
}
