import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../data/capabilities.dart';
import '../../data/password_policy.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../../widgets/shop_map.dart';
import '../common/common.dart';
import 'customer_request_form.dart';

// ---------------------------------------------------------------- Customer requests
const _custEvents = {'CREATED': 'Request sent', 'SUBMITTED': 'Submitted', 'EDITED': 'Edited', 'RETURNED': 'Returned for correction', 'RESUBMITTED': 'Corrected and sent again', 'APPROVED': 'Approved', 'REJECTED': 'Rejected'};
const _custType = {'NEW_CUSTOMER': 'New customer', 'LOCATION_UPDATE': 'Location update'};
String _custStatus(String? v) => v == 'PENDING' ? 'Pending approval' : v == 'RETURNED' ? 'Returned for correction' : titleCase(v);

class CustomerRequestsScreen extends ConsumerStatefulWidget {
  const CustomerRequestsScreen({super.key});
  @override ConsumerState<CustomerRequestsScreen> createState() => _CustReqState();
}
class _CustReqState extends ConsumerState<CustomerRequestsScreen> {
  String? _status = 'PENDING', _type, _route, _by, _from, _to; String _search = ''; int _gen = 0;
  @override
  Widget build(BuildContext context) {
    final reviewer = canDo(ref, 'request:review'), maker = canDo(ref, 'request:customer:create'), admin = reviewer;
    final routes = ref.watch(requestRoutesProvider).valueOrNull ?? const <Json>[];
    final people = reviewer ? (ref.watch(requestSalesmenProvider).valueOrNull ?? const <Json>[]) : const <Json>[];
    final query = {'status': _status, 'requestType': _type, 'search': _search, 'routeId': _route, 'requestedBy': _by, 'dateFrom': _from, 'dateTo': _to}..removeWhere((_, v) => v == null || v == '');
    return PageScaffold(title: 'Customer requests', subtitle: admin ? 'Salesmen and office staff ask for new shops. Approving registers the customer.' : 'Register a new shop, or correct a shop\'s location. The office approvess.',
      actions: [if (maker) ...[
        FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () => context.go('/customer-requests/new'), icon: const Icon(Icons.add), label: const Text('New customer request')),
        OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: const Size(120, 44)), onPressed: () async { final ok = await showDialog<bool>(context: context, builder: (_) => const _CustomerRequestForm()); if (ok == true) setState(() => _gen++); }, icon: const Icon(Icons.pin_drop_outlined), label: const Text('Update shop location'))]],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SearchField(hint: 'Search shop, owner, phone or number', onChanged: (v) => setState(() => _search = v)), const SizedBox(height: 10),
        ChoiceRow(options: const [('PENDING', 'Pending approval'), ('RETURNED', 'Returned'), ('APPROVED', 'Approved'), ('REJECTED', 'Rejected'), (null, 'All')], value: _status, onChanged: (v) => setState(() => _status = v)), const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          SizedBox(width: 220, child: DropdownButtonFormField<String?>(initialValue: _route, isExpanded: true, decoration: deco('Route'), items: [const DropdownMenuItem<String?>(value: null, child: Text('All routes')), for (final r in routes) DropdownMenuItem<String?>(value: '${r['id']}', child: Text(s(r['name']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _route = v))),
          if (reviewer) SizedBox(width: 220, child: DropdownButtonFormField<String?>(initialValue: _by, isExpanded: true, decoration: deco('Requested by'), items: [const DropdownMenuItem<String?>(value: null, child: Text('Everyone')), for (final p in people) DropdownMenuItem<String?>(value: '${p['id']}', child: Text(s(p['fullName']), overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _by = v))),
        ]), const SizedBox(height: 8),
        DateRangeRow(from: _from, to: _to, onFrom: (v) => setState(() => _from = v), onTo: (v) => setState(() => _to = v), onClear: () => setState(() { _from = null; _to = null; })), const SizedBox(height: 14),
        PagedList(key: ValueKey('$_gen-$_status-$_route-$_by-$_from-$_to-$_search'), path: '/customer-requests', query: query, emptyTitle: 'No requests here', emptyBody: maker ? 'Start one for a new shop.' : null,
          header: (raw) => Padding(padding: const EdgeInsets.only(bottom: 12), child: ResponsiveGrid(maxColumns: 4, phoneColumns: 2, children: [
            StatTile('Pending approval', n(raw['pending']), Icons.schedule, tone: StatTone.amber), StatTile('Approved', n(raw['approved']), Icons.check_circle_outline),
            StatTile('Returned', n(raw['returned']), Icons.undo, tone: StatTone.info), StatTile('Rejected', n(raw['rejected']), Icons.cancel_outlined, tone: StatTone.danger)])),
          itemBuilder: (c, r) => RecordCard(title: s(r['requestNumber']), subtitle: '${_custType[r['requestType']] ?? ''} · ${s(r['shopName'] ?? r['customerShopName'])}', trailing: StatusChip(_custStatus(r['status'] as String?), tone: toneFor(r['status'] as String?)),
            lines: ['${s(r['requestedByName'])} · ${dateText(r['requestedAt'])}${r['routeName'] != null ? ' · ${r['routeName']}' : ''}${r['latitude'] != null ? ' · pinned' : ''}'], onTap: () => context.go('/customer-requests/${r['id']}'))),
      ]));
  }
}

