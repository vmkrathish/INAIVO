import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/capabilities.dart';
import '../../data/geo_service.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../../widgets/shop_map.dart';
import '../common/common.dart';

/// Active routes this person may use. A salesman gets only the routes he works; inactive routes are never offered.
final requestRoutesProvider = FutureProvider.autoDispose<List<Json>>((ref) async => [for (final r in await ref.watch(apiProvider).list('/routes')) if (r['active'] != false) r]);

const _steps = ['Shop', 'Route', 'Location', 'Details', 'Review'];

/// Pure validation, shared by the screen and the tests. An empty map means the section is complete.
Map<String, String> shopFieldErrors(Map<String, String> v, {int upTo = 4}) {
  final e = <String, String>{};
  String t(String k) => (v[k] ?? '').trim();
  if (upTo >= 0) {
    if (t('shopName').isEmpty) e['shopName'] = 'Enter the shop name.';
    if (t('ownerName').isEmpty) e['ownerName'] = 'Enter the owner name.';
    if (!RegExp(r'^[0-9]{10}$').hasMatch(t('phone'))) e['phone'] = 'Enter a 10-digit phone number.';
    if (t('altPhone').isNotEmpty && !RegExp(r'^[0-9]{10}$').hasMatch(t('altPhone'))) e['altPhone'] = 'Enter 10 digits or leave it empty.';
    if (t('address').isEmpty) e['address'] = 'Enter the shop address.';
    if (t('city').isEmpty) e['city'] = 'Enter the city.';
    if (!RegExp(r'^[0-9]{6}$').hasMatch(t('postalCode'))) e['postalCode'] = 'Enter the 6-digit PIN code.';
  }
  if (upTo >= 2 && (t('latitude').isNotEmpty || t('longitude').isNotEmpty)) {
    final g = locationError(t('latitude'), t('longitude'));
    if (g != null) e['latitude'] = g;
  }
  return e;
}

/// New customer request, or the correction of a pending / returned one. Five sections and a review; nothing is sent until the last step.
class CustomerRequestFormScreen extends ConsumerStatefulWidget {
  final String? id;
  const CustomerRequestFormScreen({super.key, this.id});
  @override ConsumerState<CustomerRequestFormScreen> createState() => _FormState();
}

class _FormState extends ConsumerState<CustomerRequestFormScreen> {
  static const _keys = ['shopName', 'ownerName', 'phone', 'altPhone', 'address', 'city', 'district', 'state', 'postalCode', 'gstin', 'notes'];
  final _c = {for (final k in _keys) k: TextEditingController()};
  String _lat = '', _lng = '', _route = '', _problem = ''; int _step = 0; bool _busy = false, _loading = false; Object? _loadError; Map<String, String> _errors = {}; late final String _key = newKey();
  @override
  void initState() {
    super.initState();
    _c['state']!.text = 'Tamil Nadu';
    if (widget.id != null) _load();
  }
  @override void dispose() { for (final c in _c.values) { c.dispose(); } super.dispose(); }
  String _v(String k) => _c[k]!.text.trim();
  Map<String, String> get _values => {for (final k in _keys) k: _v(k), 'latitude': _lat, 'longitude': _lng};

  Future<void> _load() async {
    setState(() { _loading = true; _loadError = null; });
    try {
      final d = await ref.read(apiProvider).map('/customer-requests/${widget.id}');
      if (!mounted) return;
      if (d['editable'] != true) { context.go('/customer-requests/${widget.id}'); return; }
      setState(() {
        for (final k in _keys) { _c[k]!.text = s(d[k], ''); }
        _lat = s(d['latitude'], ''); _lng = s(d['longitude'], ''); _route = s(d['routeId'], ''); _loading = false;
      });
    } catch (e) { if (mounted) setState(() { _loadError = e; _loading = false; }); }
  }

  /// Sections 0 (shop) and 2 (location) carry the required fields; the rest are optional.
  bool _next() {
    final e = shopFieldErrors(_values, upTo: _step);
    setState(() => _errors = e);
    return e.isEmpty;
  }

