import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../data/auth_repository.dart';
import '../../data/capabilities.dart';
import '../../data/geo_service.dart';
import '../../data/validators.dart';
import '../../data/password_policy.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../../widgets/shop_map.dart';
import '../shell/app_shell.dart' show roleLabel;
import 'user_detail_screen.dart';
import 'users_screen.dart';

const allRoutes = 'ALL';   // a form value only; the API takes routeMode "ALL", never a made-up route id

final routeLookupProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) => ref.watch(apiProvider).list('/lookups/routes'));
final vehicleLookupProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) => ref.watch(apiProvider).list('/lookups/vehicles'));

const _hints = {
  'ADMIN': 'Full control of the agency, including approvals and users.',
  'OFFICE_STAFF': 'Manages the catalogue and customers; proposes changes for approval.',
  'SALESMAN': 'Works a route from a vehicle.',
  'CUSTOMER': 'A shop that buys from the agency.',
};

final _moneyRe = RegExp(r'^\d+(\.\d{1,2})?$');

/// Create and edit a user. One screen for both, as on the web.
class UserFormScreen extends ConsumerStatefulWidget {
  final String? id; final String? initialRole;
  const UserFormScreen({super.key, this.id, this.initialRole});
  @override ConsumerState<UserFormScreen> createState() => _UserFormScreenState();
}

class _UserFormScreenState extends ConsumerState<UserFormScreen> {
  final _form = GlobalKey<FormState>();
  final _c = <String, TextEditingController>{for (final k in ['fullName', 'phone', 'email', 'password', 'shopName', 'ownerName', 'address', 'city', 'postalCode', 'gstin', 'creditLimit']) k: TextEditingController()};
  String _role = 'CUSTOMER', _routeId = '', _vehicleId = '', _lat = '', _lng = '';
  bool _loaded = false, _saving = false, _hadLocation = false;
  Capabilities _caps = Capabilities.none;   // set on every build; _save only sends what the server has said it can store
  String? _locationError;
  final _sync = AddressSync();   // keeps the Address field and the map pin consistent (see geo_service.dart)
  Map<String, dynamic>? _created;
  bool get _editing => widget.id != null;

  @override
  void initState() {
    super.initState();
    _c['password']!.text = defaultTemporaryPassword;
  }
  @override void dispose() { for (final c in _c.values) { c.dispose(); } super.dispose(); }

  /// The address for a newly chosen map position. It replaces the Address text (the person can edit it afterwards); city and PIN are only filled when still empty.
  void _applyAddress(GeoAddress a) {
    if (a.address == null) return;
    setState(() {
      _c['address']!.text = a.address!;
      if (_c['city']!.text.trim().isEmpty && a.townOrCity != null) _c['city']!.text = a.townOrCity!;
      final pin = a.postcode?.replaceAll(RegExp(r'\D'), '');
      if (_c['postalCode']!.text.trim().isEmpty && pin != null && pin.length == 6) _c['postalCode']!.text = pin;
    });
  }

  void _load(Map<String, dynamic> u) {
    if (_loaded) return;
    _loaded = true;
    _role = u['role'] as String;
    final c = (u['customer'] as Map?)?.cast<String, dynamic>(), s = (u['salesman'] as Map?)?.cast<String, dynamic>();
    _c['fullName']!.text = u['fullName'] as String; _c['phone']!.text = u['phone'] as String; _c['email']!.text = (u['email'] as String?) ?? '';
    if (c != null) {
      _c['shopName']!.text = c['shopName'] as String; _c['ownerName']!.text = c['ownerName'] as String; _c['address']!.text = c['address'] as String;
      _c['city']!.text = c['city'] as String; _c['postalCode']!.text = c['postalCode'] as String; _c['gstin']!.text = (c['gstin'] as String?) ?? ''; _c['creditLimit']!.text = '${c['creditLimit'] ?? ''}';
      _routeId = (c['routeId'] as String?) ?? '';
      if (c['latitude'] != null) { _lat = '${c['latitude']}'; _lng = '${c['longitude']}'; _hadLocation = true; }
    }
    if (s != null) { _routeId = s['routeMode'] == 'ALL' ? allRoutes : ((s['routeId'] as String?) ?? ''); _vehicleId = (s['vehicleId'] as String?) ?? ''; }
  }

  String _t(String k) => _c[k]!.text.trim();

  Map<String, dynamic> _routeBody() => _routeId == allRoutes ? (_caps.routeScope ? {'routeMode': 'ALL'} : const {}) : _routeId.isNotEmpty ? {'routeId': _routeId} : (_editing ? {'clearRoute': true} : {'routeId': null});