final requestSalesmenProvider = FutureProvider.autoDispose<List<Json>>((ref) => ref.watch(apiProvider).list('/requests/salesmen'));
final customerRequestProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) => ref.watch(apiProvider).map('/customer-requests/$id'));

/// The request, its map and history. A reviewer (the office or the administrator) is offered Approve / Return / Reject; the server enforces the same rule.
class CustomerRequestDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const CustomerRequestDetailScreen({super.key, required this.id});
  @override ConsumerState<CustomerRequestDetailScreen> createState() => _CustReqDetailState();
}
class _CustReqDetailState extends ConsumerState<CustomerRequestDetailScreen> {
  String? _mode, _route, _error; final _pw = TextEditingController(text: defaultTemporaryPassword), _note = TextEditingController(), _reason = TextEditingController(); bool _busy = false;
  @override void dispose() { _pw.dispose(); _note.dispose(); _reason.dispose(); super.dispose(); }
  Future<void> _go(Json r, String kind) async {
    final isNew = r['requestType'] == 'NEW_CUSTOMER';
    if (kind == 'approve' && isNew && (_route == null || _pw.text.length < minPasswordLength)) { setState(() => _error = 'Choose a route and set a temporary password of at least $minPasswordLength characters.'); return; }
    if (kind != 'approve' && _reason.text.trim().length < 3) { setState(() => _error = 'Give the reason (at least 3 characters). The salesman sees it.'); return; }
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiProvider).post('/customer-requests/${widget.id}/$kind', kind == 'approve' ? {if (isNew) ...{'temporaryPassword': _pw.text, if (_route != null) 'routeId': _route}, if (_note.text.trim().isNotEmpty) 'note': _note.text.trim()} : {'reason': _reason.text.trim()});
      ref.invalidate(customerRequestProvider(widget.id));
      if (mounted) { notify(context, {'approve': 'Request approved. The customer is registered.', 'reject': 'Request rejected', 'return': 'Returned for correction'}[kind]!); setState(() { _mode = null; _busy = false; _reason.clear(); }); }
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }
  @override
  Widget build(BuildContext context) => AsyncView<Json>(value: ref.watch(customerRequestProvider(widget.id)), onRetry: () => ref.invalidate(customerRequestProvider(widget.id)), builder: (r) {
    final isNew = r['requestType'] == 'NEW_CUSTOMER', st = r['status'] as String, decidable = r['decidable'] == true && canDo(ref, 'request:review'), editable = r['editable'] == true && canDo(ref, 'request:customer:create');
    final hasPin = r['latitude'] != null && r['longitude'] != null && locationError('${r['latitude']}', '${r['longitude']}') == null;
    final facts = <(String, Widget)>[('Type', txt(_custType[r['requestType']])), ('Requested by', txt('${s(r['requestedByName'])}${r['requestedByRole'] != null ? ' (${titleCase(r['requestedByRole'] as String?)})' : ''}')), ('Requested', txt(dateText(r['requestedAt'], time: true))),
      if (isNew) ...[('Shop', txt(r['shopName'])), ('Owner', txt(r['ownerName'])), ('Phone', txt(r['phone'])), ('Alternate phone', txt(r['altPhone'])),
        ('Address', txt([r['address'], r['city'], r['district'], r['state'], r['postalCode']].where((e) => e != null && '$e'.isNotEmpty).join(', '))), ('Route', txt(r['routeName'])), ('GSTIN', txt(r['gstin']))]
      else ...[('Shop', txt(r['customerShopName'])), ('Current location', txt(r['currentLatitude'] != null ? '${r['currentLatitude']}, ${r['currentLongitude']}' : 'Not recorded'))],
      ('Location', txt(hasPin ? '${r['latitude']}, ${r['longitude']}' : 'Not set')), ('Note', txt(r['notes']))];
    return PageScaffold(title: s(r['requestNumber']), subtitle: s(r['shopName'] ?? r['customerShopName'], 'Customer request'), actions: [TextButton.icon(onPressed: () => context.go('/customer-requests'), icon: const Icon(Icons.arrow_back), label: const Text('Requests'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (st == 'PENDING' && !decidable) const InfoBanner(margin: EdgeInsets.only(bottom: 12), text: 'Waiting for the office to approve, return or reject it.', tone: Tone.wait),
        if (st == 'RETURNED') InfoBanner(margin: const EdgeInsets.only(bottom: 12), text: 'Returned for correction${r['reviewedByName'] != null ? ' by ${r['reviewedByName']}' : ''}. ${s(r['reviewNote'], '')}', tone: Tone.wait),
        if (st == 'REJECTED') InfoBanner(margin: const EdgeInsets.only(bottom: 12), text: 'Rejected${r['reviewedByName'] != null ? ' by ${r['reviewedByName']}' : ''}. ${s(r['reviewNote'], '')} No customer was created.', tone: Tone.bad),
        if (st == 'APPROVED') InfoBanner(margin: const EdgeInsets.only(bottom: 12), text: 'Approved by ${s(r['reviewedByName'], 'the office')}. The customer is registered.', tone: Tone.good),
        SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          StatusChip(_custStatus(st), tone: toneFor(st)), const SizedBox(height: 10), FactList(facts), const SizedBox(height: 10),
          ActionRow([if (editable) actionButton(st == 'RETURNED' ? 'Correct and resend' : 'Edit request', () => context.go('/customer-requests/${widget.id}/edit'), icon: Icons.edit_outlined, primary: st == 'RETURNED'),
            if (decidable && _mode == null) ...[actionButton('Approve', () => setState(() { _mode = 'approve'; _error = null; }), icon: Icons.check, primary: true), if (ref.watch(capabilitiesProvider).valueOrNull?.customerRequestDetails == true) actionButton('Return for correction', () => setState(() { _mode = 'return'; _error = null; }), icon: Icons.undo),
              actionButton('Reject', () => setState(() { _mode = 'reject'; _error = null; }), icon: Icons.close, danger: true)]]),
          if (decidable && _mode != null) ...[const Divider(height: 24),
            if (_mode == 'approve') ...[
              if (isNew) ...[ref.watch(requestRoutesProvider).when(data: (routes) => DropdownButtonFormField<String>(initialValue: routes.any((x) => '${x['id']}' == _route) ? _route : (routes.any((x) => '${x['id']}' == '${r['routeId']}') ? '${r['routeId']}' : null), isExpanded: true, decoration: deco('Route'),
                  items: [for (final x in routes) DropdownMenuItem(value: '${x['id']}', child: Text(s(x['name'])))], onChanged: (v) => setState(() => _route = v)), loading: () => const LinearProgressIndicator(), error: (e, _) => Text(failureText(e))), const SizedBox(height: 8),
                TextField(controller: _pw, decoration: deco('Temporary password', help: 'Share it with the shop owner; they must change it at first sign-in.'))],
              const SizedBox(height: 8), TextField(controller: _note, maxLength: 300, decoration: deco('Note (optional)'))]
            else TextField(controller: _reason, maxLength: 300, maxLines: 2, decoration: deco(_mode == 'reject' ? 'Reason (shown to the requester)' : 'What needs correcting?')),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: InaivoColors.brick))),
            const SizedBox(height: 8), Row(children: [TextButton(onPressed: _busy ? null : () => setState(() { _mode = null; _error = null; }), child: const Text('Back')), const Spacer(),
              FilledButton(style: FilledButton.styleFrom(backgroundColor: _mode == 'reject' ? InaivoColors.brick : InaivoColors.forest, minimumSize: const Size(160, 46)), onPressed: _busy ? null : () => _go(r, _mode!),
                child: Text(_busy ? 'Saving…' : _mode == 'approve' ? (isNew ? 'Approve and register customer' : 'Approve and update location') : _mode == 'reject' ? 'Confirm rejection' : 'Return for correction'))])]])),
        if (hasPin) ...[const SizedBox(height: 16), SectionCard(title: 'Shop location', child: ShopLocationMap(latitude: double.parse('${r['latitude']}'), longitude: double.parse('${r['longitude']}')))],
        const SizedBox(height: 16),
        SectionCard(title: 'History', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final e in rows(r['events'])) Padding(padding: const EdgeInsets.only(bottom: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_custEvents[e['event']] ?? titleCase(e['event'] as String?), style: const TextStyle(fontWeight: FontWeight.w600)), Text('${s(e['actorName'], 'Office')} · ${dateText(e['createdAt'], time: true)}', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)), if (e['note'] != null) Text('${e['note']}')]))])),
      ]));
  });
}


class _CustomerRequestForm extends ConsumerStatefulWidget {
  const _CustomerRequestForm();
  @override ConsumerState<_CustomerRequestForm> createState() => _CustomerRequestFormState();
}
class _CustomerRequestFormState extends ConsumerState<_CustomerRequestForm> {
  final String _type = 'LOCATION_UPDATE'; String? _customer, _error; bool _busy = false;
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
    return AlertDialog(title: const Text('Update shop location'), scrollable: true, content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('This only sends a request. The office checks it and the customer record changes only when they approve.', style: TextStyle(color: InaivoColors.inkMuted)), const SizedBox(height: 10),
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
