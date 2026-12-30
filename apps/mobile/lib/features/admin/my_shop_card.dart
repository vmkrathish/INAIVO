import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/live_providers.dart';
import '../../data/api_client.dart';
import '../../data/api_failure.dart';
import '../../data/validators.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

/// A customer's OWN shop details: GET/PATCH /customers/me. Only the fields that changed are sent, so the address and the map coordinates are
/// independent: editing one never rewrites the other. GST is optional; when it is saved it is printed on that shop's invoices.
/// Phone and email are the sign-in details and are changed in the personal-details card above (they need the current password).
class MyShopCard extends ConsumerStatefulWidget {
  const MyShopCard({super.key});
  @override ConsumerState<MyShopCard> createState() => _MyShopCardState();
}

class _MyShopCardState extends ConsumerState<MyShopCard> with PullRefresh {
  @override
  Future<void> onPullRefresh() async {
    if (_dirty) return;   // typing that is not saved yet is never thrown away
    final j = await ref.read(apiProvider).map('/customers/me');
    if (mounted && !_dirty) setState(() { _fill(j); _loading = false; _loadError = null; });
  }

  final _form = GlobalKey<FormState>();
  static const _fields = ['shopName', 'ownerName', 'address', 'city', 'postalCode', 'state', 'gstin', 'latitude', 'longitude'];
  final Map<String, TextEditingController> _c = {for (final f in _fields) f: TextEditingController()};
  Json _saved = {}; bool _loading = true, _busy = false; String? _loadError, _error;

  @override void initState() { super.initState(); _load(); }
  @override void dispose() { for (final c in _c.values) { c.dispose(); } super.dispose(); }

  void _fill(Json j) {
    _saved = j;
    for (final f in _fields) { _c[f]!.text = j[f] == null ? '' : '${j[f]}'; }
  }

  Future<void> _load() async {
    setState(() { _loading = true; _loadError = null; });
    try { final j = await ref.read(apiProvider).map('/customers/me'); if (!mounted) return; setState(() { _fill(j); _loading = false; }); }
    catch (e) { if (mounted) setState(() { _loading = false; _loadError = failureText(e); }); }
  }

  String _was(String f) => _saved[f] == null ? '' : '${_saved[f]}';
  bool _changed(String f) => f == 'gstin' ? _c[f]!.text.trim().toUpperCase() != _was(f).toUpperCase() : _c[f]!.text.trim() != _was(f).trim();
  bool get _dirty => _fields.any(_changed);

  /// The request body: changed fields only. Coordinates always travel as a pair (the server refuses one without the other).
  Map<String, Object?> get _patch {
    final b = <String, Object?>{};
    for (final f in ['shopName', 'ownerName', 'address', 'city', 'postalCode', 'state']) { if (_changed(f)) b[f] = _c[f]!.text.trim(); }
    if (_changed('gstin')) { final g = _c['gstin']!.text.trim().toUpperCase(); if (g.isEmpty) { b['clearGstin'] = true; } else { b['gstin'] = g; } }
    if (_changed('latitude') || _changed('longitude')) {
      final la = _c['latitude']!.text.trim(), lo = _c['longitude']!.text.trim();
      if (la.isEmpty && lo.isEmpty) { b['clearLocation'] = true; } else { b['latitude'] = la; b['longitude'] = lo; }
    }
    return b;
  }

  static String? _coord(String? v, double lim, String what) {
    if (v == null || v.trim().isEmpty) return null;
    final d = double.tryParse(v.trim());
    return d == null || d.abs() > lim ? 'Enter $what between -${lim.toInt()} and ${lim.toInt()}' : null;
  }
  String? _pair(String other) => _c[other]!.text.trim().isNotEmpty && (other == 'latitude' ? _c['longitude']! : _c['latitude']!).text.trim().isEmpty ? 'Enter both latitude and longitude, or leave both empty' : null;

  Future<void> _save() async {
    setState(() => _error = null);
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final res = await ref.read(apiProvider).patch('/customers/me', _patch);
      if (!mounted) return;
      setState(() { _fill(Map<String, dynamic>.from(res as Map)); _busy = false; });
      notify(context, 'Your shop details were saved.');
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = ApiFailure.from(e).message; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SectionCard(title: 'Shop details', child: LoadingPanel(label: 'Loading your shop'));
    if (_loadError != null) return SectionCard(title: 'Shop details', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(_loadError!, style: const TextStyle(color: InaivoColors.brick)), const SizedBox(height: 12), OutlinedButton(onPressed: _load, child: const Text('Retry'))]));
    Widget gap() => const SizedBox(height: 14);
    TextFormField f(String key, String label, {String? help, String? Function(String?)? v, TextInputType? kb, int? max, TextCapitalization cap = TextCapitalization.none, List<TextInputFormatter>? fmt}) =>
        TextFormField(key: Key('shop-$key'), controller: _c[key], keyboardType: kb, maxLength: max, textCapitalization: cap, inputFormatters: fmt, onChanged: (_) => setState(() {}), validator: v, decoration: deco(label, help: help).copyWith(counterText: ''));
    final signed = RegExp(r'[0-9.\-]');
    return SectionCard(title: 'Shop details', subtitle: 'Shop ${s(_saved['customerCode'], '')}${_saved['routeName'] != null ? ' · Route ${_saved['routeName']}' : ''}. Phone and email are changed under My profile.',
      child: Form(key: _form, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        f('shopName', 'Shop name *', v: (x) => Rules.required(x, 'Enter the shop name'), cap: TextCapitalization.words), gap(),
        f('ownerName', 'Owner name *', v: (x) => Rules.required(x, 'Enter the owner name'), cap: TextCapitalization.words), gap(),
        f('address', 'Shop address *', v: (x) => Rules.required(x, 'Enter the shop address'), cap: TextCapitalization.sentences), gap(),
        f('city', 'City or town *', v: (x) => Rules.required(x, 'Enter the city or town'), cap: TextCapitalization.words), gap(),
        f('postalCode', 'PIN code *', kb: TextInputType.number, max: 6, v: Rules.pin, fmt: [FilteringTextInputFormatter.digitsOnly]), gap(),
        f('state', 'State *', v: (x) => Rules.required(x, 'Enter the state'), cap: TextCapitalization.words), gap(),
        f('gstin', 'GST number', help: 'Optional. When saved it is printed under “Bill to” on your invoices. Leave empty if you have none.', v: Rules.optionalGstin, max: 15, cap: TextCapitalization.characters), gap(),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: f('latitude', 'Latitude', kb: const TextInputType.numberWithOptions(decimal: true, signed: true), fmt: [FilteringTextInputFormatter.allow(signed)], v: (x) => _coord(x, 90, 'a latitude') ?? _pair('longitude'))), const SizedBox(width: 10),
          Expanded(child: f('longitude', 'Longitude', kb: const TextInputType.numberWithOptions(decimal: true, signed: true), fmt: [FilteringTextInputFormatter.allow(signed)], v: (x) => _coord(x, 180, 'a longitude') ?? _pair('latitude'))),
        ]),
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('The map position is saved separately from the address text. Changing one does not change the other.', style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
        const SizedBox(height: 16),
        FilledButton(key: const Key('shop-save'), style: FilledButton.styleFrom(minimumSize: const Size(190, 48)), onPressed: _busy || !_dirty ? null : _save, child: Text(_busy ? 'Saving…' : 'Save shop details')),
      ])));
  }
}