  Future<void> _save() async {
    final locErr = _role == 'CUSTOMER' && _caps.shopLocation ? locationError(_lat, _lng) : null;
    setState(() => _locationError = locErr);
    if (!_form.currentState!.validate() || locErr != null) return;
    setState(() => _saving = true);
    final api = ref.read(apiProvider);
    try {
      if (_editing) {
        final body = <String, dynamic>{'fullName': _t('fullName'), 'phone': _t('phone'), ..._t('email').isNotEmpty ? {'email': _t('email')} : {'clearEmail': true}};
        if (_role == 'CUSTOMER') {
          body.addAll({'shopName': _t('shopName'), 'ownerName': _t('ownerName'), 'address': _t('address'), 'city': _t('city'), 'postalCode': _t('postalCode'),
            if (_t('gstin').isNotEmpty) 'gstin': _t('gstin'), 'creditLimit': _t('creditLimit').isEmpty ? '0' : _t('creditLimit'), ..._routeId.isNotEmpty ? {'routeId': _routeId} : {'clearRoute': true}});
          if (_caps.shopLocation) { if (_lat.isNotEmpty) { body['latitude'] = double.parse(_lat); body['longitude'] = double.parse(_lng); } else if (_hadLocation) { body['clearLocation'] = true; } }
        }
        if (_role == 'SALESMAN') body.addAll({..._routeBody(), ..._vehicleId.isNotEmpty ? {'vehicleId': _vehicleId} : {'clearVehicle': true}});
        await api.patch('/users/${widget.id}', body);
      } else {
        final body = <String, dynamic>{'role': _role, 'fullName': _t('fullName'), 'phone': _t('phone'), 'email': _t('email').isEmpty ? null : _t('email'), 'password': _c['password']!.text};
        if (_role == 'CUSTOMER') {
          body.addAll({'shopName': _t('shopName'), 'ownerName': _t('ownerName'), 'address': _t('address'), 'city': _t('city'), 'postalCode': _t('postalCode'), 'gstin': _t('gstin').isEmpty ? null : _t('gstin'),
            'creditLimit': _t('creditLimit').isEmpty ? '0' : _t('creditLimit'), 'routeId': _routeId.isEmpty ? null : _routeId, if (_caps.shopLocation && _lat.isNotEmpty) ...{'latitude': double.parse(_lat), 'longitude': double.parse(_lng)}});
        }
        if (_role == 'SALESMAN') body.addAll({..._routeBody(), 'vehicleId': _vehicleId.isEmpty ? null : _vehicleId});
        final out = await api.post('/users', body) as Map<String, dynamic>;
        if (mounted) setState(() => _created = {'name': _t('fullName'), 'phone': _t('phone'), 'password': _c['password']!.text, 'id': out['id']});
      }
      ref.invalidate(usersProvider);
      if (widget.id != null) ref.invalidate(userDetailProvider(widget.id!));
      if (_editing && mounted) { notify(context, 'Changes saved.'); context.go('/users/${widget.id}'); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _saving = false); }
  }

  Widget _field(String k, String label, {String? help, TextInputType? type, String? prefix, bool required = false, String? Function(String)? check, List<TextInputFormatter>? formatters, int lines = 1, void Function(String)? onChanged}) =>
    TextFormField(controller: _c[k], keyboardType: type, inputFormatters: formatters, maxLines: lines, onChanged: onChanged, textInputAction: lines > 1 ? TextInputAction.newline : TextInputAction.next,
      decoration: deco(required ? '$label *' : label, help: help, prefix: prefix),
      validator: (v) { final s = (v ?? '').trim(); if (required && s.isEmpty) return 'Enter ${label.toLowerCase()}'; return s.isEmpty ? null : check?.call(s); });

  Widget _dropdown(String label, String value, List<(String, String)> options, String none, ValueChanged<String> onChanged, {String? help}) => DropdownButtonFormField<String>(
    key: ValueKey('$label|$value'), initialValue: options.any((o) => o.$1 == value) ? value : '', isExpanded: true, decoration: deco(label, help: help),
    items: [DropdownMenuItem(value: '', child: Text(none)), for (final (v, l) in options) DropdownMenuItem(value: v, child: Text(l, overflow: TextOverflow.ellipsis))], onChanged: (v) => onChanged(v ?? ''));

