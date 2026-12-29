import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/capabilities.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../../widgets/shop_check.dart';
import '../../widgets/shop_map.dart';
import '../common/common.dart';
import 'request_ui.dart';

/// Active routes this person may use. A salesman gets only the routes he works; inactive routes are never offered.
final requestRoutesProvider = FutureProvider.autoDispose<List<Json>>((ref) async => [for (final r in await ref.watch(apiProvider).list('/routes')) if (r['active'] != false) r]);

/// Pure validation, shared by the screen and the tests. Only the shop name, phone, city and PIN code are required; the rest can be filled in later.
Map<String, String> shopFieldErrors(Map<String, String> v) {
  final e = <String, String>{};
  String t(String k) => (v[k] ?? '').trim();
  if (t('shopName').isEmpty) e['shopName'] = 'Enter the shop name.';
  if (!RegExp(r'^[0-9]{10}$').hasMatch(t('phone'))) e['phone'] = 'Enter a 10-digit phone number.';
  if (t('city').isEmpty) e['city'] = 'Enter the city.';
  if (!RegExp(r'^[0-9]{6}$').hasMatch(t('postalCode'))) e['postalCode'] = 'Enter the 6-digit PIN code.';
  if (t('altPhone').isNotEmpty && !RegExp(r'^[0-9]{10}$').hasMatch(t('altPhone'))) e['altPhone'] = 'Enter 10 digits or leave it empty.';
  if (t('latitude').isNotEmpty || t('longitude').isNotEmpty) {
    final g = locationError(t('latitude'), t('longitude'));
    if (g != null) e['latitude'] = g;
  }
  return e;
}

/// New customer request, or the correction of a pending / returned one, on one page: fill in, pin the shop and send.
class CustomerRequestFormScreen extends ConsumerStatefulWidget {
  final String? id;
  const CustomerRequestFormScreen({super.key, this.id});
  @override ConsumerState<CustomerRequestFormScreen> createState() => _FormState();
}