  Future<void> _submit() async {
    final more = ref.read(capabilitiesProvider).valueOrNull?.customerRequestDetails == true;   // the extra details need migration 0059 on the server
    final e = shopFieldErrors(_values);
    if (e.isNotEmpty) { setState(() { _errors = e; _step = e.keys.any((k) => k == 'latitude') ? 2 : 0; }); return; }
    setState(() { _busy = true; _problem = ''; });
    final body = {'requestType': 'NEW_CUSTOMER', 'shopName': _v('shopName'), 'ownerName': _v('ownerName'), 'phone': _v('phone'), if (more && _v('altPhone').isNotEmpty) 'altPhone': _v('altPhone'), 'address': _v('address'), 'city': _v('city'),
      if (more && _v('district').isNotEmpty) 'district': _v('district'), if (more && _v('state').isNotEmpty) 'state': _v('state'), 'postalCode': _v('postalCode'), if (_v('gstin').isNotEmpty) 'gstin': _v('gstin').toUpperCase(),
      if (_route.isNotEmpty) 'routeId': _route, if (_lat.isNotEmpty && _lng.isNotEmpty) ...{'latitude': _lat, 'longitude': _lng}, if (_v('notes').isNotEmpty) 'notes': _v('notes')};
    try {
      final api = ref.read(apiProvider);
      final r = (widget.id != null ? await api.put('/customer-requests/${widget.id}', body) : await api.postWith('/customer-requests', body, headers: {'Idempotency-Key': _key})) as Json;
      if (mounted) { notify(context, widget.id != null ? '${r['requestNumber']} corrected and sent again' : '${r['requestNumber']} sent for approval'); context.go('/customer-requests/${r['id']}'); }
    } catch (e) { if (mounted) setState(() { _problem = failureText(e); _busy = false; }); }
  }

  Widget _field(String k, String label, {TextInputType? kb, int? max, bool digits = false, String? help, bool optional = false}) => Padding(padding: const EdgeInsets.only(top: 12), child: TextField(
    controller: _c[k], keyboardType: kb, maxLength: max, inputFormatters: [if (digits) FilteringTextInputFormatter.digitsOnly], onChanged: (_) { if (_errors.containsKey(k)) setState(() => _errors = {..._errors}..remove(k)); },
    decoration: deco(label, help: _errors[k] ?? help, optional: optional).copyWith(errorText: _errors[k])));

