import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/password_policy.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';
import '../users/user_form_screen.dart' show routeLookupProvider;

// ---------------------------------------------------------------- Customer requests
const _custEvents = {'CREATED': 'Request sent', 'APPROVED': 'Approved', 'REJECTED': 'Rejected'};
const _custType = {'NEW_CUSTOMER': 'New customer', 'LOCATION_UPDATE': 'Location update'};

class CustomerRequestsScreen extends ConsumerStatefulWidget {
  const CustomerRequestsScreen({super.key});
  @override ConsumerState<CustomerRequestsScreen> createState() => _CustReqState();
}
class _CustReqState extends ConsumerState<CustomerRequestsScreen> {
  String? _status = 'PENDING', _type; String _search = ''; int _gen = 0;
  @override
  Widget build(BuildContext context) {
    final reviewer = canDo(ref, 'request:review'), maker = canDo(ref, 'request:customer:create');
    return PageScaffold(title: 'Customer requests', subtitle: reviewer ? 'Review new shops and location changes sent by salesmen' : 'Ask the office to add a shop or update its location',
      actions: [if (maker) FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () async { final ok = await showDialog<bool>(context: context, builder: (_) => const _CustomerRequestForm()); if (ok == true) setState(() => _gen++); }, icon: const Icon(Icons.add), label: const Text('New request'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(hint: 'Request number or shop', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 10),
        ChoiceRow(options: const [('PENDING', 'Pending'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected'), (null, 'All')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 8),
        ChoiceRow(options: const [(null, 'Any type'), ('NEW_CUSTOMER', 'New customer'), ('LOCATION_UPDATE', 'Location update')], value: _type, onChanged: (v) => setState(() => _type = v)), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_gen'), path: '/customer-requests', query: {'status': _status, 'requestType': _type, 'search': _search}..removeWhere((_, v) => v == null || v == ''), emptyTitle: 'No requests here',
          itemBuilder: (c, r) => RecordCard(title: s(r['requestNumber']), subtitle: '${_custType[r['requestType']] ?? ''} · ${s(r['shopName'] ?? r['customerShopName'])}', trailing: chip(r['status'] as String?),
            lines: ['${s(r['requestedByName'])} · ${dateText(r['requestedAt'])}'], onTap: () async { final changed = await showDialog<bool>(context: context, builder: (_) => _CustomerRequestDialog(id: '${r['id']}', reviewer: reviewer)); if (changed == true) setState(() => _gen++); })),
      ]));
  }
}

class _CustomerRequestDialog extends ConsumerStatefulWidget {
  final String id; final bool reviewer;
  const _CustomerRequestDialog({required this.id, required this.reviewer});
  @override ConsumerState<_CustomerRequestDialog> createState() => _CustomerRequestDialogState();
}
class _CustomerRequestDialogState extends ConsumerState<_CustomerRequestDialog> {
  late final Future<Json> _f = ref.read(apiProvider).map('/customer-requests/${widget.id}'); String? _mode, _route, _error; final _pw = TextEditingController(text: defaultTemporaryPassword), _note = TextEditingController(), _reason = TextEditingController(); bool _busy = false;
  @override void dispose() { _pw.dispose(); _note.dispose(); _reason.dispose(); super.dispose(); }
  Future<void> _go(Json r, bool approve) async {
    if (approve && r['requestType'] == 'NEW_CUSTOMER' && (_route == null || _pw.text.length < minPasswordLength)) { setState(() => _error = 'Choose a route and set a temporary password of at least $minPasswordLength characters.'); return; }
    if (!approve && _reason.text.trim().length < 3) { setState(() => _error = 'Give the salesman a reason (at least 3 characters).'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).post('/customer-requests/${widget.id}/${approve ? 'approve' : 'reject'}', approve ? {if (r['requestType'] == 'NEW_CUSTOMER') ...{'temporaryPassword': _pw.text, if (_route != null) 'routeId': _route}, if (_note.text.trim().isNotEmpty) 'note': _note.text.trim()} : {'reason': _reason.text.trim()});
      if (mounted) { notify(context, approve ? 'Request approved' : 'Request rejected'); Navigator.pop(context, true); }
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<Json>(future: _f, builder: (c, snap) {
    if (snap.hasError) return AlertDialog(content: ErrorPanel(snap.error!), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))]);
    if (!snap.hasData) return const AlertDialog(content: SizedBox(height: 120, child: LoadingPanel()));
    final r = snap.data!, isNew = r['requestType'] == 'NEW_CUSTOMER', pending = r['status'] == 'PENDING';
    final facts = <(String, Widget)>[('Type', txt(_custType[r['requestType']])), ('Requested by', txt(r['requestedByName'])), ('Requested', txt(dateText(r['requestedAt'], time: true))),
      if (isNew) ...[('Shop', txt(r['shopName'])), ('Owner', txt(r['ownerName'])), ('Phone', txt(r['phone'])), ('Address', txt([r['address'], r['city'], r['postalCode']].where((e) => e != null && '$e'.isNotEmpty).join(', '))), ('GSTIN', txt(r['gstin']))]
      else ...[('Shop', txt(r['customerShopName'])), ('Current location', txt(r['currentLatitude'] != null ? '${r['currentLatitude']}, ${r['currentLongitude']}' : 'Not recorded'))],
      if (r['latitude'] != null) ('Requested location', txt('${r['latitude']}, ${r['longitude']}')), if (r['notes'] != null) ('Note', txt(r['notes']))];
    return AlertDialog(title: Text(s(r['requestNumber'])), scrollable: true, content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      chip(r['status'] as String?), const SizedBox(height: 8), FactList(facts),
      if (r['status'] == 'REJECTED') Text('Rejected${r['reviewedByName'] != null ? ' by ${r['reviewedByName']}' : ''}. ${s(r['reviewNote'], '')}', style: const TextStyle(color: InaivoColors.brick)),
      if (r['status'] == 'APPROVED') Text('Approved by ${s(r['reviewedByName'], 'the office')}${r['reviewNote'] != null ? ': ${r['reviewNote']}' : '.'}', style: const TextStyle(color: InaivoColors.forest)),
      if (_mode == 'approve') ...[
        if (isNew) ...[const SizedBox(height: 8), ref.watch(routeLookupProvider).when(data: (routes) => DropdownButtonFormField<String>(initialValue: _route, isExpanded: true, decoration: deco('Route'), items: [for (final x in routes) DropdownMenuItem(value: '${x['id']}', child: Text(s(x['name'])))], onChanged: (v) => setState(() => _route = v)),
          loading: () => const LinearProgressIndicator(), error: (e, _) => Text(failureText(e))), const SizedBox(height: 8),
          TextField(controller: _pw, decoration: deco('Temporary password', help: 'The standard temporary password is filled in. Share it with the shop owner; they must change it at first sign-in.'))],
        const SizedBox(height: 8), TextField(controller: _note, maxLength: 300, decoration: deco('Note (optional)'))],
      if (_mode == 'reject') Padding(padding: const EdgeInsets.only(top: 8), child: TextField(controller: _reason, maxLength: 300, maxLines: 2, decoration: deco('Reason (shown to the salesman)'))),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
      const SizedBox(height: 10), Text('History', style: InaivoType.textHeading.copyWith(fontSize: 14)),
      for (final e in rows(r['events'])) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${_custEvents[e['event']] ?? titleCase(e['event'] as String?)} · ${s(e['actorName'], 'Office')} · ${dateText(e['createdAt'], time: true)}${e['note'] != null ? ' — ${e['note']}' : ''}', style: const TextStyle(fontSize: 13))),
    ])), actions: [
      if (widget.reviewer && pending && _mode == null) ...[TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')), OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: InaivoColors.brick), onPressed: () => setState(() { _mode = 'reject'; _error = null; }), child: const Text('Reject')), FilledButton(onPressed: () => setState(() { _mode = 'approve'; _error = null; }), child: const Text('Approve'))]
      else if (_mode != null) ...[TextButton(onPressed: _busy ? null : () => setState(() { _mode = null; _error = null; }), child: const Text('Back')), FilledButton(style: FilledButton.styleFrom(backgroundColor: _mode == 'reject' ? InaivoColors.brick : InaivoColors.forest), onPressed: _busy ? null : () => _go(r, _mode == 'approve'), child: Text(_busy ? 'Saving…' : _mode == 'approve' ? 'Confirm approval' : 'Confirm rejection'))]
      else TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close')),
    ]);
  });
}