class _FormState extends ConsumerState<CustomerRequestFormScreen> {
  static const _keys = ['shopName', 'ownerName', 'phone', 'altPhone', 'address', 'city', 'district', 'state', 'postalCode', 'gstin', 'notes'];
  final _c = {for (final k in _keys) k: TextEditingController()};
  String _lat = '', _lng = '', _route = '', _problem = ''; bool _busy = false, _loading = false; String? _usedName, _usedPhone; bool _more = false; Object? _loadError; Map<String, String> _errors = {}; late final String _key = newKey();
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
        _lat = s(d['latitude'], ''); _lng = s(d['longitude'], ''); _route = s(d['routeId'], ''); _loading = false; _more = true;
      });
    } catch (e) { if (mounted) setState(() { _loadError = e; _loading = false; }); }
  }

  /// The server keeps an owner name and an address for every shop: until they are filled in, the shop name and the city stand in.
  String get _owner => _v('ownerName').isNotEmpty ? _v('ownerName') : String.fromCharCodes(_v('shopName').runes.take(150));

  Future<void> _submit() async {
    final more = ref.read(capabilitiesProvider).valueOrNull?.customerRequestDetails == true;   // the extra details need migration 0059 on the server
    final e = shopFieldErrors(_values);
    if (_usedName == shopKey(_v('shopName'))) e['shopName'] = 'This name already exists. Add a number to it.';
    if (_usedPhone == _v('phone')) e['phone'] = 'This number is already registered.';
    setState(() => _errors = e);
    if (e.isNotEmpty) { setState(() => _problem = 'Fill the fields marked in red.'); return; }
    setState(() { _busy = true; _problem = ''; });
    final body = {'requestType': 'NEW_CUSTOMER', 'shopName': _v('shopName'), 'ownerName': _owner, 'phone': _v('phone'), if (more && _v('altPhone').isNotEmpty) 'altPhone': _v('altPhone'), 'address': _v('address').isEmpty ? _v('city') : _v('address'), 'city': _v('city'),
      if (more && _v('district').isNotEmpty) 'district': _v('district'), if (more && _v('state').isNotEmpty) 'state': _v('state'), 'postalCode': _v('postalCode'), if (_v('gstin').isNotEmpty) 'gstin': _v('gstin').toUpperCase(),
      if (_route.isNotEmpty) 'routeId': _route, if (_lat.isNotEmpty && _lng.isNotEmpty) ...{'latitude': _lat, 'longitude': _lng}, if (_v('notes').isNotEmpty) 'notes': _v('notes')};
    try {
      final api = ref.read(apiProvider);
      final r = (widget.id != null ? await api.put('/customer-requests/${widget.id}', body) : await api.postWith('/customer-requests', body, headers: {'Idempotency-Key': _key})) as Json;
      if (mounted) { notify(context, widget.id != null ? '${r['requestNumber']} corrected and sent again' : '${r['requestNumber']} sent for approval'); context.go('/customer-requests/${r['id']}'); }
    } catch (e) { if (mounted) setState(() { _problem = failureText(e); _busy = false; }); }
  }

  Widget _field(String k, String label, {TextInputType? kb, int? max, bool digits = false, String? help, bool required = false, IconData? icon}) => Padding(padding: const EdgeInsets.only(top: 12), child: TextField(
    controller: _c[k], keyboardType: kb, maxLength: max, inputFormatters: [if (digits) FilteringTextInputFormatter.digitsOnly], onChanged: (_) => setState(() => _errors = {..._errors}..remove(k)),
    decoration: InputDecoration(helperText: help, helperMaxLines: 3, errorMaxLines: 4, errorText: _errors[k], counterText: '', prefixIcon: icon == null ? null : Icon(icon),
      labelText: required ? null : label, label: required ? Text.rich(TextSpan(text: label, children: const [TextSpan(text: ' *', style: TextStyle(color: InaivoColors.brick, fontWeight: FontWeight.w800))])) : null)));

  @override
  Widget build(BuildContext context) {
    final title = widget.id == null ? 'New customer request' : 'Correct customer request';
    if (_loading) return PageScaffold(title: title, child: const LoadingPanel());
    if (_loadError != null) return PageScaffold(title: title, child: ErrorPanel(_loadError!, onRetry: _load));
    if (!canDo(ref, 'request:customer:create')) return PageScaffold(title: title, child: const EmptyState(title: 'Not allowed', body: 'Only salesmen send customer requests.', icon: Icons.lock_outline));
    final routes = ref.watch(requestRoutesProvider), more = ref.watch(capabilitiesProvider).valueOrNull?.customerRequestDetails == true;
    final filled = [_v('shopName').isNotEmpty, _v('phone').length == 10, _v('city').isNotEmpty, _v('postalCode').length == 6].where((x) => x).length;
    void close() => context.go('/customer-requests');
    return SoftInputs(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 24), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RequestHero(icon: Icons.add_business_outlined, title: title, detail: '$filled of 4 required details filled', done: filled, total: 4, onClose: close),
        const SizedBox(height: 14),
        StepCard(icon: Icons.storefront_outlined, title: 'Shop', done: filled == 4, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _field('shopName', 'Shop name', max: 200, required: true, icon: Icons.storefront_outlined),
          ShopCheckHint(shopName: _v('shopName'), requestId: widget.id, action: 'send this request', onTaken: (v) => _usedName = v,
            onUse: (v) => setState(() { _c['shopName']!.text = v; _errors = {..._errors}..remove('shopName'); })),
          _field('phone', 'Phone', kb: TextInputType.number, max: 10, digits: true, required: true, icon: Icons.phone_outlined, help: 'Becomes the sign-in number if approved.'),
          ShopCheckHint(phone: _v('phone'), requestId: widget.id, action: 'send this request', onTaken: (v) => _usedPhone = v),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 6, child: _field('city', 'City', max: 100, required: true, icon: Icons.location_city_outlined)),
            const SizedBox(width: 10),
            Expanded(flex: 5, child: _field('postalCode', 'PIN code', kb: TextInputType.number, max: 6, digits: true, required: true)),
          ]),
        ])),
        const SizedBox(height: 14),
        StepCard(icon: Icons.location_on_outlined, title: 'Shop location', subtitle: 'Optional. Stand at the shop door.', done: _lat.isNotEmpty, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 8),
          ShopLocationPicker(simple: true, latitude: _lat, longitude: _lng, onChanged: (a, b) => setState(() { _lat = a; _lng = b; _errors = {..._errors}..remove('latitude'); })),
          if (_errors['latitude'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_errors['latitude']!, style: const TextStyle(color: InaivoColors.brick))),
        ])),
        const SizedBox(height: 14),
        StepCard(icon: Icons.edit_note, title: 'More details', subtitle: 'Optional. You can add these later.', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(key: const Key('more-details'), onPressed: () => setState(() => _more = !_more),
            icon: Icon(_more ? Icons.expand_less : Icons.expand_more), label: Text(_more ? 'Hide' : 'Add owner, address, route or note'))),
          if (_more) ...[
            _field('ownerName', 'Owner name', max: 150, icon: Icons.person_outline),
            _field('address', 'Address', max: 500, icon: Icons.home_outlined),
            if (more) ...[_field('altPhone', 'Alternate phone', kb: TextInputType.number, max: 10, digits: true), _field('district', 'District', max: 100), _field('state', 'State', max: 100)],
            _field('gstin', 'GSTIN', max: 15),
            const SizedBox(height: 12),
            routes.when(
              data: (list) => DropdownButtonFormField<String>(initialValue: list.any((r) => '${r['id']}' == _route) ? _route : null, isExpanded: true, decoration: deco('Route', help: 'The office sets it on approval if it is empty.').copyWith(prefixIcon: const Icon(Icons.route_outlined)),
                items: [for (final r in list) DropdownMenuItem(value: '${r['id']}', child: Text(s(r['name']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _route = v ?? '')),
              loading: () => const LinearProgressIndicator(), error: (e, _) => ErrorPanel(e, onRetry: () => ref.invalidate(requestRoutesProvider))),
            _field('notes', 'Note for the office', max: 500, icon: Icons.sticky_note_2_outlined),
          ],
        ])),
        const SizedBox(height: 16),
        if (_problem.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_problem, textAlign: TextAlign.center, style: const TextStyle(color: InaivoColors.brick))),
        FilledButton.icon(key: const Key('send-request'), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          onPressed: _busy ? null : _submit, icon: const Icon(Icons.send), label: Text(_busy ? 'Sending…' : widget.id == null ? 'Send for approval' : 'Send corrected request')),
        const SizedBox(height: 8),
        const Text('The office approves, returns or rejects it.', textAlign: TextAlign.center, style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
      ])))));
  }
}