  Widget _section(String title, String sub, List<Widget> children, {int columns = 2}) => Padding(padding: const EdgeInsets.only(bottom: 22), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: InaivoType.textHeading.copyWith(fontSize: 16)), Padding(padding: const EdgeInsets.only(top: 2, bottom: 12), child: Text(sub, style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 13))),
    LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 640 ? columns : 1, w = (c.maxWidth - 16 * (cols - 1)) / cols;
      return Wrap(spacing: 16, runSpacing: 16, children: [for (final ch in children) SizedBox(width: ch is _Full ? c.maxWidth : w, child: ch is _Full ? ch.child : ch)]);
    }),
  ]));

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(authUserProvider)!;
    final allowed = [if (me.can('user:create:staff')) ...['ADMIN', 'OFFICE_STAFF', 'SALESMAN'], if (me.can('user:create:customer')) 'CUSTOMER'];
    if (!_editing && !_loaded) { _loaded = true; _role = widget.initialRole != null && allowed.contains(widget.initialRole) ? widget.initialRole! : (allowed.isEmpty ? 'CUSTOMER' : allowed.first); }
    if (!_editing && allowed.isEmpty) return const ErrorPanel(ApiFailure(FailureKind.other, 'You do not have permission to create users.'));
    if (_created != null) return _CreatedPanel(info: _created!, onAnother: () => setState(() { _created = null; _c['password']!.text = defaultTemporaryPassword; for (final k in _c.keys) { if (k != 'password') _c[k]!.clear(); } _lat = _lng = _routeId = _vehicleId = ''; }));
    if (_editing) {
      final q = ref.watch(userDetailProvider(widget.id!));
      if (q.isLoading) return const LoadingPanel(label: 'Loading user');
      if (q.hasError) return ErrorPanel(q.error!, onRetry: () => ref.invalidate(userDetailProvider(widget.id!)));
      _load(q.value!);
    }
    final capsAsync = ref.watch(capabilitiesProvider);
    _caps = capsAsync.valueOrNull ?? Capabilities.none;   // until the server answers, nothing optional is shown or sent
    final capsKnown = capsAsync.hasValue;
    final routes = ref.watch(routeLookupProvider).valueOrNull ?? const [], vehicles = ref.watch(vehicleLookupProvider).valueOrNull ?? const [];
    final routeOpts = [for (final r in routes) (r['id'] as String, r['name'] as String)];
    final vehicleOpts = [for (final v in vehicles) (v['id'] as String, '${v['name']}${v['detail'] != null ? ' · ${v['detail']}' : ''}')];
    final salesmanRoutes = [if (_caps.routeScope) (allRoutes, 'All Routes (every active route, including new ones)'), ...routeOpts];
    final name = _t('fullName');
    return PageScaffold(refreshable: false, 
      title: _editing ? 'Edit ${name.isEmpty ? 'user' : name}' : 'Create user',
      subtitle: _editing ? '${roleLabel(_role)}. A role cannot be changed once the account exists.' : null,
      child: SectionCard(child: Form(key: _form, autovalidateMode: AutovalidateMode.onUserInteraction, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!_editing) _section('Role', _hints[_role]!, [_Full(Wrap(spacing: 8, runSpacing: 8, children: [for (final r in allowed) ChoiceChip(label: Text(roleLabel(r)), selected: _role == r, onSelected: (_) => setState(() { _role = r; _locationError = null; }))]))]),
        _section(_role == 'CUSTOMER' ? 'Contact person' : 'Account', 'The phone number is what they sign in with.', [
          _field('fullName', 'Full name', required: true, onChanged: (_) => setState(() {})),
          _field('phone', 'Phone number', required: true, type: TextInputType.phone, formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)], help: '10 digits. This is the sign-in.', check: Rules.phone),
          _field('email', 'Email', help: 'Optional.', type: TextInputType.emailAddress, check: Rules.optionalEmail),
          if (!_editing) _field('password', 'Temporary password', required: true, help: 'The standard temporary password. They must change it at first sign-in; you can type another.', check: validateNewPassword),
          if (!_editing) _Full(Align(alignment: Alignment.centerLeft, child: Wrap(children: [TextButton.icon(onPressed: () => setState(() => _c['password']!.text = defaultTemporaryPassword), icon: const Icon(Icons.refresh), label: const Text('Use standard password')), TextButton.icon(onPressed: () => setState(() => _c['password']!.text = generatePassword()), icon: const Icon(Icons.casino_outlined), label: const Text('Generate a random one'))]))),
        ]),
        if (_role == 'CUSTOMER') ...[
          _section('Shop', 'Where the agency delivers.', [
            _field('shopName', 'Shop name', required: true), _field('ownerName', "Owner name", required: true),
            _Full(_field('address', 'Address', required: true, lines: 2, help: 'Filled from the map when you pick a location; you can edit it.', onChanged: (_) => _sync.userEdited())),
            _field('city', 'City', required: true, onChanged: (_) => setState(() {})), _field('postalCode', 'PIN code', required: true, type: TextInputType.number, formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)], check: Rules.pin, onChanged: (_) => setState(() {})),
            _field('gstin', 'GSTIN', help: 'Optional. Leave empty if not supplied.', formatters: [UpperCaseFormatter()], check: Rules.optionalGstin),
            _field('creditLimit', 'Credit limit', prefix: '₹ ', type: const TextInputType.numberWithOptions(decimal: true), help: 'Optional. Leave empty for no credit.', check: (s) => _moneyRe.hasMatch(s) ? null : 'Enter an amount such as 25000'),
            _dropdown('Route', _routeId, routeOpts, 'No route yet', (v) => setState(() => _routeId = v)),
          ]),
          if (_caps.shopLocation) _section('Shop location (optional)', 'Mark the shop on the map so deliveries and routes can use it later. Tap Use current location (your device location is only requested when you tap it), tap the map, or drag the pin; the address above is filled in for you.', [
            _Full(ShopLocationPicker(latitude: _lat, longitude: _lng, geo: ApiGeoLookup(ref.read(apiProvider)), sync: _sync, onAddress: _applyAddress, addressHint: [_t('address'), _t('city'), _t('postalCode')].where((e) => e.isNotEmpty).join(', '),
              onChanged: (la, lo) => setState(() { _lat = la; _lng = lo; _locationError = null; }))),
            if (_locationError != null) _Full(Text(_locationError!, style: const TextStyle(color: InaivoColors.brick))),
          ]),
          if (capsKnown && !_caps.shopLocation) _section('Shop location', 'Optional map pin.', [const _Full(Text('Shop map locations are not available on this server yet. They will appear here once the server is updated.', style: TextStyle(color: InaivoColors.inkMuted)))]),
        ],
        if (_role == 'SALESMAN') _section('Assignments', 'Optional now; you can change them any time. A vehicle can have one salesman at a time.', [
          _dropdown('Route', _routeId, salesmanRoutes, 'No route yet', (v) => setState(() => _routeId = v),
            help: (capsKnown && !_caps.routeScope && _routeId.isEmpty) ? 'Pick a specific route. "All Routes" is not available on this server yet.' : _routeId == allRoutes ? 'Can work every active route, including routes added later.' : _routeId.isNotEmpty ? 'Limited to this route only.' : 'Nothing assigned: this salesman cannot work any route yet.'),
          _dropdown('Vehicle', _vehicleId, vehicleOpts, 'No vehicle yet', (v) => setState(() => _vehicleId = v)),
        ]),
        if (_role == 'ADMIN' && !_editing) Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 20), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.amberTint, borderRadius: BorderRadius.circular(8)),
          child: const Text('An administrator can approve products and prices, create and deactivate users and change the agency profile. Create one only for someone you fully trust.', style: TextStyle(color: InaivoColors.amber))),
        const Divider(),
        const SizedBox(height: 12),
        Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 10, children: [
          OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(110, 48)), onPressed: _saving ? null : () => context.go(_editing ? '/users/${widget.id}' : '/users'), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(160, 48)), onPressed: _saving ? null : _save,
            child: _saving ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : Text(_editing ? 'Save changes' : 'Create ${roleLabel(_role).toLowerCase()}')),
        ]),
      ]))),
    );
  }
}

