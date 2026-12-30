import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/api_client.dart';
import '../../data/geo_service.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../../widgets/shop_map.dart';
import '../common/common.dart';
import 'request_ui.dart';

/// Correct a shop's location: find the shop by typing, stand at the shop, pin it on the map and send it to the office.
class LocationUpdateScreen extends ConsumerStatefulWidget {
  final DeviceLocator locator;
  const LocationUpdateScreen({super.key, this.locator = const GeolocatorDeviceLocator()});
  @override ConsumerState<LocationUpdateScreen> createState() => _LocationUpdateState();
}

class _LocationUpdateState extends ConsumerState<LocationUpdateScreen> {
  final _search = TextEditingController(), _note = TextEditingController();
  Json? _shop; String _lat = '', _lng = '', _error = ''; bool _busy = false;
  late Future<List<Json>> _shops = ref.read(apiProvider).list('/sales/customers');
  @override void dispose() { _search.dispose(); _note.dispose(); super.dispose(); }

  Future<void> _send() async {
    if (_shop == null) { setState(() => _error = 'Choose the shop.'); return; }
    if (_lat.isEmpty || _lng.isEmpty) { setState(() => _error = 'Pin the shop on the map.'); return; }
    setState(() { _busy = true; _error = ''; });
    try {
      final r = await ref.read(apiProvider).post('/customer-requests', {'requestType': 'LOCATION_UPDATE', 'customerId': _shop!['id'], 'latitude': _lat, 'longitude': _lng,
        if (_note.text.trim().isNotEmpty) 'notes': _note.text.trim()}) as Json;
      if (mounted) { notify(context, '${r['requestNumber']} sent for review'); Navigator.pop(context, true); }
    } catch (e) { if (mounted) setState(() { _error = failureText(e); _busy = false; }); }
  }

  Widget _avatar(Json x) {
    final name = s(x['shopName'], '?').trim();
    return CircleAvatar(backgroundColor: InaivoColors.forestTint, child: Text(name.isEmpty ? '?' : name.substring(0, 1).toUpperCase(), style: const TextStyle(color: InaivoColors.forest, fontWeight: FontWeight.w800)));
  }

  String _line(Json x, List<String> keys) => [for (final k in keys) x[k]].where((v) => v != null && '$v'.isNotEmpty).join(' · ');

  Widget _picker() {
    if (_shop != null) {
      return Container(margin: const EdgeInsets.only(top: 8), decoration: BoxDecoration(color: InaivoColors.forestTint, borderRadius: BorderRadius.circular(14)),
        child: Material(type: MaterialType.transparency, child: ListTile(leading: const CircleAvatar(backgroundColor: InaivoColors.forest, child: Icon(Icons.storefront_outlined, color: Colors.white)),
          title: Text(s(_shop!['shopName']), style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(_line(_shop!, ['ownerName', 'city', 'phone'])),
          trailing: TextButton(key: const Key('change-shop'), onPressed: () => setState(() => _shop = null), child: const Text('Change')))));
    }
    return FutureBuilder<List<Json>>(future: _shops, builder: (c, snap) {
      if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() => _shops = ref.read(apiProvider).list('/sales/customers')));
      if (!snap.hasData) return const LoadingPanel();
      final q = _search.text.trim().toLowerCase();
      final found = q.isEmpty ? const <Json>[] : [for (final x in snap.data!) if ('${x['shopName']} ${x['ownerName']} ${x['city']} ${x['phone']}'.toLowerCase().contains(q)) x];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 8),
        TextField(key: const Key('shop-search'), controller: _search, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(hintText: 'Type shop name, phone or city', prefixIcon: Icon(Icons.search))),
        if (q.isEmpty) Padding(padding: const EdgeInsets.only(top: 8, left: 4), child: Text('Start typing to find the shop (${snap.data!.length} in your list).', style: const TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5))),
        if (q.isNotEmpty && found.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No shop matches.', style: TextStyle(color: InaivoColors.inkMuted))),
        if (found.isNotEmpty) ConstrainedBox(constraints: const BoxConstraints(maxHeight: 260), child: ListView.builder(shrinkWrap: true, itemCount: found.length,
          itemBuilder: (_, i) => Material(type: MaterialType.transparency, child: ListTile(key: ValueKey('shop-${found[i]['id']}'), contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: _avatar(found[i]), title: Text(s(found[i]['shopName']), style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(_line(found[i], ['city', 'phone'])),
            trailing: const Icon(Icons.chevron_right, color: InaivoColors.inkMuted),
            onTap: () { FocusManager.instance.primaryFocus?.unfocus(); setState(() { _shop = found[i]; _search.clear(); _error = ''; }); })))),
      ]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final done = (_shop != null ? 1 : 0) + (_lat.isNotEmpty ? 1 : 0);
    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F1),
      body: SoftInputs(child: SafeArea(child: Column(children: [
        Expanded(child: SingleChildScrollView(padding: const EdgeInsets.all(14), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          RequestHero(icon: Icons.pin_drop_outlined, title: 'Update shop location', detail: done == 2 ? 'Ready to send' : _shop == null ? 'Step 1: find the shop' : 'Step 2: pin the shop', done: done, total: 2,
            onClose: () => Navigator.maybePop(context)),
          const SizedBox(height: 14),
          StepCard(icon: Icons.storefront_outlined, title: 'Shop', done: _shop != null, child: _picker()),
          const SizedBox(height: 14),
          StepCard(icon: Icons.location_on_outlined, title: 'Location', subtitle: 'Stand at the shop door', done: _lat.isNotEmpty, child: Padding(padding: const EdgeInsets.only(top: 8),
            child: ShopLocationPicker(simple: true, latitude: _lat, longitude: _lng, locator: widget.locator, onChanged: (a, b) => setState(() { _lat = a; _lng = b; _error = ''; })))),
          const SizedBox(height: 14),
          StepCard(icon: Icons.sticky_note_2_outlined, title: 'Note', subtitle: 'Optional', child: Padding(padding: const EdgeInsets.only(top: 8),
            child: TextField(controller: _note, maxLength: 500, decoration: const InputDecoration(hintText: 'Anything the office should know', counterText: '')))),
          const SizedBox(height: 10),
          const Text('The shop record changes only when the office approves.', textAlign: TextAlign.center, style: TextStyle(color: InaivoColors.inkMuted, fontSize: 12.5)),
        ]))))),
        Container(width: double.infinity, decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, -3))]),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12), child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_error.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error, style: const TextStyle(color: InaivoColors.brick))),
            FilledButton.icon(key: const Key('send-location'), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
              onPressed: _busy ? null : _send, icon: const Icon(Icons.send), label: Text(_busy ? 'Sending…' : 'Send for review')),
          ])),
      ]))),
    );
  }
}