class _CustomerRequestForm extends ConsumerStatefulWidget {
  const _CustomerRequestForm();
  @override ConsumerState<_CustomerRequestForm> createState() => _CustomerRequestFormState();
}
class _CustomerRequestFormState extends ConsumerState<_CustomerRequestForm> {
  String _type = 'NEW_CUSTOMER'; String? _customer, _error; bool _busy = false;
  final _c = {for (final k in ['shopName', 'ownerName', 'phone', 'address', 'city', 'postalCode', 'gstin', 'latitude', 'longitude', 'notes']) k: TextEditingController()};
  late final Future<List<Json>> _shops = ref.read(apiProvider).list('/sales/customers');
  @override void dispose() { for (final c in _c.values) { c.dispose(); } super.dispose(); }
  String _v(String k) => _c[k]!.text.trim();
  Future<void> _send() async {
    final isNew = _type == 'NEW_CUSTOMER';
    if (isNew && (_v('shopName').isEmpty || _v('ownerName').isEmpty || !RegExp(r'^[0-9]{10}$').hasMatch(_v('phone')) || _v('address').isEmpty || _v('city').isEmpty || !RegExp(r'^[0-9]{6}$').hasMatch(_v('postalCode')))) { setState(() => _error = 'Fill the shop, owner, 10-digit phone, address, city and 6-digit PIN.'); return; }
    if (!isNew && (_customer == null || _v('latitude').isEmpty || _v('longitude').isEmpty)) { setState(() => _error = 'Choose the shop and give its location.'); return; }
    setState(() { _busy = true; _error = null; });
    final body = isNew ? {'requestType': _type, 'shopName': _v('shopName'), 'ownerName': _v('ownerName'), 'phone': _v('phone'), 'address': _v('address'), 'city': _v('city'), 'postalCode': _v('postalCode'), if (_v('gstin').isNotEmpty) 'gstin': _v('gstin').toUpperCase(), if (_v('latitude').isNotEmpty && _v('longitude').isNotEmpty) ...{'latitude': _v('latitude'), 'longitude': _v('longitude')}, if (_v('notes').isNotEmpty) 'notes': _v('notes')}
        : {'requestType': _type, 'customerId': _customer, 'latitude': _v('latitude'), 'longitude': _v('longitude'), if (_v('notes').isNotEmpty) 'notes': _v('notes')};
    try { final r = await ref.read(apiProvider).post('/customer-requests', body) as Json; if (mounted) { notify(context, '${r['requestNumber']} sent for review'); Navigator.pop(context, true); } }
    catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) {
    final isNew = _type == 'NEW_CUSTOMER';
    Widget f(String k, String label, {TextInputType? kb, int? max, List<TextInputFormatter>? fmt, String? help}) => Padding(padding: const EdgeInsets.only(top: 10), child: TextField(controller: _c[k], keyboardType: kb, maxLength: max, inputFormatters: fmt, decoration: deco(label, help: help)));
    return AlertDialog(title: const Text('Customer request'), scrollable: true, content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('This only sends a request. The office checks it and the customer record changes only when they approve.', style: TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 10),
      ChoiceRow(options: const [('NEW_CUSTOMER', 'New customer'), ('LOCATION_UPDATE', 'Location update')], value: _type, onChanged: (v) => setState(() { _type = v ?? 'NEW_CUSTOMER'; _error = null; })),
      if (isNew) ...[f('shopName', 'Shop name', max: 200), f('ownerName', 'Owner name', max: 150), f('phone', 'Phone', kb: TextInputType.number, max: 10, fmt: [FilteringTextInputFormatter.digitsOnly], help: '10 digits. Becomes the sign-in number if approved.'),
        f('address', 'Address', max: 500), f('city', 'City', max: 100), f('postalCode', 'PIN code', kb: TextInputType.number, max: 6, fmt: [FilteringTextInputFormatter.digitsOnly]), f('gstin', 'GSTIN (optional)', max: 15)]
      else Padding(padding: const EdgeInsets.only(top: 10), child: FutureBuilder<List<Json>>(future: _shops, builder: (c, snap) => DropdownButtonFormField<String>(initialValue: _customer, isExpanded: true, decoration: deco('Shop', help: snap.hasError ? 'Shops could not be loaded' : null),
        items: [for (final x in snap.data ?? const <Json>[]) DropdownMenuItem(value: '${x['id']}', child: Text('${s(x['shopName'])} · ${s(x['city'], '')}', overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _customer = v)))),
      f('latitude', isNew ? 'Latitude (optional)' : 'New latitude', kb: const TextInputType.numberWithOptions(decimal: true, signed: true)), f('longitude', isNew ? 'Longitude (optional)' : 'New longitude', kb: const TextInputType.numberWithOptions(decimal: true, signed: true)),
      f('notes', 'Note for the office (optional)', max: 500),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
    ])), actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Close')), FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(140, 44)), onPressed: _busy ? null : _send, child: Text(_busy ? 'Sending…' : 'Send for review'))]);
  }
}