  @override
  Widget build(BuildContext context) {
    final title = widget.id == null ? 'New customer request' : 'Correct customer request';
    if (_loading) return PageScaffold(title: title, child: const LoadingPanel());
    if (_loadError != null) return PageScaffold(title: title, child: ErrorPanel(_loadError!, onRetry: _load));
    if (!canDo(ref, 'request:customer:create')) return PageScaffold(title: title, child: const EmptyState(title: 'Not allowed', body: 'Only salesmen send customer requests.', icon: Icons.lock_outline));
    final routes = ref.watch(requestRoutesProvider), more = ref.watch(capabilitiesProvider).valueOrNull?.customerRequestDetails == true;
    final body = switch (_step) {
      0 => SectionCard(title: 'Shop', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _field('shopName', 'Shop name', max: 200), _field('ownerName', 'Owner name', max: 150),
        _field('phone', 'Phone', kb: TextInputType.number, max: 10, digits: true, help: '10 digits. Becomes the sign-in number if approved.'), if (more) _field('altPhone', 'Alternate phone', kb: TextInputType.number, max: 10, digits: true, optional: true),
        _field('address', 'Address', max: 500), _field('city', 'City', max: 100), if (more) ...[_field('district', 'District', max: 100, optional: true), _field('state', 'State', max: 100, optional: true)],
        _field('postalCode', 'PIN code', kb: TextInputType.number, max: 6, digits: true), _field('gstin', 'GSTIN', max: 15, optional: true)])),
      1 => SectionCard(title: 'Route', child: routes.when(
        data: (list) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DropdownButtonFormField<String>(initialValue: list.any((r) => '${r['id']}' == _route) ? _route : null, isExpanded: true, decoration: deco('Route', help: 'Optional here. The office sets it on approval if it is empty.'),
            items: [for (final r in list) DropdownMenuItem(value: '${r['id']}', child: Text(s(r['name']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _route = v ?? '')),
          if (list.isEmpty) const Padding(padding: EdgeInsets.only(top: 8), child: Text('No active routes are available to you.', style: TextStyle(color: InaivoColors.inkMuted))),
          if (_route.isNotEmpty) TextButton(onPressed: () => setState(() => _route = ''), child: const Text('Clear route'))]),
        loading: () => const LoadingPanel(), error: (e, _) => ErrorPanel(e, onRetry: () => ref.invalidate(requestRoutesProvider)))),
      2 => SectionCard(title: 'Shop location', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Optional. Stand at the shop and tap "Use my location", or tap the map, drag the pin, search, or type the numbers. Clearing it saves the request without a pin.', style: TextStyle(color: InaivoColors.inkMuted)),
        const SizedBox(height: 10),
        ShopLocationPicker(latitude: _lat, longitude: _lng, geo: ApiGeoLookup(ref.read(apiProvider)), addressHint: [_v('address'), _v('city'), _v('postalCode')].where((e) => e.isNotEmpty).join(', '), onChanged: (a, b) => setState(() { _lat = a; _lng = b; _errors = {..._errors}..remove('latitude'); })),
        if (_errors['latitude'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_errors['latitude']!, style: const TextStyle(color: InaivoColors.brick)))])),
      3 => SectionCard(title: 'Details', child: _field('notes', 'Note for the office', max: 500, optional: true)),
      _ => SectionCard(title: 'Review and submit', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FactList([('Shop', txt(_v('shopName'))), ('Owner', txt(_v('ownerName'))), ('Phone', txt(_v('phone'))), ('Alternate phone', txt(_v('altPhone'))),
          ('Address', txt([_v('address'), _v('city'), _v('district'), _v('state'), _v('postalCode')].where((e) => e.isNotEmpty).join(', '))), ('GSTIN', txt(_v('gstin'))),
          ('Route', txt(routes.valueOrNull?.where((r) => '${r['id']}' == _route).map((r) => r['name']).firstOrNull)), ('Location', txt(_lat.isEmpty ? 'Not set' : '$_lat, $_lng')), ('Note', txt(_v('notes')))]),
        if (_lat.isNotEmpty && locationError(_lat, _lng) == null) Padding(padding: const EdgeInsets.only(top: 10), child: ShopLocationMap(latitude: double.parse(_lat), longitude: double.parse(_lng), height: 180)),
        const SizedBox(height: 8), const Text('Sending does not create a customer. The office approves, returns or rejects it.', style: TextStyle(color: InaivoColors.inkMuted)),
        if (_problem.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_problem, style: const TextStyle(color: InaivoColors.brick)))])),
    };
    return PageScaffold(refreshable: false, title: title, subtitle: 'Step ${_step + 1} of ${_steps.length}: ${_steps[_step]}', actions: [TextButton.icon(onPressed: () => context.go('/customer-requests'), icon: const Icon(Icons.close), label: const Text('Close'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 6, runSpacing: 6, children: [for (var i = 0; i < _steps.length; i++) ChoiceChip(label: Text('${i + 1}. ${_steps[i]}'), selected: i == _step, onSelected: (_) { if (i <= _step || _next()) setState(() => _step = i); })]),
        const SizedBox(height: 14), body, const SizedBox(height: 14),
        Row(children: [
          if (_step > 0) OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(110, 48)), onPressed: _busy ? null : () => setState(() => _step--), child: const Text('Back')),
          const Spacer(),
          if (_step < _steps.length - 1) FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(130, 48)), onPressed: () { if (_next()) setState(() => _step++); }, child: const Text('Next'))
          else FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(190, 48)), onPressed: _busy ? null : _submit, child: Text(_busy ? 'Sending…' : widget.id == null ? 'Submit for approval' : 'Send corrected request')),
        ]),
      ]));
  }
}
