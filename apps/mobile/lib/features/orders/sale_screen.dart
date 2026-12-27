import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/api_client.dart';
import '../../design/tokens.g.dart';
import '../../widgets/kit.dart';
import '../common/common.dart';

class _SaleLine { final String productId, name, code, unitId, unitName; int qty; _SaleLine(this.productId, this.name, this.code, this.unitId, this.unitName, this.qty); }

/// Salesman: a direct route sale. Pick the shop, add what is on the vehicle and record it. Prices come from the server (the client can never name one) and the stock
/// leaves his OWN vehicle exactly once. The same screen as the web "Create bill" for a salesman.
class SaleScreen extends ConsumerStatefulWidget {
  const SaleScreen({super.key});
  @override ConsumerState<SaleScreen> createState() => _SaleState();
}
class _SaleState extends ConsumerState<SaleScreen> {
  final List<_SaleLine> _lines = []; String? _customer; final _notes = TextEditingController(); bool _busy = false; String _q = ''; late final String _key = newKey();
  late final Future<List<Json>> _shops = ref.read(apiProvider).list('/sales/customers');
  late Future<List<Json>> _cat = _catalogue();
  Future<List<Json>> _catalogue() => ref.read(apiProvider).list('/orders/catalogue', query: {'inStockOnly': 'true', 'search': _q});
  @override void dispose() { _notes.dispose(); super.dispose(); }
  Future<void> _record() async {
    setState(() => _busy = true);
    final body = {'customerId': _customer, if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(), 'items': [for (final l in _lines) {'productId': l.productId, 'packagingOptionId': l.unitId, 'quantity': l.qty}]};
    try {
      final d = await ref.read(apiProvider).postWith('/sales', body, headers: {'Idempotency-Key': _key}) as Json;
      if (mounted) { notify(context, 'Sale ${s(d['orderNumber'], '')} recorded'); context.go('/orders/${d['id']}'); }
    } catch (e) { if (mounted) notify(context, failureText(e), error: true); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    const title = 'Direct sale';
    if (!canDo(ref, 'sale:direct')) return const PageScaffold(title: title, child: EmptyState(title: 'Not allowed', body: 'Direct route sales are switched off. Use Create Bill to submit an order.', icon: Icons.lock_outline));
    final ok = _customer != null && _lines.isNotEmpty;
    return PageScaffold(refreshable: false, title: title, subtitle: 'Only what is on your vehicle can be sold.', actions: [TextButton.icon(onPressed: () => context.go('/'), icon: const Icon(Icons.close), label: const Text('Cancel'))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(title: 'Shop', child: FutureBuilder<List<Json>>(future: _shops, builder: (c, snap) => DropdownButtonFormField<String>(initialValue: _customer, isExpanded: true, decoration: deco('Sell to', help: snap.hasError ? 'Shops could not be loaded' : null),
          items: [for (final x in snap.data ?? const <Json>[]) DropdownMenuItem(value: '${x['id']}', child: Text('${s(x['shopName'])} · ${s(x['city'], '')}', overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() => _customer = v)))),
        const SizedBox(height: 16),
        SectionCard(title: 'This sale', child: _lines.isEmpty ? const Text('Add products below.', style: TextStyle(color: InaivoColors.inkMuted)) : Column(children: [for (var i = 0; i < _lines.length; i++) ListTile(contentPadding: EdgeInsets.zero, title: Text(_lines[i].name), subtitle: Text('${_lines[i].qty} × ${_lines[i].unitName}'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'Fewer ${_lines[i].name}', icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() { if (_lines[i].qty > 1) { _lines[i].qty--; } else { _lines.removeAt(i); } })),
            IconButton(tooltip: 'More ${_lines[i].name}', icon: const Icon(Icons.add_circle_outline), onPressed: () => setState(() => _lines[i].qty++))]))])),
        const SizedBox(height: 16),
        SectionCard(title: 'Products on your vehicle', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SearchField(hint: 'Search products', onChanged: (v) => setState(() { _q = v; _cat = _catalogue(); })), const SizedBox(height: 8),
          FutureBuilder<List<Json>>(future: _cat, builder: (c, snap) {
            if (snap.hasError) return ErrorPanel(snap.error!, onRetry: () => setState(() { _cat = _catalogue(); }));
            if (!snap.hasData) return const LoadingPanel();
            if (snap.data!.isEmpty) return const EmptyState(title: 'Nothing matches', body: 'Only products on your vehicle can be sold.');
            return Column(children: [for (final p in snap.data!) for (final u in rows(p['units'])) ListTile(contentPadding: EdgeInsets.zero, title: Text(s(p['name'])), subtitle: Text('${s(u['displayName'])}${p['onVehiclePieces'] != null ? ' · ${p['onVehiclePieces']} pcs on vehicle' : ''}'),
              trailing: SizedBox(width: 88, child: OutlinedButton(onPressed: () => setState(() { final i = _lines.indexWhere((l) => l.productId == '${p['productId']}' && l.unitId == '${u['id']}'); if (i >= 0) { _lines[i].qty++; } else { _lines.add(_SaleLine('${p['productId']}', s(p['name']), s(p['productCode'], ''), '${u['id']}', s(u['displayName']), 1)); } }), child: const Text('Add'))))]);
          }),
        ])),
        const SizedBox(height: 16),
        SectionCard(title: 'Note', child: TextField(controller: _notes, maxLength: 500, maxLines: 2, decoration: deco('Note (optional)'))),
        const SizedBox(height: 16),
        ActionRow([actionButton(_busy ? 'Recording…' : 'Record sale', ok && !_busy ? _record : null, icon: Icons.check, primary: true)]),
      ]));
  }
}