/// Marks a child that should span the whole row of a [_section].
class _Full extends StatelessWidget { final Widget child; const _Full(this.child); @override Widget build(BuildContext context) => child; }

class UpperCaseFormatter extends TextInputFormatter {
  @override TextEditingValue formatEditUpdate(TextEditingValue o, TextEditingValue n) => n.copyWith(text: n.text.toUpperCase());
}

class _CreatedPanel extends StatelessWidget {
  final Map<String, dynamic> info; final VoidCallback onAnother;
  const _CreatedPanel({required this.info, required this.onAnother});
  @override
  Widget build(BuildContext context) => PageScaffold(refreshable: false, title: 'Account created', subtitle: '${info['name']} can now sign in.', child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(8)),
      child: const Text('Share these sign-in details securely. The password is shown only now and is never stored in readable form. They must change it the first time they sign in.', style: TextStyle(color: InaivoColors.forest))),
    const SizedBox(height: 16),
    FactList([('Sign in with', txt(info['phone'])), ('Temporary password', Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
      SelectableText('${info['password']}', style: const TextStyle(fontSize: 17, fontFamily: 'monospace', letterSpacing: .8)),
      OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)), onPressed: () async { await Clipboard.setData(ClipboardData(text: '${info['password']}')); if (context.mounted) notify(context, 'Copied.'); }, icon: const Icon(Icons.copy), label: const Text('Copy'))]))]),
    const SizedBox(height: 16),
    Wrap(spacing: 10, runSpacing: 10, children: [OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(140, 48)), onPressed: onAnother, child: const Text('Create another')),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(140, 48)), onPressed: () => context.go('/users/${info['id']}'), child: const Text('View account'))]),
  ]))));
}
